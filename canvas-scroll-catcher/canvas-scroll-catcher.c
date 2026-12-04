#define _GNU_SOURCE
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>
#include <wayland-client.h>

#include "wlr-layer-shell-unstable-v1-client-protocol.h"
#include "pointer-gestures-unstable-v1-client-protocol.h"

#define MAX_OUTPUTS 16
#define MAX_ACTIVE_WS 32

struct output_surface {
    uint32_t name;
    struct wl_output *wl_output;
    struct wl_surface *surface;
    struct zwlr_layer_surface_v1 *layer_surface;
    struct wl_buffer *buffer;
    uint32_t width;
    uint32_t height;
    bool active;
};

struct app_state {
    struct wl_display *display;
    struct wl_registry *registry;
    struct wl_compositor *compositor;
    struct wl_shm *shm;
    struct wl_seat *seat;
    struct wl_pointer *pointer;
    struct zwp_pointer_gestures_v1 *pointer_gestures;
    struct zwp_pointer_gesture_pinch_v1 *pinch;
    struct zwlr_layer_shell_v1 *layer_shell;

    struct output_surface outputs[MAX_OUTPUTS];

    bool pointer_on_surface;
    bool pinch_active;
    double last_pinch_scale;
    double pending_dx;
    double pending_dy;
    double rem_x;
    double rem_y;
    double speed;

    char hypr_sock[108];
    char state_path[256];
};

static volatile sig_atomic_t g_running = 1;

static void handle_signal(int sig) {
    (void)sig;
    g_running = 0;
}

/* ---------- Hyprland IPC + canvas state ---------- */

static int read_active_canvas_workspaces(const char *path, int *out_ids, int max_ids) {
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 0;

    char buf[16384];
    ssize_t n = read(fd, buf, sizeof(buf) - 1);
    close(fd);
    if (n <= 0) return 0;
    buf[n] = '\0';

    /* Quick reject if no workspace is active. */
    if (!strstr(buf, "\"active\": true") && !strstr(buf, "\"active\":true")) {
        return 0;
    }

    int count = 0;
    const char *p = buf;
    while (*p && count < max_ids) {
        const char *q = strchr(p, '"');
        if (!q) break;
        q++;
        if (isdigit((unsigned char)*q)) {
            char *end = NULL;
            long id = strtol(q, &end, 10);
            if (end && *end == '"') {
                const char *s = end + 1;
                while (*s && isspace((unsigned char)*s)) s++;
                if (*s == ':') {
                    s++;
                    while (*s && isspace((unsigned char)*s)) s++;
                    if (*s == '{') {
                        s++;
                        while (*s && isspace((unsigned char)*s)) s++;
                        if (strncmp(s, "\"active\"", 8) == 0) {
                            s += 8;
                            while (*s && (isspace((unsigned char)*s) || *s == ':')) s++;
                            if (strncmp(s, "true", 4) == 0) {
                                out_ids[count++] = (int)id;
                            }
                        }
                    }
                }
                p = end + 1;
                continue;
            }
        }
        p = q;
    }
    return count;
}

static void hypr_send(const char *sock_path, const char *cmd, int len) {
    if (len <= 0) return;
    int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (fd < 0) return;

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    snprintf(addr.sun_path, sizeof(addr.sun_path), "%s", sock_path);

    if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) == 0) {
        ssize_t written = 0;
        while (written < len) {
            ssize_t w = write(fd, cmd + written, (size_t)(len - written));
            if (w <= 0) break;
            written += w;
        }
        char resp[64];
        (void)read(fd, resp, sizeof(resp));
    }
    close(fd);
}

