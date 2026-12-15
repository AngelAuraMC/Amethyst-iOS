// Bridge between Amethyst's input/UI and SDL3 (used by Minecraft 26.3+, which dropped GLFW).
// Adapted from FlameLauncher-iOS (flame_sdl.m), AGPL-3.0: https://github.com/FlameLaunchers
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>

#include "sdl_bridge.h"
#include "utils.h"
#include "environ.h"

BOOL sdl_bridge_active(void) { return getenv("AME_SDL_STACK") != NULL; }

static void sdl_exceptionHandler(NSException *e) {
    NSLog(@"[SDLBridge] Uncaught %@: %@\n%@", e.name, e.reason,
          [e.callStackSymbols componentsJoinedByString:@"\n"]);
}

BOOL sdl_bridge_prepare(NSString *path) {
    NSSetUncaughtExceptionHandler(sdl_exceptionHandler);
    void *h = dlopen(path.UTF8String, RTLD_NOW | RTLD_LOCAL);
    if (!h) {
        NSLog(@"[SDLBridge] dlopen(%@) failed: %s", path, dlerror());
        return NO;
    }
    void (*setMainReady)(void) = (void (*)(void))dlsym(h, "SDL_SetMainReady");
    if (!setMainReady) {
        NSLog(@"[SDLBridge] SDL_SetMainReady not found");
        return NO;
    }
    // SDL_InitSubSystem fails with "Application didn't initialize properly" unless this was
    // called; we cannot give SDL our entry point (the JVM re-enters via JLI), so declare it.
    setMainReady();
    NSLog(@"[SDLBridge] SDL_SetMainReady() called (%@)", path);
    return YES;
}

void sdl_bridge_suppressAutoKeyboard(void) {
    static BOOL done;
    if (done) return;
    Class vc = NSClassFromString(@"SDL_uikitviewcontroller");
    SEL sel = NSSelectorFromString(@"startTextInput");
    Method method = vc ? class_getInstanceMethod(vc, sel) : NULL;
    Ivar ivar = vc ? class_getInstanceVariable(vc, "textField") : NULL;
    if (!method || !ivar) return;
    done = YES;
    bool (*original)(id, SEL) = (bool (*)(id, SEL))method_getImplementation(method);
    method_setImplementation(method, imp_implementationWithBlock(^bool(id self) {
        UITextField *field = object_getIvar(self, ivar);
        if (field && !field.inputView) field.inputView = [[UIView alloc] initWithFrame:CGRectZero];
        return original(self, sel);
    }));
    NSLog(@"[SDLBridge] auto software keyboard suppressed");
}

// ---- SDL3 ABI subset (SDL_events.h), 128-byte event union ----
typedef union {
    uint32_t type;
    struct { uint32_t type, reserved; uint64_t timestamp; uint32_t windowID, which;
             int32_t scancode; uint32_t key; uint16_t mod, raw; bool down, repeat; } key;
    struct { uint32_t type, reserved; uint64_t timestamp; uint32_t windowID;
             const char *text; } text;
    struct { uint32_t type, reserved; uint64_t timestamp; uint32_t windowID, which, state;
             float x, y, xrel, yrel; } motion;
    struct { uint32_t type, reserved; uint64_t timestamp; uint32_t windowID, which;
             uint8_t button; bool down; uint8_t clicks, padding; float x, y; } button;
    struct { uint32_t type, reserved; uint64_t timestamp; uint32_t windowID, which;
             float x, y; int32_t direction; float mouse_x, mouse_y; int32_t integer_x, integer_y; } wheel;
    struct { uint32_t type, reserved; uint64_t timestamp; uint32_t windowID; int32_t data1, data2; } window;
    uint8_t padding[128];
} SDLBridgeEvent;

enum {
    SB_KEY_DOWN = 0x300, SB_KEY_UP = 0x301, SB_TEXT_INPUT = 0x303,
    SB_WINDOW_SHOWN = 0x202, SB_WINDOW_RESTORED = 0x20B, SB_WINDOW_MOUSE_ENTER = 0x20C, SB_WINDOW_FOCUS_GAINED = 0x20E,
    SB_MOUSE_MOTION = 0x400, SB_BUTTON_DOWN = 0x401, SB_BUTTON_UP = 0x402, SB_MOUSE_WHEEL = 0x403,
};

static struct {
    bool     (*PushEvent)(SDLBridgeEvent *);
    void    *(*GetKeyboardFocus)(void);
    uint32_t (*GetWindowID)(void *);
    bool     (*GetWindowSize)(void *, int *, int *);
    bool     (*GetWindowRelativeMouseMode)(void *);
    void     (*WarpMouseInWindow)(void *, float, float);
    uint32_t (*GetKeyFromScancode)(int32_t, uint16_t, bool);
    void     (*SetModState)(uint16_t);
} sdl;

