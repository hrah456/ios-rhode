# Active handoff

- The macOS workflow is `.github/workflows/xnu.yml`: it builds XNU 8796 for
  `MACHINE_CONFIG=SWEET`, with the 13.5 KDK and `DEVELOPMENT` by default.
- `tools/build-linux.sh` now has a Linux build path using UniXNU commit
  `47657585ad2b357de7d544e7bd94057d0cef6c13`. It fetches the matching KDK
  through the Dortania manifest, stages the project's pinned sources, applies
  the XNU patch series, adapts UniXNU's baseline runner for SWEET, iOS 16, and
  Cortex-A53, builds/installs the kernel, and packages the kernel and compile
  tree.
- UniXNU's `scripts/linux/setup-toolchain.py` is the selected toolchain
  installer. It is not run implicitly: `--install-toolchain` is explicit
  because it may install host packages and writes shims under `/usr/bin`.
  `--check-only` does not fetch files; `--prepare-only` fetches source/KDK.
- Observed compatibility on a fresh XNU `xnu-8796.141.3`
  (`1b191cb58250d0705d8a51287127505aa4bc0789`): project staging succeeded;
  all 202 patches applied, none skipped; UniXNU Linux source preparation then
  applied its three expected source adjustments; header preparation verified
  source hashes and restored zero omitted headers.
- Verification for the integration: `bash -n tools/build-linux.sh
  tools/test-build-linux.sh`, `bash tools/test-build-linux.sh`, and
  `git diff --check` pass. The preflight also passed against the pinned
  UniXNU checkout with fixture KDK/toolchain paths. The live Dortania manifest
  resolves `Kernel Debug Kit 13.5 build 22G74` to the expected 22G74 release.
- Not verified: actual KDK download, UniXNU toolchain installation, full Linux
  kernel build, GitHub Actions run, or device boot. The locally adapted
  UniXNU runner is not claimed to produce a working kernel until a full build
  confirms it.
- Earlier commits: `74906488cc19ed17bd2cb7a15f262297b191fc21` (initial Linux
  input helper) and `084d26a` (handoff notes). The current integration changes
  are committed as `98e0017e08bb74e6c6385d88239f8e7f2841d2bf`.
- KDK extraction follow-up: commit `321df25fadae5907b94fcd449b5a47b7582e65df`
  uses Ubuntu's 7-Zip XAR support instead of requiring a separate `xar` binary.
- Active build attempt (2026-11-30): Ubuntu 24.04 x86_64, `JOBS=2`. The first
  installer pass stopped at a `tcsh` `/etc/csh.login` conffile prompt; it was
  recovered by preserving the existing config with
  `dpkg --configure -a --force-confold`. The second `--install-toolchain` run
  is active in Bash shell session `91`, compiling UniXNU's LLVM toolchain
  (730/3136 Ninja steps observed; no KDK download or kernel compile yet).
- Next: wait for that build process, resolve any toolchain/KDK/kernel failures,
  and record the exact kernel artifact and checksum if produced.