static void hypr_pan_canvas(struct app_state *st, int dx, int dy) {
    int ws_ids[MAX_ACTIVE_WS];
    int n_ws = read_active_canvas_workspaces(st->state_path, ws_ids, MAX_ACTIVE_WS);
    if (n_ws <= 0) return;

    char ws_tbl[256];
    size_t pos = 0;
    ws_tbl[pos++] = '{';
    for (int i = 0; i < n_ws && pos + 20 < sizeof(ws_tbl); i++) {
        pos += (size_t)snprintf(ws_tbl + pos, sizeof(ws_tbl) - pos, "[%d]=true,", ws_ids[i]);
    }
    ws_tbl[pos++] = '}';
    ws_tbl[pos] = '\0';

    char cmd[1024];
    int len = snprintf(
        cmd, sizeof(cmd),
        "eval local c=%s;"
        "local ws=hl.get_active_workspace();"
        "if ws and c[ws.id] then "
        "local zs=_G._canvas_zoom and _G._canvas_zoom[ws.id];"
        "for _,w in ipairs(hl.get_workspace_windows(ws.id)) do "
        "if w.floating and not w.pinned and (w.fullscreen or 0)==0 then "
        "hl.dispatch(hl.dsp.window.move({x=%d,y=%d,relative=true,window=w}));"
        "if zs and zs.exact then local e=zs.exact[tostring(w.address)];"
        "if e then e.x=e.x+%d;e.y=e.y+%d;e.last_x=e.last_x+%d;e.last_y=e.last_y+%d end end "
        "end end end",
        ws_tbl, dx, dy, dx, dy, dx, dy
    );
    if (len > 0 && (size_t)len < sizeof(cmd)) {
        hypr_send(st->hypr_sock, cmd, len);
    }
}

static void hypr_zoom_canvas(struct app_state *st, double factor) {
    int ws_ids[MAX_ACTIVE_WS];
    if (read_active_canvas_workspaces(st->state_path, ws_ids, MAX_ACTIVE_WS) <= 0) return;

    char cmd[128];
    int len = snprintf(cmd, sizeof(cmd), "eval if _G.canvas_zoom_by then _G.canvas_zoom_by(%.4f) end", factor);
    if (len > 0 && (size_t)len < sizeof(cmd)) {
        hypr_send(st->hypr_sock, cmd, len);
    }
}

/* ---------- Wayland SHM transparent buffer ---------- */

static struct wl_buffer *create_transparent_buffer(struct wl_shm *shm, uint32_t width, uint32_t height) {
    if (!shm || width == 0 || height == 0) return NULL;
    uint32_t stride = width * 4;
    size_t size = (size_t)stride * (size_t)height;

    int fd = memfd_create("canvas-scroll-catcher", MFD_CLOEXEC);
    if (fd < 0) return NULL;
    if (ftruncate(fd, (off_t)size) < 0) {
        close(fd);
        return NULL;
    }

    struct wl_shm_pool *pool = wl_shm_create_pool(shm, fd, (int32_t)size);
    close(fd);
    if (!pool) return NULL;

    struct wl_buffer *buf = wl_shm_pool_create_buffer(
        pool, 0, (int32_t)width, (int32_t)height, (int32_t)stride, WL_SHM_FORMAT_ARGB8888
    );
    wl_shm_pool_destroy(pool);
    return buf;
}

/* ---------- Layer surface per output ---------- */

static void destroy_output_surface(struct output_surface *os) {
    if (os->buffer) {
        wl_buffer_destroy(os->buffer);
        os->buffer = NULL;
    }
    if (os->layer_surface) {
        zwlr_layer_surface_v1_destroy(os->layer_surface);
        os->layer_surface = NULL;
    }
    if (os->surface) {
        wl_surface_destroy(os->surface);
        os->surface = NULL;
    }
    if (os->wl_output) {
        wl_output_destroy(os->wl_output);
        os->wl_output = NULL;
    }
    os->active = false;
    os->width = 0;
    os->height = 0;
}

struct configure_ctx {
    struct app_state *st;
    struct output_surface *os;
};

