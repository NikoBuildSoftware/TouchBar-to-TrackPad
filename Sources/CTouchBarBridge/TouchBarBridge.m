#import "CTouchBarBridge.h"
#import <AppKit/AppKit.h>
#import <dlfcn.h>

@interface NSTouchBar (TBPrivate)
+ (void)presentSystemModalTouchBar:(NSTouchBar *)bar
                         placement:(long long)placement
           systemTrayItemIdentifier:(nullable NSTouchBarItemIdentifier)identifier;
+ (void)dismissSystemModalTouchBar:(NSTouchBar *)bar;
@end

static void (*g_closeBoxFunction)(BOOL) = NULL;
static int g_closeBoxLoaded = 0;

static void tb_load_close_box(void) {
    if (g_closeBoxLoaded) {
        return;
    }
    g_closeBoxLoaded = 1;
    void *handle = dlopen(
        "/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation",
        RTLD_LAZY
    );
    if (handle == NULL) {
        return;
    }
    g_closeBoxFunction = (void (*)(BOOL))dlsym(
        handle,
        "DFRSystemModalShowsCloseBoxWhenFrontMost"
    );
}

int tb_overlay_available(void) {
    Class cls = NSClassFromString(@"NSTouchBar");
    if (cls == Nil) {
        return 0;
    }
    return [cls respondsToSelector:@selector(
        presentSystemModalTouchBar:placement:systemTrayItemIdentifier:
    )] && [cls respondsToSelector:@selector(dismissSystemModalTouchBar:)];
}

int tb_close_box_available(void) {
    tb_load_close_box();
    return g_closeBoxFunction != NULL;
}

void tb_set_close_box_visible(int visible) {
    tb_load_close_box();
    if (g_closeBoxFunction != NULL) {
        g_closeBoxFunction(visible ? YES : NO);
    }
}

void tb_present_modal_bar(void *bar, long placement) {
    if (!tb_overlay_available() || bar == nil) {
        return;
    }
    NSTouchBar *touchBar = (__bridge NSTouchBar *)bar;
    [NSTouchBar presentSystemModalTouchBar:touchBar
                                  placement:(long long)placement
                    systemTrayItemIdentifier:nil];
}

void tb_dismiss_modal_bar(void *bar) {
    Class cls = NSClassFromString(@"NSTouchBar");
    if (bar == nil || cls == Nil) {
        return;
    }
    if ([cls respondsToSelector:@selector(dismissSystemModalTouchBar:)]) {
        NSTouchBar *touchBar = (__bridge NSTouchBar *)bar;
        [NSTouchBar dismissSystemModalTouchBar:touchBar];
    }
}