static void *sdl_window(void) {
    static void *window;
    if (!sdl_bridge_active()) return NULL;
    if (!sdl.PushEvent) {
        NSString *path = [NSString stringWithFormat:@"%@/Frameworks341/libSDL3.dylib", NSBundle.mainBundle.bundlePath];
        void *h = dlopen(path.UTF8String, RTLD_NOLOAD | RTLD_LAZY);   // only if already loaded
        if (!h) return NULL;
#define SB_LOAD(name) sdl.name = (__typeof__(sdl.name))dlsym(h, "SDL_" #name)
        SB_LOAD(GetKeyboardFocus);
        SB_LOAD(GetWindowID);
        SB_LOAD(GetWindowSize);
        SB_LOAD(GetWindowRelativeMouseMode);
        SB_LOAD(WarpMouseInWindow);
        SB_LOAD(GetKeyFromScancode);
        SB_LOAD(SetModState);
        SB_LOAD(PushEvent);   // last: if set, the rest are set
#undef SB_LOAD
        if (!sdl.PushEvent || !sdl.GetKeyboardFocus || !sdl.GetWindowID) { sdl.PushEvent = NULL; return NULL; }
    }
    void *focus = sdl.GetKeyboardFocus();
    if (focus) window = focus;
    return window && sdl.GetWindowID(window) ? window : NULL;
}

/// GLFW key code -> SDL scancode (= USB HID usage). 0 if unmapped.
static int sdl_scancodeForGLFW(int k) {
    if (k >= 65 && k <= 90)   return 4 + (k - 65);          // A-Z
    if (k >= 49 && k <= 57)   return 30 + (k - 49);         // 1-9
    if (k == 48)              return 39;                    // 0
    if (k >= 290 && k <= 301) return 58 + (k - 290);        // F1-F12
    if (k >= 321 && k <= 329) return 89 + (k - 321);        // keypad 1-9
    switch (k) {
        case 320: return 98;   // keypad 0
        case 32: return 44;  case 39: return 52;  case 44: return 54;  case 45: return 45;
        case 46: return 55;  case 47: return 56;  case 59: return 51;  case 61: return 46;
        case 91: return 47;  case 92: return 49;  case 93: return 48;  case 96: return 53;
        case 256: return 41; case 257: return 40; case 258: return 43; case 259: return 42;
        case 260: return 73; case 261: return 76; case 262: return 79; case 263: return 80;
        case 264: return 81; case 265: return 82; case 266: return 75; case 267: return 78;
        case 268: return 74; case 269: return 77; case 280: return 57; case 281: return 71;
        case 282: return 83; case 283: return 70; case 284: return 72;
        case 330: return 99; case 331: return 84; case 332: return 85; case 333: return 86;
        case 334: return 87; case 335: return 88; case 336: return 103;
        case 340: return 225; case 341: return 224; case 342: return 226; case 343: return 227;
        case 344: return 229; case 345: return 228; case 346: return 230; case 347: return 231;
        case 348: return 101;
    }
    return 0;
}

static uint16_t sdl_mods;

BOOL sdl_bridge_sendKey(int glfwKey, int action) {
    void *w = sdl_window();
    if (!w) return NO;
    int scancode = sdl_scancodeForGLFW(glfwKey);
    if (scancode <= 0) return YES;

    bool down = action != 0;
    // LCtrl LShift LAlt LGui RCtrl RShift RAlt RGui (224..231) -> SDL_KMOD_* bits
    static const uint16_t modBits[8] = { 0x0040, 0x0001, 0x0100, 0x0400, 0x0080, 0x0002, 0x0200, 0x0800 };
    if (scancode >= 224 && scancode <= 231) {
        uint16_t bit = modBits[scancode - 224];
        sdl_mods = down ? (sdl_mods | bit) : (sdl_mods & ~bit);
        if (sdl.SetModState) sdl.SetModState(sdl_mods);
    }

    SDLBridgeEvent e = {0};
    e.key.type = down ? SB_KEY_DOWN : SB_KEY_UP;
    e.key.windowID = sdl.GetWindowID(w);
    e.key.scancode = scancode;
    e.key.key = sdl.GetKeyFromScancode ? sdl.GetKeyFromScancode(scancode, sdl_mods, true) : 0;
    e.key.mod = sdl_mods;
    e.key.down = down;
    e.key.repeat = action == 2;
    sdl.PushEvent(&e);
    return YES;
}

BOOL sdl_bridge_sendChar(unsigned int codepoint) {
    void *w = sdl_window();
    if (!w) return NO;
    // text is a pointer read later by the render thread: keep it alive in a ring buffer
    static char ring[256][5];
    static unsigned slot;
    char *text = ring[slot++ % 256];
    NSString *s = [[NSString alloc] initWithBytes:&codepoint length:sizeof codepoint
                                         encoding:NSUTF32LittleEndianStringEncoding];
    strlcpy(text, s.UTF8String ?: "", sizeof ring[0]);

    SDLBridgeEvent e = {0};
    e.text.type = SB_TEXT_INPUT;
    e.text.windowID = sdl.GetWindowID(w);
    e.text.text = text;
    sdl.PushEvent(&e);
    return YES;
}

