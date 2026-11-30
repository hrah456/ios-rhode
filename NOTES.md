# Active handoff

- The XNU workflow is `.github/workflows/xnu.yml`; it builds on macOS 14 with
  Xcode 15.x and the pinned `blacktop/darwin-xnu-build` revision
  `663906528d1cd5ea8fde7de6f16de73db9511549`.
- The upstream script downloads the KDK from Dortania's manifest, while the
  SDK comes from `xcrun --sdk macosx --show-sdk-path` in Xcode.
- `tools/build-linux.sh` currently prepares/checks these inputs only. The
  upstream build itself requires `xcodebuild`, `xcrun`, `hdiutil`, `mig`, and
  Apple's CTF tools; a native Linux kernel build was not performed.
- Implementation commit: `74906488cc19ed17bd2cb7a15f262297b191fc21`.
- Verification: `bash -n tools/build-linux.sh tools/test-build-linux.sh`,
  `bash tools/test-build-linux.sh`, and `git diff --check` passed, including
  mocked KDK download and extraction. No CI run or device boot was performed.
- Next step for a true Linux build: port or provide replacements for the
  Apple-only build tools, or run the build on a macOS host.
