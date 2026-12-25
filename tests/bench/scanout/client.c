// A fullscreen window shown from a buffer of a chosen format, as a game is.
//
//     scanout APP_ID FORMAT
//
// FORMAT is the four letters of a DRM format, AB30 say, the one a game drawing
// through Vulkan has. The buffer is made on the compositor's own graphics
// device, so a compositor may put it on the screen as it is, and filled in one
// colour by the processor: the bench shares the graphics card with the
// person's session, and nothing is drawn with it here. Prints "ready" once
// shown. It ends when its standard input closes or the compositor closes it.

#define _GNU_SOURCE

#include <fcntl.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/types.h>
#include <unistd.h>

#include <drm_fourcc.h>
#include <gbm.h>
#include <wayland-client.h>
#include <xf86drm.h>

#include "linux-dmabuf-v1-client-protocol.h"
#include "xdg-shell-client-protocol.h"

// Red, green and blue of the window, a part of 255 each, all different so that
// two of them swapped shows.
#define RED 0x33
#define GREEN 0x99
#define BLUE 0xcc

static struct wl_compositor *compositor;
static struct xdg_wm_base *wmBase;
static struct zwp_linux_dmabuf_v1 *dmabuf;
static struct gbm_device *gbm;

static struct wl_surface *surface;
static uint32_t format;
static int width = 640, height = 480;
static int closed;
static int shown;

static void fail(const char *what) {
    fprintf(stderr, "scanout: %s\n", what);
    exit(1);
}

static uint32_t pixel(void) {
    // Ten bits hold a part of 1023: the eight, and their top two again.
    const uint32_t r10 = RED << 2 | RED >> 6, g10 = GREEN << 2 | GREEN >> 6, b10 = BLUE << 2 | BLUE >> 6;
    switch (format) {
        case DRM_FORMAT_XRGB8888:
        case DRM_FORMAT_ARGB8888: return 0xffu << 24 | RED << 16 | GREEN << 8 | BLUE;
        case DRM_FORMAT_XBGR8888:
        case DRM_FORMAT_ABGR8888: return 0xffu << 24 | BLUE << 16 | GREEN << 8 | RED;
        case DRM_FORMAT_XRGB2101010:
        case DRM_FORMAT_ARGB2101010: return 3u << 30 | r10 << 20 | g10 << 10 | b10;
        case DRM_FORMAT_XBGR2101010:
        case DRM_FORMAT_ABGR2101010: return 3u << 30 | b10 << 20 | g10 << 10 | r10;
        default: fail("a format it cannot fill");
    }
    return 0;
}

static void draw(void) {
    struct gbm_bo *bo = gbm_bo_create(gbm, width, height, format, GBM_BO_USE_LINEAR | GBM_BO_USE_SCANOUT);
    if (!bo)
        fail("no buffer of that format");
    uint32_t stride = 0;
    void *mapping = NULL;
    uint8_t *pixels = gbm_bo_map(bo, 0, 0, width, height, GBM_BO_TRANSFER_WRITE, &stride, &mapping);
    if (!pixels)
        fail("the buffer cannot be written to");
    for (int y = 0; y < height; y++)
        for (int x = 0; x < width; x++)
            ((uint32_t *)(pixels + (size_t)y * stride))[x] = pixel();
    gbm_bo_unmap(bo, mapping);

    const uint64_t modifier = gbm_bo_get_modifier(bo);
    const int fd = gbm_bo_get_fd(bo);
    struct zwp_linux_buffer_params_v1 *params = zwp_linux_dmabuf_v1_create_params(dmabuf);
    zwp_linux_buffer_params_v1_add(params, fd, 0, gbm_bo_get_offset(bo, 0), gbm_bo_get_stride(bo), modifier >> 32, modifier & 0xffffffff);
    struct wl_buffer *buffer = zwp_linux_buffer_params_v1_create_immed(params, width, height, format, 0);
    zwp_linux_buffer_params_v1_destroy(params);
    close(fd);

    wl_surface_attach(surface, buffer, 0, 0);
    // Opaque whatever the format says, as a game is: the screen is given to a
    // window alone only when nothing shows through it.
    struct wl_region *opaque = wl_compositor_create_region(compositor);
    wl_region_add(opaque, 0, 0, width, height);
    wl_surface_set_opaque_region(surface, opaque);
    wl_region_destroy(opaque);
    wl_surface_damage_buffer(surface, 0, 0, width, height);
    wl_surface_commit(surface);
}

static void wmPing(void *data, struct xdg_wm_base *base, uint32_t serial) {
    xdg_wm_base_pong(base, serial);
}
static const struct xdg_wm_base_listener wmListener = {.ping = wmPing};

static int drawnWidth, drawnHeight;
static void surfaceConfigure(void *data, struct xdg_surface *xdg, uint32_t serial) {
    xdg_surface_ack_configure(xdg, serial);
    if (width == drawnWidth && height == drawnHeight) {
        wl_surface_commit(surface);
        return;
    }
    draw();
    drawnWidth = width;
    drawnHeight = height;
    if (!shown) {
        shown = 1;
        puts("ready");
        fflush(stdout);
    }
}
static const struct xdg_surface_listener surfaceListener = {.configure = surfaceConfigure};