static void layer_surface_configure(
    void *data, struct zwlr_layer_surface_v1 *layer_surface,
    uint32_t serial, uint32_t width, uint32_t height
) {
    struct configure_ctx *ctx = data;
    struct app_state *st = ctx->st;
    struct output_surface *os = ctx->os;

    zwlr_layer_surface_v1_ack_configure(layer_surface, serial);

    if (width == 0) width = 1920;
    if (height == 0) height = 1080;

    if (os->buffer && os->width == width && os->height == height) {
        wl_surface_commit(os->surface);
        return;
    }

    if (os->buffer) {
        wl_buffer_destroy(os->buffer);
        os->buffer = NULL;
    }

    os->width = width;
    os->height = height;
    os->buffer = create_transparent_buffer(st->shm, width, height);
    if (os->buffer) {
        wl_surface_attach(os->surface, os->buffer, 0, 0);
        wl_surface_damage_buffer(os->surface, 0, 0, (int32_t)width, (int32_t)height);
        wl_surface_commit(os->surface);
    }
}

static void layer_surface_closed(void *data, struct zwlr_layer_surface_v1 *layer_surface) {
    (void)layer_surface;
    struct configure_ctx *ctx = data;
    destroy_output_surface(ctx->os);
    free(ctx);
}

static const struct zwlr_layer_surface_v1_listener layer_surface_listener = {
    .configure = layer_surface_configure,
    .closed = layer_surface_closed,
};

static void setup_output_surface(struct app_state *st, struct output_surface *os) {
    if (!st->compositor || !st->layer_shell || !st->shm || !os->wl_output || os->surface) {
        return;
    }

    os->surface = wl_compositor_create_surface(st->compositor);
    if (!os->surface) return;

    os->layer_surface = zwlr_layer_shell_v1_get_layer_surface(
        st->layer_shell,
        os->surface,
        os->wl_output,
        ZWLR_LAYER_SHELL_V1_LAYER_BOTTOM,
        "canvas-scroll-catcher"
    );
    if (!os->layer_surface) {
        wl_surface_destroy(os->surface);
        os->surface = NULL;
        return;
    }

    zwlr_layer_surface_v1_set_anchor(
        os->layer_surface,
        ZWLR_LAYER_SURFACE_V1_ANCHOR_TOP |
        ZWLR_LAYER_SURFACE_V1_ANCHOR_BOTTOM |
        ZWLR_LAYER_SURFACE_V1_ANCHOR_LEFT |
        ZWLR_LAYER_SURFACE_V1_ANCHOR_RIGHT
    );
    zwlr_layer_surface_v1_set_size(os->layer_surface, 0, 0);
    zwlr_layer_surface_v1_set_exclusive_zone(os->layer_surface, 0);
    zwlr_layer_surface_v1_set_keyboard_interactivity(
        os->layer_surface, ZWLR_LAYER_SURFACE_V1_KEYBOARD_INTERACTIVITY_NONE
    );

    struct configure_ctx *ctx = calloc(1, sizeof(*ctx));
    ctx->st = st;
    ctx->os = os;
    zwlr_layer_surface_v1_add_listener(os->layer_surface, &layer_surface_listener, ctx);
    wl_surface_commit(os->surface);
}

static void setup_all_outputs(struct app_state *st) {
    for (int i = 0; i < MAX_OUTPUTS; i++) {
        if (st->outputs[i].active) {
            setup_output_surface(st, &st->outputs[i]);
        }
    }
}

/* ---------- Pointer listener ---------- */

static void pointer_enter(
    void *data, struct wl_pointer *pointer, uint32_t serial,
    struct wl_surface *surface, wl_fixed_t sx, wl_fixed_t sy
) {
    (void)pointer; (void)serial; (void)surface; (void)sx; (void)sy;
    struct app_state *st = data;
    st->pointer_on_surface = true;
    st->pending_dx = 0.0;
    st->pending_dy = 0.0;
    st->rem_x = 0.0;
    st->rem_y = 0.0;
}

