#include "CTouchBarBridge.h"

#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>

typedef struct {
    float x;
    float y;
} MTPoint;

typedef struct {
    MTPoint position;
    MTPoint velocity;
} MTVector;

/*
 * Reverse-engineered MultitouchSupport contact layout used by current
 * macOS releases. The static assertion catches accidental layout drift when
 * rebuilding; callers still validate real contact frames before relying on it.
 */
typedef struct {
    int32_t frame;
    double timestamp;
    int32_t identifier;
    int32_t state;
    int32_t unknown1;
    int32_t unknown2;
    MTVector normalized;
    float contactSize;
    int32_t zero1;
    float angle;
    float majorAxis;
    float minorAxis;
    MTVector millimeters;
    int32_t zero2[2];
    float unknown3;
} MTTouch;

_Static_assert(sizeof(MTTouch) == 96, "Unexpected MTTouch layout");

typedef void *MTDeviceRef;
typedef CFArrayRef (*MTCreateListFunction)(void);
typedef int32_t (*MTGetIntFunction)(MTDeviceRef, int32_t *);
typedef int32_t (*MTGetDimsFunction)(MTDeviceRef, int32_t *, int32_t *);
typedef void (*MTRegisterFunction)(MTDeviceRef, void (*)(MTDeviceRef, MTTouch *, size_t, double, size_t));
typedef int32_t (*MTStartFunction)(MTDeviceRef, int32_t);
typedef int32_t (*MTStopFunction)(MTDeviceRef);

typedef struct {
    void *handle;
    MTCreateListFunction createList;
    MTGetIntFunction getFamilyID;
    MTGetDimsFunction getSensorDimensions;
    MTGetDimsFunction getSensorSurfaceDimensions;
    MTRegisterFunction registerCallback;
    MTStartFunction start;
    MTStopFunction stop;
} MTFunctions;

static MTFunctions g_mt;
static int g_mtLoaded = 0;
static char g_mtLoadError[256];

static CFArrayRef g_devices = NULL;
static MTDeviceRef g_device = NULL;
static TBTouchCallback g_callback = NULL;
static void *g_callbackContext = NULL;
static int g_readerRunning = 0;
static int g_familyID = -1;
static int g_rows = 0;
static int g_columns = 0;
static int g_surfaceWidth = 0;
static int g_surfaceHeight = 0;

static void tb_set_error(char *buffer, size_t capacity, const char *message) {
    if (buffer != NULL && capacity > 0) {
        snprintf(buffer, capacity, "%s", message);
    }
}

static int tb_load_framework(char *errorBuffer, size_t errorCapacity) {
    if (g_mtLoaded) {
        if (g_mt.handle == NULL) {
            tb_set_error(errorBuffer, errorCapacity, g_mtLoadError);
            return -1;
        }
        return 0;
    }
    g_mtLoaded = 1;

    const char *paths[] = {
        "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport",
        "/System/Library/PrivateFrameworks/MultitouchSupport.framework/Versions/A/MultitouchSupport"
    };
    for (size_t i = 0; i < sizeof(paths) / sizeof(paths[0]); i++) {
        g_mt.handle = dlopen(paths[i], RTLD_LAZY | RTLD_LOCAL);
        if (g_mt.handle != NULL) {
            break;
        }
    }
    if (g_mt.handle == NULL) {
        snprintf(g_mtLoadError, sizeof(g_mtLoadError), "MultitouchSupport framework could not be loaded");
        tb_set_error(errorBuffer, errorCapacity, g_mtLoadError);
        g_mt.handle = NULL;
        return -2;
    }

#define TB_LOAD_SYMBOL(field, type, name)                                      \
    do {                                                                       \
        g_mt.field = (type)dlsym(g_mt.handle, name);                           \
        if (g_mt.field == NULL) {                                              \
            snprintf(g_mtLoadError, sizeof(g_mtLoadError),                     \
                     "Missing required symbol: %s", name);                     \
            tb_set_error(errorBuffer, errorCapacity, g_mtLoadError);           \
            return -3;                                                         \
        }                                                                      \
    } while (0)

    TB_LOAD_SYMBOL(createList, MTCreateListFunction, "MTDeviceCreateList");
    TB_LOAD_SYMBOL(getFamilyID, MTGetIntFunction, "MTDeviceGetFamilyID");
    TB_LOAD_SYMBOL(getSensorDimensions, MTGetDimsFunction, "MTDeviceGetSensorDimensions");
    TB_LOAD_SYMBOL(registerCallback, MTRegisterFunction, "MTRegisterContactFrameCallback");
    TB_LOAD_SYMBOL(start, MTStartFunction, "MTDeviceStart");
    TB_LOAD_SYMBOL(stop, MTStopFunction, "MTDeviceStop");

    g_mt.getSensorSurfaceDimensions = (MTGetDimsFunction)dlsym(
        g_mt.handle,
        "MTDeviceGetSensorSurfaceDimensions"
    );
#undef TB_LOAD_SYMBOL
    return 0;
}

