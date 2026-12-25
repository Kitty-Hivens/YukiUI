# A fullscreen window of a chosen buffer format, for the bench. OUT is where
# the tests build it, outside the source tree. The listeners take what the
# protocols hand them, most of it unused.
OUT ?= scanout
PROTOCOLS := $(shell pkg-config --variable=pkgdatadir wayland-protocols)
GENERATED := $(dir $(OUT))generated-scanout

XDG_SHELL := $(PROTOCOLS)/stable/xdg-shell/xdg-shell.xml
DMABUF := $(PROTOCOLS)/stable/linux-dmabuf/linux-dmabuf-v1.xml

HEADERS := $(GENERATED)/xdg-shell-client-protocol.h $(GENERATED)/linux-dmabuf-v1-client-protocol.h
SOURCES := $(GENERATED)/xdg-shell-protocol.c $(GENERATED)/linux-dmabuf-v1-protocol.c

all: $(OUT)

$(GENERATED)/xdg-shell-client-protocol.h: $(XDG_SHELL)
	mkdir -p $(GENERATED)
	wayland-scanner client-header $< $@

$(GENERATED)/xdg-shell-protocol.c: $(XDG_SHELL)
	mkdir -p $(GENERATED)
	wayland-scanner private-code $< $@

$(GENERATED)/linux-dmabuf-v1-client-protocol.h: $(DMABUF)
	mkdir -p $(GENERATED)
	wayland-scanner client-header $< $@

$(GENERATED)/linux-dmabuf-v1-protocol.c: $(DMABUF)
	mkdir -p $(GENERATED)
	wayland-scanner private-code $< $@

$(OUT): client.c $(HEADERS) $(SOURCES)
	$(CC) -O2 -Wall -Wextra -Wno-unused-parameter -I$(GENERATED) client.c $(SOURCES) -o $@ $(shell pkg-config --cflags --libs wayland-client gbm libdrm)

.PHONY: all
