# XNU for sweet

Built on GitHub's macOS arm64 runners by `.github/workflows/xnu.yml`, using
[blacktop/darwin-xnu-build](https://github.com/blacktop/darwin-xnu-build) (MIT) at a pinned commit.

- `MACOS_VERSION=13.5` -> xnu-8796 (same generation as iOS 16.6/16.7, the last iOS for iPhone 8).
- `patches/*.patch` are copied into the build script's patch dir and applied to the xnu tree with `git apply`.
- Output: `kernel.<config>.sweet` as a workflow artifact.

Fetch the latest build: `gh run download -R dipa-studio/ios-sweet -n xnu-kernel -D xnu/out`

On Linux, `tools/build-linux.sh` downloads the matching KDK from the Dortania
manifest used by [blacktop/darwin-xnu-build](https://github.com/blacktop/darwin-xnu-build),
stages the pinned SWEET sources, applies `xnu/patches`, and runs UniXNU's Linux
XNU builder at commit `47657585ad2b357de7d544e7bd94057d0cef6c13`. The build
uses UniXNU's fakeroot SDK and its Linux replacements for Apple's build tools;
an Xcode SDK is not required.

The UniXNU toolchain must be installed first. `tools/build-linux.sh
--check-only` verifies the pinned inputs and toolchain, while
`--prepare-only` fetches the source and KDK. `--install-toolchain` explicitly
runs UniXNU's installer; it may install host packages and writes shims under
`/usr/bin`. A successful build writes `out/kernel.<config>.sweet`,
`out/SHA256SUMS`, `out/kdk-libs/`, and `buildtree.tgz` under
`XNU_BUILD_DIR` (default `~/topaz-xnu-build`).

Run the helper's smoke tests with `bash tools/test-build-linux.sh`. The full
Linux kernel build has not yet been verified.
