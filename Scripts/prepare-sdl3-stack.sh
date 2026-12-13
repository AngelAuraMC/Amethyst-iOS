#!/bin/bash
#
# Prepares the LWJGL 3.4.3 + SDL3 stack needed by Minecraft 26.3+ (Java 25+) on iOS.
#
#   JavaApp/build341/*.jar               merged/patched LWJGL 3.4.3 + launcher classes
#   Natives/resources/Frameworks341/     LWJGL 3.4.3 natives, SDL3, spirv-cross, shaderc, MobileGlues
#
# Everything is built from / based on https://github.com/FlameLaunchers/FlameLauncher-SDL3
# (AGPL-3.0, see its LICENSE and licenses/). The GLFW.java compatibility patch below is
# adapted from its Scripts/build-javaapp.sh.
#
# Needs: macOS + Xcode, JDK 8 (BOOTJDK), cmake, ninja, automake, libtool, gh (GH_TOKEN), python3.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FLAME_REPO="https://github.com/FlameLaunchers/FlameLauncher-SDL3.git"
FLAME_SHA="${FLAME_SHA:-26baafb}"
LWJGL_VERSION="${LWJGL_VERSION:-3.4.3}"
BOOTJDK="${BOOTJDK:?set BOOTJDK to a JDK 8 bin directory}"
export JAVA_HOME="${JAVA_HOME:-$(dirname "$BOOTJDK")}"
JOBS="$(sysctl -n hw.ncpu)"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "==> FlameLauncher-SDL3 @ $FLAME_SHA"
git clone "$FLAME_REPO" "$WORK/flame" >/dev/null 2>&1
git -C "$WORK/flame" checkout -q "$FLAME_SHA"
FLAME="$WORK/flame"
mkdir -p "$FLAME/Runtime/Frameworks" "$FLAME/Runtime/SDL3"

# ---------------------------------------------------------------- natives ---
latest_asset() { # latest_asset <tag-prefix> <asset-name> <dest>
  local tag
  tag="$(gh release list --repo FlameLaunchers/FlameLauncher-SDL3 --limit 50 --json tagName -q '.[].tagName' 2>/dev/null | grep "^$1" | head -1 || true)"
  [ -n "$tag" ] || return 1
  echo "   release $tag"
  gh release download "$tag" --repo FlameLaunchers/FlameLauncher-SDL3 --pattern "$2" --dir "$3" --clobber
}

echo "==> LWJGL $LWJGL_VERSION natives"
mkdir -p "$FLAME/Runtime/Frameworks341" "$WORK/dl"
if latest_asset "lwjgl-v$LWJGL_VERSION" "lwjgl-ios-arm64.zip" "$WORK/dl" && [ -f "$WORK/dl/lwjgl-ios-arm64.zip" ]; then
  unzip -q -o "$WORK/dl/lwjgl-ios-arm64.zip" -d "$FLAME/Runtime/Frameworks341"
else
  echo "   no prebuilt release found, building from source"
  (cd "$FLAME" && ./Scripts/build-lwjgl-natives.sh "$LWJGL_VERSION")
fi

echo "==> SDL3"
if latest_asset "sdl3-v" "libSDL3-ios-arm64.dylib" "$WORK/dl" && [ -f "$WORK/dl/libSDL3-ios-arm64.dylib" ]; then
  cp "$WORK/dl/libSDL3-ios-arm64.dylib" "$FLAME/Runtime/SDL3/libSDL3.dylib"
else
  echo "   no prebuilt release found, building from source"
  (cd "$FLAME" && ./Scripts/build-sdl3.sh ios)
fi

echo "==> spirv-cross / shaderc / MobileGlues (patched for iOS)"
(cd "$FLAME" && ./Scripts/build-spirv-cross.sh)
(cd "$FLAME" && ./Scripts/build-shaderc.sh ios)

# MobileGlues: FlameLauncher's patch set (patches/mobileglues.patch) applies to MobileGlues as of
# 2026-09-22; current main has drifted. Pin that commit and apply the full diff.
MG_SHA="${MG_SHA:-97558a69157b033b890958b1e49258c5b51a80c6}"
echo "==> MobileGlues @ $MG_SHA"
git clone -q --no-checkout https://github.com/MobileGL-Dev/MobileGlues.git "$WORK/mg"
git -C "$WORK/mg" fetch -q --depth 1 origin "$MG_SHA"
git -C "$WORK/mg" checkout -q FETCH_HEAD
git -C "$WORK/mg" submodule update --init --recursive --depth 1 -q
git -C "$WORK/mg" apply "$FLAME/patches/mobileglues.patch"
MGSRC="$WORK/mg/MobileGlues-cpp"
cmake -S "$MGSRC" -B "$MGSRC/build-ios" -G Ninja \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 -DMACOS=ON -DCMAKE_BUILD_TYPE=Release >/dev/null
cmake --build "$MGSRC/build-ios" -j"$JOBS" >/dev/null
[ -f "$MGSRC/build-ios/libmobileglues.dylib" ] || { echo "MobileGlues build failed"; exit 1; }
cp "$MGSRC/build-ios/libmobileglues.dylib" "$FLAME/Runtime/Frameworks/libmobileglues.dylib"

