CC ?= gcc
CFLAGS ?= -O2 -Wall -Wextra
LIBS = -lwayland-client -lm

WAYLAND_PROTOCOLS ?= /usr/share/wayland-protocols
XDG_SHELL_XML = $(WAYLAND_PROTOCOLS)/stable/xdg-shell/xdg-shell.xml
POINTER_GESTURES_XML = $(WAYLAND_PROTOCOLS)/unstable/pointer-gestures/pointer-gestures-unstable-v1.xml
LAYER_SHELL_XML = wlr-layer-shell-unstable-v1.xml

BUILD_DIR = build
TARGET = canvas-scroll-catcher

GEN_HEADERS = \
	$(BUILD_DIR)/xdg-shell-client-protocol.h \
	$(BUILD_DIR)/wlr-layer-shell-unstable-v1-client-protocol.h \
	$(BUILD_DIR)/pointer-gestures-unstable-v1-client-protocol.h

GEN_SRCS = \
	$(BUILD_DIR)/xdg-shell-protocol.c \
	$(BUILD_DIR)/wlr-layer-shell-unstable-v1-protocol.c \
	$(BUILD_DIR)/pointer-gestures-unstable-v1-protocol.c

.PHONY: all clean install

all: $(TARGET)

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

$(BUILD_DIR)/xdg-shell-client-protocol.h: $(XDG_SHELL_XML) | $(BUILD_DIR)
	wayland-scanner client-header $< $@

$(BUILD_DIR)/xdg-shell-protocol.c: $(XDG_SHELL_XML) | $(BUILD_DIR)
	wayland-scanner private-code $< $@

$(BUILD_DIR)/wlr-layer-shell-unstable-v1-client-protocol.h: $(LAYER_SHELL_XML) | $(BUILD_DIR)
	wayland-scanner client-header $< $@

$(BUILD_DIR)/wlr-layer-shell-unstable-v1-protocol.c: $(LAYER_SHELL_XML) | $(BUILD_DIR)
	wayland-scanner private-code $< $@

$(BUILD_DIR)/pointer-gestures-unstable-v1-client-protocol.h: $(POINTER_GESTURES_XML) | $(BUILD_DIR)
	wayland-scanner client-header $< $@

$(BUILD_DIR)/pointer-gestures-unstable-v1-protocol.c: $(POINTER_GESTURES_XML) | $(BUILD_DIR)
	wayland-scanner private-code $< $@

$(TARGET): canvas-scroll-catcher.c $(GEN_HEADERS) $(GEN_SRCS)
	$(CC) $(CFLAGS) -I$(BUILD_DIR) canvas-scroll-catcher.c $(GEN_SRCS) -o $(TARGET) $(LIBS)

install: $(TARGET)
	install -Dm755 $(TARGET) $(DESTDIR)$(HOME)/.local/bin/$(TARGET)

clean:
	rm -rf $(BUILD_DIR) $(TARGET)
