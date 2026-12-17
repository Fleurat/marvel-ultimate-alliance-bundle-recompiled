#!/usr/bin/env bash
# macOS (Apple Silicon) counterpart of tools/build-patched-rexruntime.sh: builds ReXGlue's Release librexruntime.dylib,
# librexgpu-xenos.dylib (Vulkan through MoltenVK) and the rexglue codegen tool from the pinned v0.10.0 source with this
# project's patches, and installs them into an extracted mac-arm64 SDK folder.
#
#   tools/build-patched-rexruntime-macos.sh SDK_DIR [WORK_DIR]    build and install
#   tools/build-patched-rexruntime-macos.sh --check SDK_DIR [--config CONFIG] [--staged DIR]   verify only
#
# The patches are the ones every platform applies plus the Linux ones, which change the POSIX and Vulkan code macOS
# shares. Needs Homebrew llvm, cmake and ninja. MUA_JOBS limits the parallel compile jobs. Written for the bash 3.2
# that macOS ships.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SELF="$ROOT/tools/$(basename "$0")"
PATCH_DIR="$ROOT/patches/rexglue-sdk"
STAMP_NAME=rexruntime-patch.txt
LLVM="${MUA_LLVM:-/opt/homebrew/opt/llvm}"
CC="$LLVM/bin/clang"
CXX="$LLVM/bin/clang++"
LIBS="lib/librexruntime.dylib lib/librexgpu-xenos.dylib"

# shellcheck source=../patches/rexglue-sdk/baseline.env
. "$PATCH_DIR/baseline.env"

fail() { echo "ERROR: $*" >&2; exit 1; }
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

patches() { (cd "$PATCH_DIR" && ls ./*.patch | sed 's#^\./##' | grep -v '\.windows\.patch$' | LC_ALL=C sort); }
inputs_sha() {
  {
    echo "sdk_commit=$SDK_COMMIT"
    "$CXX" --version | sed -n 1p
    local name
    for name in $(patches); do echo "$name $(sha "$PATCH_DIR/$name")"; done
    sha "$SELF"
  } | shasum -a 256 | cut -d' ' -f1
}

check_stamp() {  # SDK_DIR
  local stamp="$1/$STAMP_NAME" lib
  [ -f "$stamp" ] || { echo "  $STAMP_NAME is missing" >&2; return 1; }
  grep -qx "inputs_sha256=$(inputs_sha)" "$stamp" || { echo "  libraries were built from other inputs" >&2; return 1; }
  for lib in $LIBS; do
    [ -f "$1/$lib" ] || { echo "  missing: $lib" >&2; return 1; }
    grep -qx "$(sha "$1/$lib")  $lib" "$stamp" || { echo "  $lib does not match the patched build" >&2; return 1; }
  done
}

if [ "${1:-}" = --check ]; then
  SDK="${2:?usage: --check SDK_DIR [--config CONFIG] [--staged DIR]}"
  shift 2
  CONFIG=Release
  STAGED=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --config) CONFIG="${2:?}"; shift ;;
      --staged) STAGED="${2:?}"; shift ;;
      *) fail "unexpected argument $1" ;;
    esac
    shift
  done
  [ "$CONFIG" = Release ] || fail "only the Release runtime is patched on macOS; build the Release preset"
  check_stamp "$SDK" || fail "$SDK does not hold the patched ReXGlue runtime; run tools/build-patched-rexruntime-macos.sh $SDK"
  if [ -n "$STAGED" ]; then
    for lib in $LIBS; do
      cmp -s "$SDK/$lib" "$STAGED/$(basename "$lib")" || fail "$(basename "$lib") in $STAGED is not the one in $SDK"
    done
  fi
  echo "ReXGlue patches: current"
  exit 0
fi

SDK="${1:-}"
[ -n "$SDK" ] && [ -d "$SDK/lib/cmake/rexglue" ] || fail "usage: $0 SDK_DIR [WORK_DIR] (the extracted mac-arm64 SDK)"
SDK="$(cd "$SDK" && pwd)"
SRC="${2:-$ROOT/out/rexglue-sdk-src}"
JOBS="${MUA_JOBS:-$(sysctl -n hw.ncpu)}"
[ -x "$CXX" ] || fail "$CXX not found (brew install llvm)"

if [ ! -d "$SRC/.git" ]; then
  git clone --branch "$SDK_TAG" --depth 1 --recurse-submodules --shallow-submodules --jobs 8 "$SDK_REPO" "$SRC"
fi
[ "$(git -C "$SRC" rev-parse HEAD)" = "$SDK_COMMIT" ] || fail "$SRC is not at $SDK_TAG $SDK_COMMIT"

WANT="$(for name in $(patches); do echo "$name $(sha "$PATCH_DIR/$name")"; done | shasum -a 256 | cut -d' ' -f1)"
if [ "$(cat "$SRC/.git/mua-patches" 2>/dev/null)" != "$WANT" ]; then
  echo "== Patch ($(patches | wc -l | tr -d ' ') patches)"
  rm -f "$SRC/.git/mua-patches"
  git -C "$SRC" checkout -q -- .
  git -C "$SRC" clean -fdq -- src include tests cmake
  for name in $(patches); do
    git -C "$SRC" apply "$PATCH_DIR/$name" || fail "$name does not apply"
  done
  echo "$WANT" > "$SRC/.git/mua-patches"
fi

echo "== Build (Release, $JOBS jobs)"
# No -ffile-prefix-map: CMake splits compile flags at the spaces a folder name can have.
FLAGS="-march=armv8-a"
(
  cd "$SRC"
  cmake --preset mac-arm64 "-DCMAKE_C_COMPILER=$CC" "-DCMAKE_CXX_COMPILER=$CXX" \
    "-DCMAKE_C_FLAGS=$FLAGS" "-DCMAKE_CXX_FLAGS=$FLAGS"
  cmake --build out/build/mac-arm64 --config Release --target rexruntime rexgpu-xenos rexglue --parallel "$JOBS"
)

built() {  # NAME: the newest build output of that name
  find "$SRC/out" -type f -name "$1" -path '*Release*' | head -1
}
rm -f "$SDK/$STAMP_NAME"
for lib in $LIBS; do
  file="$(built "$(basename "$lib")")"
  [ -n "$file" ] || fail "ReXGlue build output is missing $(basename "$lib")"
  cp "$file" "$SDK/$lib"
done
tool="$(built rexglue)"
[ -n "$tool" ] || fail "ReXGlue build output is missing the rexglue tool"
cp "$tool" "$SDK/bin/rexglue"
# Patches add and change public headers, and the program compiles ReXApp from the SDK folder.
cp -R "$SRC/include/rex/." "$SDK/include/rex/"
cp "$SRC/src/ui/rex_app.cpp" "$SDK/share/rexglue/rex_app.cpp"
{
  echo "sdk_version=$SDK_VERSION"
  echo "sdk_commit=$SDK_COMMIT"
  echo "inputs_sha256=$(inputs_sha)"
  for lib in $LIBS; do echo "$(sha "$SDK/$lib")  $lib"; done
} > "$SDK/$STAMP_NAME"
echo "Patched ReXGlue runtime, GPU plugin and codegen tool installed in $SDK"