DEST="$ROOT/Natives/resources/Frameworks341"
rm -rf "$DEST"; mkdir -p "$DEST"
cp "$FLAME"/Runtime/Frameworks341/*.dylib "$DEST/"
cp "$FLAME/Runtime/SDL3/libSDL3.dylib" "$DEST/"
cp "$FLAME/Runtime/Frameworks/libspirv-cross.dylib" "$FLAME/Runtime/Frameworks/libshaderc.dylib" \
   "$FLAME/Runtime/Frameworks/libmobileglues.dylib" "$DEST/"
echo "   Frameworks341:"; ls -l "$DEST"

# ------------------------------------------------------------------- java ---
echo "==> JavaApp with LWJGL $LWJGL_VERSION"
J="$WORK/JavaApp"
cp -R "$ROOT/JavaApp" "$J"
rm -rf "$J/build"
find "$J/libs/lwjgl" -name 'lwjgl*.jar' ! -name 'lwjgl-lwjglx.jar' -delete
for m in lwjgl lwjgl-glfw lwjgl-opengl lwjgl-openal lwjgl-stb lwjgl-tinyfd lwjgl-vma lwjgl-freetype \
         lwjgl-vulkan lwjgl-nanovg lwjgl-shaderc lwjgl-spvc lwjgl-jemalloc lwjgl-sdl; do
  curl -sS -L --fail --retry 3 \
    "https://repo1.maven.org/maven2/org/lwjgl/$m/$LWJGL_VERSION/$m-$LWJGL_VERSION.jar" \
    -o "$J/libs/lwjgl/$m.jar" || { echo "   missing $m, skipped"; rm -f "$J/libs/lwjgl/$m.jar"; }
done

python3 - "$J/src/lwjgl/org/lwjgl/glfw/GLFW.java" <<'PY'
# GLFW API surface widened by LWJGL 3.4.x (adapted from FlameLauncher-SDL3 build-javaapp.sh).
import pathlib, sys
p = pathlib.Path(sys.argv[1]); s = p.read_text()

old = "invokeI(!isCalledFromLWJGLX, __functionAddress)"
if old in s:
    s = s.replace(old, "invokeI(!isCalledFromLWJGLX ? 1 : 0, __functionAddress)")

old = "        return GLFW_PLATFORM_X11;\n    }"
assert old in s, "glfwGetPlatform not found"
s = s.replace(old, old + """

    public static boolean glfwPlatformSupported(int platform) {
        return platform == glfwGetPlatform();
    }""", 1)

anchor = "    public static PointerBuffer glfwGetMonitors() {"
assert anchor in s, "glfwGetMonitors not found"
s = s.replace(anchor, """    public static String glfwGetMonitorName(@NativeType("GLFWmonitor *") long monitor) {
        return "iOS Display";
    }

    public static GLFWPreeditCallback glfwSetPreeditCallback(long window, GLFWPreeditCallbackI cbfun) {
        return null;
    }

    public static GLFWIMEStatusCallback glfwSetIMEStatusCallback(long window, GLFWIMEStatusCallbackI cbfun) {
        return null;
    }

    public static void glfwSetPreeditCursorRectangle(long window, int x, int y, int w, int h) {
    }

""" + anchor, 1)

old = "        return internalGetWindow(window).inputModes.get(mode);"
assert old in s, "glfwGetInputMode not found"
s = s.replace(old, """        Integer value = internalGetWindow(window).inputModes.get(mode);
        if (value != null) return value;
        return mode == GLFW_CURSOR ? GLFW_CURSOR_NORMAL : GLFW_FALSE;""", 1)
p.write_text(s)
print("GLFW.java patched")
PY

make -C "$J" -j"$JOBS" BOOTJDK="$BOOTJDK" > "$WORK/javaapp.log" 2>&1 || { tail -60 "$WORK/javaapp.log"; exit 1; }

# text2speech + ca.weblite.objc stubs (Minecraft 26.3 touches AppKit through them on "Mac OS X")
mkdir -p "$WORK/t2s"
"$BOOTJDK/javac" -d "$WORK/t2s" $(find "$FLAME/JavaPatches" -name '*.java')
"$BOOTJDK/jar" uf "$J/build/launcher.jar" \
  -C "$WORK/t2s" 'com/mojang/text2speech/Narrator$InitializeException.class' \
  -C "$WORK/t2s" 'com/mojang/text2speech/OperatingSystem.class' \
  -C "$WORK/t2s" 'com/mojang/text2speech/NarratorMac.class' \
  -C "$WORK/t2s" 'ca/weblite/objc/Client.class' \
  -C "$WORK/t2s" 'ca/weblite/objc/Proxy.class'

# FlameLauncher's IosFsAgent (toRealPath fix in the iOS sandbox) + LWJGL allocator
mkdir -p "$WORK/flame_cls"
"$BOOTJDK/javac" -nowarn -cp "$J/build/lwjgl.jar" -d "$WORK/flame_cls" "$ROOT"/Scripts/flame-java/*.java
printf 'Premain-Class: kr.co.donghyun.flame.IosFsAgent\nCan-Retransform-Classes: true\n' > "$WORK/flame_manifest.txt"
"$BOOTJDK/jar" cfm "$J/build/flame_bootstrap.jar" "$WORK/flame_manifest.txt" -C "$WORK/flame_cls" .

rm -rf "$ROOT/JavaApp/build341"; mkdir -p "$ROOT/JavaApp/build341"
cp "$J"/build/lwjgl.jar "$J"/build/launcher.jar "$J"/build/patchjna_agent.jar "$J"/build/flame_bootstrap.jar "$ROOT/JavaApp/build341/"
ls -l "$ROOT/JavaApp/build341"
echo "==> done"