static void pointer_leave(
    void *data, struct wl_pointer *pointer, uint32_t serial, struct wl_surface *surface
) {
    (void)pointer; (void)serial; (void)surface;
    struct app_state *st = data;
    st->pointer_on_surface = false;
    st->pending_dx = 0.0;
    st->pending_dy = 0.0;
    st->rem_x = 0.0;
    st->rem_y = 0.0;
}

static void pointer_motion(
    void *data, struct wl_pointer *pointer, uint32_t time, wl_fixed_t sx, wl_fixed_t sy
) {
    (void)data; (void)pointer; (void)time; (void)sx; (void)sy;
}

static void pointer_button(
    void *data, struct wl_pointer *pointer, uint32_t serial,
    uint32_t time, uint32_t button, uint32_t state
) {
    (void)data; (void)pointer; (void)serial; (void)time; (void)button; (void)state;
}

static void pointer_axis(
    void *data, struct wl_pointer *pointer, uint32_t time, uint32_t axis, wl_fixed_t value
) {
    (void)pointer; (void)time;
    struct app_state *st = data;
    if (!st->pointer_on_surface) return;
    double v = wl_fixed_to_double(value);
    if (axis == WL_POINTER_AXIS_VERTICAL_SCROLL) {
        st->pending_dy += v;
    } else if (axis == WL_POINTER_AXIS_HORIZONTAL_SCROLL) {
        st->pending_dx += v;
    }
}

static void pointer_frame(void *data, struct wl_pointer *pointer) {
    (void)pointer;
    struct app_state *st = data;
    if (!st->pointer_on_surface) return;
    if (st->pending_dx == 0.0 && st->pending_dy == 0.0) return;

    /* Website-scroll direction: scrolling down (+dy) moves content up (-y);
       scrolling right (+dx) moves content left (-x). */
    st->rem_x += -st->pending_dx * st->speed;
    st->rem_y += -st->pending_dy * st->speed;
    st->pending_dx = 0.0;
    st->pending_dy = 0.0;

    int mx = (int)trunc(st->rem_x);
    int my = (int)trunc(st->rem_y);
    st->rem_x -= mx;
    st->rem_y -= my;

    if (mx != 0 || my != 0) {
        hypr_pan_canvas(st, mx, my);
    }
}

static void pointer_axis_source(void *data, struct wl_pointer *pointer, uint32_t source) {
    (void)data; (void)pointer; (void)source;
}

static void pointer_axis_stop(void *data, struct wl_pointer *pointer, uint32_t time, uint32_t axis) {
    (void)pointer; (void)time; (void)axis;
    struct app_state *st = data;
    st->rem_x = 0.0;
    st->rem_y = 0.0;
}

static void pointer_axis_discrete(void *data, struct wl_pointer *pointer, uint32_t axis, int32_t discrete) {
    (void)data; (void)pointer; (void)axis; (void)discrete;
}

static const struct wl_pointer_listener pointer_listener = {
    .enter = pointer_enter,
    .leave = pointer_leave,
    .motion = pointer_motion,
    .button = pointer_button,
    .axis = pointer_axis,
    .frame = pointer_frame,
    .axis_source = pointer_axis_source,
    .axis_stop = pointer_axis_stop,
    .axis_discrete = pointer_axis_discrete,
};

/* ---------- Pinch gesture listener ---------- */

static void pinch_begin(
    void *data, struct zwp_pointer_gesture_pinch_v1 *pinch,
    uint32_t serial, uint32_t time, struct wl_surface *surface, uint32_t fingers
) {
    (void)pinch; (void)serial; (void)time; (void)surface; (void)fingers;
    struct app_state *st = data;
    st->pinch_active = true;
    st->last_pinch_scale = 1.0;
}