static void tb_select_touchbar(CFArrayRef devices) {
    g_device = NULL;
    g_familyID = -1;
    g_rows = 0;
    g_columns = 0;
    g_surfaceWidth = 0;
    g_surfaceHeight = 0;
    if (devices == NULL) {
        return;
    }

    CFIndex count = CFArrayGetCount(devices);
    for (CFIndex index = 0; index < count; index++) {
        MTDeviceRef candidate = (MTDeviceRef)CFArrayGetValueAtIndex(devices, index);
        if (candidate == NULL) {
            continue;
        }
        int32_t family = -1;
        int32_t rows = 0;
        int32_t columns = 0;
        int32_t surfaceWidth = 0;
        int32_t surfaceHeight = 0;
        g_mt.getFamilyID(candidate, &family);
        g_mt.getSensorDimensions(candidate, &rows, &columns);
        if (g_mt.getSensorSurfaceDimensions != NULL) {
            g_mt.getSensorSurfaceDimensions(candidate, &surfaceWidth, &surfaceHeight);
        }

        int looksLikeTouchBar = (family == 176) || (rows > 0 && rows <= 2 && columns >= 50);
        if (looksLikeTouchBar) {
            g_device = candidate;
            g_familyID = family;
            g_rows = rows;
            g_columns = columns;
            g_surfaceWidth = surfaceWidth;
            g_surfaceHeight = surfaceHeight;
            return;
        }
    }
}

static void tb_contact_callback(
    MTDeviceRef device,
    MTTouch *touches,
    size_t touchCount,
    double timestamp,
    size_t frame
) {
    (void)device;
    TBTouchCallback callback = g_callback;
    if (callback == NULL) {
        return;
    }

    enum { TBMaximumContacts = 16 };
    TBTouch converted[TBMaximumContacts];
    size_t count = touchCount;
    if (count > TBMaximumContacts) {
        count = TBMaximumContacts;
    }
    for (size_t index = 0; index < count; index++) {
        MTTouch *touch = &touches[index];
        converted[index].identifier = touch->identifier;
        converted[index].state = touch->state;
        converted[index].x = touch->normalized.position.x;
        converted[index].y = touch->normalized.position.y;
        converted[index].velocityX = touch->normalized.velocity.x;
        converted[index].velocityY = touch->normalized.velocity.y;
        converted[index].millimetersX = touch->millimeters.position.x;
        converted[index].millimetersY = touch->millimeters.position.y;
    }
    callback(g_callbackContext, converted, (int32_t)count, timestamp, (int32_t)frame);
}

