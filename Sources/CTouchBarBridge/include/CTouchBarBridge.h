#ifndef CTouchBarBridge_h
#define CTouchBarBridge_h

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    int32_t identifier;
    int32_t state;
    float x;
    float y;
    float velocityX;
    float velocityY;
    float millimetersX;
    float millimetersY;
} TBTouch;

typedef void (*TBTouchCallback)(
    void *context,
    const TBTouch *touches,
    int32_t count,
    double timestamp,
    int32_t frame
);

/// Whether AppKit exposes the system-modal Touch Bar entry points.
int tb_overlay_available(void);

/// Whether the optional DFR close-box control is available.
int tb_close_box_available(void);

/// Hides or shows the close box used by system-modal Touch Bars.
void tb_set_close_box_visible(int visible);

/// Replaces the Touch Bar with the supplied system-modal bar.
/// Placement 1 uses the full bar; placement 0 keeps the Control Strip.
void tb_present_modal_bar(void *bar, long placement);

/// Removes the supplied system-modal bar and returns control to macOS.
void tb_dismiss_modal_bar(void *bar);

/// Starts raw contact frame delivery from the Touch Bar device only.
/// Returns 0 on success. On failure, writes a message to errbuf when possible.
int tb_touch_reader_start(
    TBTouchCallback callback,
    void *context,
    char *errbuf,
    size_t errcap
);

/// Stops delivery. Safe to call repeatedly.
void tb_touch_reader_stop(void);

/// Whether the raw Touch Bar reader is currently started.
int tb_touch_reader_is_running(void);

/// Returns metadata for the currently selected Touch Bar, or -1 when absent.
int tb_touchbar_info(
    int *family_id,
    int *rows,
    int *columns,
    int *surface_width,
    int *surface_height
);

/// Prints every AppleMultitouchDevice visible to the process.
void tb_print_multitouch_devices(void);

#ifdef __cplusplus
}
#endif

#endif