BOOL sdl_bridge_sendMouseButton(int glfwButton, int action) {
    void *w = sdl_window();
    if (!w) return NO;
    if (glfwButton < 0 || glfwButton > 2) return YES;
    static const uint8_t sdlButton[3] = { 1, 3, 2 };   // GLFW left/right/middle -> SDL 1/3/2
    SDLBridgeEvent e = {0};
    e.button.type = action ? SB_BUTTON_DOWN : SB_BUTTON_UP;
    e.button.windowID = sdl.GetWindowID(w);
    e.button.button = sdlButton[glfwButton];
    e.button.down = action != 0;
    e.button.clicks = 1;
    sdl.PushEvent(&e);
    return YES;
}

BOOL sdl_bridge_sendCursorPos(char event, CGFloat x, CGFloat y) {
    void *w = sdl_window();
    if (!w) return NO;

    static CGFloat lastX, lastY;
    int ww = 0, wh = 0;
    BOOL haveSize = windowWidth > 0 && windowHeight > 0 && sdl.GetWindowSize && sdl.GetWindowSize(w, &ww, &wh);
    CGFloat sx = haveSize ? (CGFloat)ww / windowWidth : 1;
    CGFloat sy = haveSize ? (CGFloat)wh / windowHeight : 1;
    BOOL grabbed = sdl.GetWindowRelativeMouseMode && sdl.GetWindowRelativeMouseMode(w);

    void (^relative)(CGFloat, CGFloat) = ^(CGFloat dx, CGFloat dy) {
        SDLBridgeEvent e = {0};
        e.motion.type = SB_MOUSE_MOTION;
        e.motion.windowID = sdl.GetWindowID(w);
        e.motion.xrel = (float)(dx * sx);
        e.motion.yrel = (float)(dy * sy);
        sdl.PushEvent(&e);
    };
    void (^absolute)(CGFloat, CGFloat) = ^(CGFloat ax, CGFloat ay) {
        if (haveSize && sdl.WarpMouseInWindow) sdl.WarpMouseInWindow(w, (float)(ax * sx), (float)(ay * sy));
    };

    switch (event) {
        case ACTION_DOWN:
        case ACTION_UP:
            lastX = x; lastY = y;
            if (!grabbed) absolute(x, y);
            break;
        case ACTION_MOVE:
            if (grabbed) relative(x - lastX, y - lastY); else absolute(x, y);
            lastX = x; lastY = y;
            break;
        case ACTION_MOVE_MOTION:
            if (grabbed) {
                relative(x, y);
            } else {
                lastX += x; lastY += y;
                absolute(lastX, lastY);
            }
            break;
    }
    return YES;
}

BOOL sdl_bridge_sendScroll(CGFloat dx, CGFloat dy) {
    void *w = sdl_window();
    if (!w) return NO;
    SDLBridgeEvent e = {0};
    e.wheel.type = SB_MOUSE_WHEEL;
    e.wheel.windowID = sdl.GetWindowID(w);
    e.wheel.x = (float)dx;
    e.wheel.y = (float)dy;
    e.wheel.integer_x = (int32_t)dx;
    e.wheel.integer_y = (int32_t)dy;
    sdl.PushEvent(&e);
    return YES;
}

int sdl_bridge_isGrabbing(void) {
    void *w = sdl_window();
    if (!w || !sdl.GetWindowRelativeMouseMode) return -1;
    return sdl.GetWindowRelativeMouseMode(w) ? 1 : 0;
}

/// After the app was inactive/backgrounded SDL reports the window as unfocused and the game ignores
/// input until it sees focus again. Replay "shown / restored / focus / mouse enter" and release
/// anything that may be stuck down because UIKit cancelled our touches.
void sdl_bridge_resume(void) {
    void *w = sdl_window();
    if (!w) return;
    uint32_t id = sdl.GetWindowID(w);
    static const uint32_t types[4] = { SB_WINDOW_SHOWN, SB_WINDOW_RESTORED, SB_WINDOW_FOCUS_GAINED, SB_WINDOW_MOUSE_ENTER };
    for (int i = 0; i < 4; i++) {
        SDLBridgeEvent e = {0};
        e.window.type = types[i];
        e.window.windowID = id;
        sdl.PushEvent(&e);
    }
    static const uint8_t buttons[3] = { 1, 2, 3 };
    for (int i = 0; i < 3; i++) {
        SDLBridgeEvent e = {0};
        e.button.type = SB_BUTTON_UP;
        e.button.windowID = id;
        e.button.button = buttons[i];
        e.button.down = false;
        sdl.PushEvent(&e);
    }
}
