# XNU for sweet

Built on GitHub's macOS arm64 runners by `.github/workflows/xnu.yml`, using
[blacktop/darwin-xnu-build](https://github.com/blacktop/darwin-xnu-build) (MIT) at a pinned commit.

- `MACOS_VERSION=13.5` -> xnu-8796 (same generation as iOS 16.6/16.7, the last iOS for iPhone 8).
- `patches/*.patch` are copied into the build script's patch dir and applied to the xnu tree with `git apply`.
- Output: `kernel.<config>.vmapple` (later: our own SWEET machine config) as a workflow artifact.

Fetch the latest build: `gh run download -R dipa-studio/ios-sweet -n xnu-kernel -D xnu/out`

On Linux, `tools/build-linux.sh --prepare-only` downloads and extracts the KDK
using the Dortania manifest used by
[blacktop/darwin-xnu-build](https://github.com/blacktop/darwin-xnu-build), then
checks `SDKROOT`. Supply an SDK extracted from Xcode in `SDKROOT`; upstream
obtains this with `xcrun --sdk macosx --show-sdk-path`. This is preparation
only: the upstream build requires Xcode's `xcodebuild`, `xcrun`, `hdiutil`,
`mig`, and CTF tools and cannot run natively on Linux.

Run the helper's smoke tests with `bash tools/test-build-linux.sh`.