int tb_touch_reader_start(
    TBTouchCallback callback,
    void *context,
    char *errorBuffer,
    size_t errorCapacity
) {
    if (callback == NULL) {
        tb_set_error(errorBuffer, errorCapacity, "Touch callback was null");
        return -1;
    }
    if (g_readerRunning) {
        return 0;
    }
    int loadResult = tb_load_framework(errorBuffer, errorCapacity);
    if (loadResult != 0) {
        return loadResult;
    }

    CFArrayRef devices = g_mt.createList();
    if (devices == NULL) {
        tb_set_error(errorBuffer, errorCapacity, "No multitouch devices were returned");
        return -4;
    }
    tb_select_touchbar(devices);
    if (g_device == NULL) {
        CFRelease(devices);
        tb_set_error(errorBuffer, errorCapacity, "Touch Bar multitouch device was not found");
        return -5;
    }

    if (g_devices != NULL) {
        CFRelease(g_devices);
    }
    g_devices = devices;
    g_callback = callback;
    g_callbackContext = context;
    g_mt.registerCallback(g_device, tb_contact_callback);
    int32_t startResult = g_mt.start(g_device, 0);
    if (startResult != 0) {
        snprintf(errorBuffer, errorCapacity, "MTDeviceStart failed with status %d", (int)startResult);
        g_callback = NULL;
        g_callbackContext = NULL;
        g_device = NULL;
        CFRelease(g_devices);
        g_devices = NULL;
        return -6;
    }
    g_readerRunning = 1;
    return 0;
}

void tb_touch_reader_stop(void) {
    if (!g_mtLoaded || g_mt.handle == NULL) {
        return;
    }
    if (g_readerRunning && g_device != NULL && g_mt.stop != NULL) {
        g_mt.stop(g_device);
    }
    g_readerRunning = 0;
    g_device = NULL;
    if (g_devices != NULL) {
        CFRelease(g_devices);
        g_devices = NULL;
    }
    /* Keep g_callbackContext alive: callers keep the context allocated for the app lifetime. */
    g_callback = NULL;
    g_callbackContext = NULL;
}

int tb_touch_reader_is_running(void) {
    return g_readerRunning;
}

int tb_touchbar_info(
    int *familyID,
    int *rows,
    int *columns,
    int *surfaceWidth,
    int *surfaceHeight
) {
    char error[128] = {0};
    if (tb_load_framework(error, sizeof(error)) != 0) {
        return -1;
    }
    CFArrayRef devices = g_mt.createList();
    if (devices == NULL) {
        return -1;
    }
    tb_select_touchbar(devices);
    int found = g_device != NULL ? 0 : -1;
    if (familyID != NULL) *familyID = g_familyID;
    if (rows != NULL) *rows = g_rows;
    if (columns != NULL) *columns = g_columns;
    if (surfaceWidth != NULL) *surfaceWidth = g_surfaceWidth;
    if (surfaceHeight != NULL) *surfaceHeight = g_surfaceHeight;
    CFRelease(devices);
    return found;
}

void tb_print_multitouch_devices(void) {
    char error[128] = {0};
    if (tb_load_framework(error, sizeof(error)) != 0) {
        printf("MultitouchSupport unavailable: %s\n", error);
        return;
    }
    CFArrayRef devices = g_mt.createList();
    if (devices == NULL) {
        printf("No multitouch devices returned\n");
        return;
    }
    CFIndex count = CFArrayGetCount(devices);
    printf("multitouch devices: %ld\n", (long)count);
    for (CFIndex index = 0; index < count; index++) {
        MTDeviceRef device = (MTDeviceRef)CFArrayGetValueAtIndex(devices, index);
        int32_t family = -1;
        int32_t rows = 0;
        int32_t columns = 0;
        int32_t surfaceWidth = 0;
        int32_t surfaceHeight = 0;
        g_mt.getFamilyID(device, &family);
        g_mt.getSensorDimensions(device, &rows, &columns);
        if (g_mt.getSensorSurfaceDimensions != NULL) {
            g_mt.getSensorSurfaceDimensions(device, &surfaceWidth, &surfaceHeight);
        }
        printf("  [%ld] family=%d rows=%d cols=%d surface=%dx%d\n",
               (long)index, family, rows, columns, surfaceWidth, surfaceHeight);
    }
    CFRelease(devices);
}