static void toplevelConfigure(void *data, struct xdg_toplevel *top, int32_t w, int32_t h, struct wl_array *states) {
    if (w > 0 && h > 0) {
        width = w;
        height = h;
    }
}
static void toplevelClose(void *data, struct xdg_toplevel *top) {
    closed = 1;
}
static const struct xdg_toplevel_listener toplevelListener = {.configure = toplevelConfigure, .close = toplevelClose};

// The device the compositor draws with, which the default feedback names.
static void feedbackDevice(void *data, struct zwp_linux_dmabuf_feedback_v1 *feedback, struct wl_array *device) {
    dev_t id;
    if (gbm || device->size != sizeof id)
        return;
    memcpy(&id, device->data, sizeof id);
    drmDevice *found = NULL;
    if (drmGetDeviceFromDevId(id, 0, &found) != 0)
        return;
    if (found->available_nodes & (1 << DRM_NODE_RENDER)) {
        const int fd = open(found->nodes[DRM_NODE_RENDER], O_RDWR | O_CLOEXEC);
        gbm = fd < 0 ? NULL : gbm_create_device(fd);
    }
    drmFreeDevice(&found);
}
static void feedbackDone(void *data, struct zwp_linux_dmabuf_feedback_v1 *feedback) {}
static void feedbackTable(void *data, struct zwp_linux_dmabuf_feedback_v1 *feedback, int32_t fd, uint32_t size) {
    close(fd);
}
static void feedbackTrancheDone(void *data, struct zwp_linux_dmabuf_feedback_v1 *feedback) {}
static void feedbackTrancheDevice(void *data, struct zwp_linux_dmabuf_feedback_v1 *feedback, struct wl_array *device) {}
static void feedbackTrancheFormats(void *data, struct zwp_linux_dmabuf_feedback_v1 *feedback, struct wl_array *indices) {}
static void feedbackTrancheFlags(void *data, struct zwp_linux_dmabuf_feedback_v1 *feedback, uint32_t flags) {}
static const struct zwp_linux_dmabuf_feedback_v1_listener feedbackListener = {
    .done = feedbackDone,
    .format_table = feedbackTable,
    .main_device = feedbackDevice,
    .tranche_done = feedbackTrancheDone,
    .tranche_target_device = feedbackTrancheDevice,
    .tranche_formats = feedbackTrancheFormats,
    .tranche_flags = feedbackTrancheFlags,
};

static void registryGlobal(void *data, struct wl_registry *registry, uint32_t name, const char *interface, uint32_t version) {
    if (strcmp(interface, wl_compositor_interface.name) == 0)
        compositor = wl_registry_bind(registry, name, &wl_compositor_interface, 4);
    else if (strcmp(interface, xdg_wm_base_interface.name) == 0)
        wmBase = wl_registry_bind(registry, name, &xdg_wm_base_interface, 1);
    else if (strcmp(interface, zwp_linux_dmabuf_v1_interface.name) == 0 && version >= 4)
        dmabuf = wl_registry_bind(registry, name, &zwp_linux_dmabuf_v1_interface, 4);
}
static void registryGlobalRemove(void *data, struct wl_registry *registry, uint32_t name) {}
static const struct wl_registry_listener registryListener = {.global = registryGlobal, .global_remove = registryGlobalRemove};

int main(int argc, char **argv) {
    if (argc != 3 || strlen(argv[2]) != 4)
        fail("needs an application id and the four letters of a format");
    memcpy(&format, argv[2], 4);
    struct wl_display *display = wl_display_connect(NULL);
    if (!display)
        fail("no compositor");
    struct wl_registry *registry = wl_display_get_registry(display);
    wl_registry_add_listener(registry, &registryListener, NULL);
    wl_display_roundtrip(display);
    if (!compositor || !wmBase || !dmabuf)
        fail("the compositor lacks something it needs");
    xdg_wm_base_add_listener(wmBase, &wmListener, NULL);
    zwp_linux_dmabuf_feedback_v1_add_listener(zwp_linux_dmabuf_v1_get_default_feedback(dmabuf), &feedbackListener, NULL);
    wl_display_roundtrip(display);
    if (!gbm)
        fail("no graphics device");

    surface = wl_compositor_create_surface(compositor);
    struct xdg_surface *xdgSurface = xdg_wm_base_get_xdg_surface(wmBase, surface);
    xdg_surface_add_listener(xdgSurface, &surfaceListener, NULL);
    struct xdg_toplevel *toplevel = xdg_surface_get_toplevel(xdgSurface);
    xdg_toplevel_add_listener(toplevel, &toplevelListener, NULL);
    xdg_toplevel_set_app_id(toplevel, argv[1]);
    xdg_toplevel_set_title(toplevel, argv[1]);
    xdg_toplevel_set_fullscreen(toplevel, NULL);
    wl_surface_commit(surface);

    struct pollfd fds[2] = {{.fd = wl_display_get_fd(display), .events = POLLIN}, {.fd = STDIN_FILENO, .events = POLLIN}};
    while (!closed) {
        wl_display_flush(display);
        if (poll(fds, 2, -1) < 0)
            break;
        if (fds[1].revents & (POLLIN | POLLHUP)) {
            char buffer[64];
            if (read(STDIN_FILENO, buffer, sizeof buffer) <= 0)
                break;
        }
        if (fds[0].revents & POLLIN && wl_display_dispatch(display) < 0)
            break;
    }
    return 0;
}
