# macOS (Apple Silicon) port: work in progress

Upstream supports Windows and Linux. This branch (`macos-port`) adds macOS arm64, using the same pinned ReXGlue SDK
0.10.0 and Vulkan through MoltenVK.

## Where it stands (2026-12-09, M1 Max, macOS 27, Homebrew LLVM 23.1.7)

| Part | State |
| --- | --- |
| Patched ReXGlue runtime, Vulkan GPU plugin, `rexglue` codegen tool | builds |
| Launcher (`marvel_ultimate_alliance_bundle`) | builds, runs and exits cleanly |
| Gold Edition | builds; a 40 s unattended start presented frames, opened audio and reached 60 fps |
| Marvel Ultimate Alliance 2 | builds; a 45 s unattended start opened audio and reached 60 fps |
| Marvel Ultimate Alliance (original) | not built: no copy of its files yet |
| Gameplay, picture and sound correctness | **not checked**: nobody has played it on macOS yet |
| Tests | 61 of 63 pass; the other 2 need the original game's generated code |

## Build

Needs Xcode, and `brew install llvm cmake ninja`.

1. Extract `rexglue-sdk-0.10.0-mac-arm64.zip` (ReXGlue GitHub releases) so that `tools/rexglue/mac-arm64/lib` exists.
2. Clone [TRG Launcher](https://github.com/TekRantGaming/trg-launcher) into `third_party/trg-launcher` and check out
   `b384a28c712c9320eea8f9d50639dec49981b6c1`.
3. Put your own game files, in the exact versions the README lists, in `game/extracted` (Gold Edition), `game/mua1`
   and `game/mua2`, each with `default.xex` at its top.
4. Build the runtime, then generate each game's code. CMake runs codegen on Windows only, so it is run by hand here,
   from the repository root, and again whenever a manifest, its config or the runtime patches change:

```sh
tools/build-patched-rexruntime-macos.sh tools/rexglue/mac-arm64
tools/rexglue/mac-arm64/bin/rexglue codegen --ignore-stamp mua1-gold.manifest.toml
tools/rexglue/mac-arm64/bin/rexglue codegen --ignore-stamp mua2.manifest.toml
cmake --preset mac-arm64-release
nice -n 10 cmake --build out/build/mac-arm64-release --parallel 4 --target marvel_ultimate_alliance_bundle \
  marvel_ultimate_alliance_mua1_gold marvel_ultimate_alliance_mua2
```

The job limit is there because the default drove a 10-core Mac's load above 250. After Homebrew upgrades LLVM, delete
`out/rexglue-sdk-src/out`, rerun the runtime script and configure with `cmake --fresh`: output of the two compiler
versions cannot be mixed.

Tests: build the `mua_headless_tests` and `mua_runtime_tests` targets and run the `mua_*` programs from the build folder
(`tools/test.sh` lists them but runs on Linux only).

Run `out/build/mac-arm64-release/marvel_ultimate_alliance_bundle`. It looks for the games in `game` next to the
program, so link the folder once: `ln -sfn ../../../game out/build/mac-arm64-release/game`. `--mua_skip_launcher=true`
on a game program starts it directly. Logs are in `logs` next to the program.

## Fixed for macOS

- Marvel Ultimate Alliance 2 stopped presenting frames a few seconds after start: the runtime joined a finished thread
  again on every later wait (`patches/rexglue-sdk/0183-posix-thread-join-once.linux.patch`; the fix also applies to
  Linux, where it has not been built or tested).
- The HD font atlases differed by checksum from the other builds': arm64 clang fuses multiply and add by default, now
  turned off for the two upscaler sources. The recompiled game code writes the guest's fused operations with `std::fma`.

## First play test (2026-12-10 to 13, Marvel Ultimate Alliance 2)

- With `render_target_path_vulkan = "fsi"` the picture was dim, with vertical stripes and blocks. With `"fbo"` and
  `display_brightness = 1.4` (patch 0184) the player said it looked right. `config/marvel_ultimate_alliance.macos.toml`
  holds both and is staged on macOS. Gold Edition uses the same file and has not been looked at with them; movies have
  not been checked.
- Gameplay mostly runs under 25 fps, with either render target path. Not solved.
- One start with `"fbo"` crashed within seconds (libmalloc reported a corrupted free block); later starts did not.

## What is left

1. **Play testing.** Menus, a level, saving, controllers, movies and sound on both games.
2. **The original game.** Needs its files (`default.xex` as listed in the README).
3. **GPU waits.** `src/gpu_fence_wait.cpp` and patch 0089's wake-up are compiled out on macOS, so the game polls as the
   original does. A macOS wait-on-address version would save CPU.
4. **Rendering.** MoltenVK warns that Metal cannot disable primitive restart. Shader compilation caused hitches of up to
   2.5 s in the first seconds of a first run.
5. **Codegen in CMake** and a macOS counterpart of `tools/check-guest-code.sh`.
6. **Packaging.** No `.app` bundle yet. Automatic updates are off, because upstream releases hold no macOS build.
   DLSS and FSR 3.1 are Windows only; FSR 1 is the upscaler available here.