static void pinch_update(
    void *data, struct zwp_pointer_gesture_pinch_v1 *pinch,
    uint32_t time, wl_fixed_t dx, wl_fixed_t dy, wl_fixed_t scale, wl_fixed_t rotation
) {
    (void)pinch; (void)time; (void)dx; (void)dy; (void)rotation;
    struct app_state *st = data;
    if (!st->pinch_active || !st->pointer_on_surface) return;
    double s = wl_fixed_to_double(scale);
    if (s <= 0.05) return;
    double factor = s / st->last_pinch_scale;
    if (fabs(factor - 1.0) >= 0.025) {
        st->last_pinch_scale = s;
        hypr_zoom_canvas(st, factor);
    }
}

static void pinch_end(
    void *data, struct zwp_pointer_gesture_pinch_v1 *pinch,
    uint32_t serial, uint32_t time, int32_t cancelled
) {
    (void)pinch; (void)serial; (void)time; (void)cancelled;
    struct app_state *st = data;
    st->pinch_active = false;
    st->last_pinch_scale = 1.0;
}

static const struct zwp_pointer_gesture_pinch_v1_listener pinch_listener = {
    .begin = pinch_begin,
    .update = pinch_update,
    .end = pinch_end,
};

static void setup_pinch(struct app_state *st) {
    if (st->pointer && st->pointer_gestures && !st->pinch) {
        st->pinch = zwp_pointer_gestures_v1_get_pinch_gesture(st->pointer_gestures, st->pointer);
        if (st->pinch) {
            zwp_pointer_gesture_pinch_v1_add_listener(st->pinch, &pinch_listener, st);
        }
    }
}

/* ---------- Seat & Registry ---------- */

static void seat_capabilities(void *data, struct wl_seat *seat, uint32_t caps) {
    struct app_state *st = data;
    bool has_pointer = (caps & WL_SEAT_CAPABILITY_POINTER) != 0;
    if (has_pointer && !st->pointer) {
        st->pointer = wl_seat_get_pointer(seat);
        wl_pointer_add_listener(st->pointer, &pointer_listener, st);
        setup_pinch(st);
    } else if (!has_pointer && st->pointer) {
        if (st->pinch) {
            zwp_pointer_gesture_pinch_v1_destroy(st->pinch);
            st->pinch = NULL;
        }
        wl_pointer_destroy(st->pointer);
        st->pointer = NULL;
    }
}

static void seat_name(void *data, struct wl_seat *seat, const char *name) {
    (void)data; (void)seat; (void)name;
}

static const struct wl_seat_listener seat_listener = {
    .capabilities = seat_capabilities,
    .name = seat_name,
};

static void registry_global(
    void *data, struct wl_registry *registry, uint32_t name,
    const char *interface, uint32_t version
) {
    struct app_state *st = data;
    if (strcmp(interface, wl_compositor_interface.name) == 0) {
        st->compositor = wl_registry_bind(registry, name, &wl_compositor_interface, version < 4 ? version : 4);
        setup_all_outputs(st);
    } else if (strcmp(interface, wl_shm_interface.name) == 0) {
        st->shm = wl_registry_bind(registry, name, &wl_shm_interface, 1);
        setup_all_outputs(st);
    } else if (strcmp(interface, zwlr_layer_shell_v1_interface.name) == 0) {
        st->layer_shell = wl_registry_bind(registry, name, &zwlr_layer_shell_v1_interface, 1);
        setup_all_outputs(st);
    } else if (strcmp(interface, zwp_pointer_gestures_v1_interface.name) == 0) {
        st->pointer_gestures = wl_registry_bind(registry, name, &zwp_pointer_gestures_v1_interface, 1);
        setup_pinch(st);
    } else if (strcmp(interface, wl_seat_interface.name) == 0) {
        uint32_t v = version < 5 ? version : 5;
        st->seat = wl_registry_bind(registry, name, &wl_seat_interface, v);
        wl_seat_add_listener(st->seat, &seat_listener, st);
    } else if (strcmp(interface, wl_output_interface.name) == 0) {
        for (int i = 0; i < MAX_OUTPUTS; i++) {
            if (!st->outputs[i].active) {
                st->outputs[i].active = true;
                st->outputs[i].name = name;
                st->outputs[i].wl_output = wl_registry_bind(registry, name, &wl_output_interface, 1);
                setup_output_surface(st, &st->outputs[i]);
                break;
            }
        }
    }
}

