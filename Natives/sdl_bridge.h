// Bridge between Amethyst's input/UI and SDL3 (used by Minecraft 26.3+, which dropped GLFW).
// Adapted from FlameLauncher-iOS (flame_sdl.m), AGPL-3.0: https://github.com/FlameLaunchers
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

/// YES when the LWJGL 3.4 / SDL3 stack is used for this launch (set by JavaLauncher).
BOOL sdl_bridge_active(void);
/// dlopen libSDL3 and call SDL_SetMainReady(); without it SDL_Init always fails.
BOOL sdl_bridge_prepare(NSString *sdlLibraryPath);
/// Stop SDL's hidden text field from popping the software keyboard up by itself.
void sdl_bridge_suppressAutoKeyboard(void);

/// Each returns YES if the event was delivered to SDL (a game window exists), NO to fall back to GLFW.
BOOL sdl_bridge_sendKey(int glfwKey, int action);
BOOL sdl_bridge_sendChar(unsigned int codepoint);
BOOL sdl_bridge_sendMouseButton(int glfwButton, int action);
BOOL sdl_bridge_sendCursorPos(char event, CGFloat x, CGFloat y);
BOOL sdl_bridge_sendScroll(CGFloat dx, CGFloat dy);
/// 1 = mouse grabbed, 0 = not, -1 = no SDL game window yet.
int sdl_bridge_isGrabbing(void);
/// Re-announce window focus to the game after the app comes back from the background / inactive.
void sdl_bridge_resume(void);