static void registry_global_remove(void *data, struct wl_registry *registry, uint32_t name) {
    (void)registry;
    struct app_state *st = data;
    for (int i = 0; i < MAX_OUTPUTS; i++) {
        if (st->outputs[i].active && st->outputs[i].name == name) {
            destroy_output_surface(&st->outputs[i]);
            break;
        }
    }
}

static const struct wl_registry_listener registry_listener = {
    .global = registry_global,
    .global_remove = registry_global_remove,
};

/* ---------- Main ---------- */

int main(void) {
    signal(SIGINT, handle_signal);
    signal(SIGTERM, handle_signal);
    signal(SIGPIPE, SIG_IGN);

    const char *xdg = getenv("XDG_RUNTIME_DIR");
    const char *sig = getenv("HYPRLAND_INSTANCE_SIGNATURE");
    if (!xdg || !*xdg || !sig || !*sig) {
        fprintf(stderr, "canvas-scroll-catcher: missing XDG_RUNTIME_DIR or HYPRLAND_INSTANCE_SIGNATURE\n");
        return 1;
    }

    /* Single-instance lock so reloads/re-runs don't stack duplicates. */
    char lock_dir[256], lock_path[300];
    snprintf(lock_dir, sizeof(lock_dir), "%s/canvas", xdg);
    mkdir(lock_dir, 0700);
    snprintf(lock_path, sizeof(lock_path), "%s/scroll-catcher.lock", lock_dir);
    int lock_fd = open(lock_path, O_CREAT | O_RDWR | O_CLOEXEC, 0600);
    if (lock_fd >= 0 && flock(lock_fd, LOCK_EX | LOCK_NB) != 0) {
        return 0; /* already running */
    }

    struct app_state st;
    memset(&st, 0, sizeof(st));
    st.speed = 3.0;
    const char *speed_env = getenv("CANVAS_SCROLL_SPEED");
    if (speed_env && *speed_env) {
        double v = strtod(speed_env, NULL);
        if (isfinite(v) && v > 0.0 && v <= 50.0) st.speed = v;
    }
    snprintf(st.hypr_sock, sizeof(st.hypr_sock), "%s/hypr/%s/.socket.sock", xdg, sig);
    snprintf(st.state_path, sizeof(st.state_path), "%s/canvas/toggle-state.json", xdg);

    st.display = wl_display_connect(NULL);
    if (!st.display) {
        fprintf(stderr, "canvas-scroll-catcher: failed to connect to Wayland display\n");
        return 1;
    }

    st.registry = wl_display_get_registry(st.display);
    wl_registry_add_listener(st.registry, &registry_listener, &st);
    wl_display_roundtrip(st.display);
    wl_display_roundtrip(st.display);

    while (g_running && wl_display_dispatch(st.display) != -1) {
        /* event loop */
    }

    for (int i = 0; i < MAX_OUTPUTS; i++) {
        if (st.outputs[i].active) destroy_output_surface(&st.outputs[i]);
    }
    if (st.pinch) zwp_pointer_gesture_pinch_v1_destroy(st.pinch);
    if (st.pointer_gestures) zwp_pointer_gestures_v1_destroy(st.pointer_gestures);
    if (st.pointer) wl_pointer_destroy(st.pointer);
    if (st.seat) wl_seat_destroy(st.seat);
    if (st.layer_shell) zwlr_layer_shell_v1_destroy(st.layer_shell);
    if (st.shm) wl_shm_destroy(st.shm);
    if (st.compositor) wl_compositor_destroy(st.compositor);
    if (st.registry) wl_registry_destroy(st.registry);
    wl_display_disconnect(st.display);
    if (lock_fd >= 0) close(lock_fd);
    return 0;
}
