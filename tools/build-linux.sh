#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT=$(cd "$(dirname "$0")/.." && pwd)
ROOT=${XNU_BUILD_DIR:-"$HOME/topaz-xnu-build"}
UNIXNU_REPO_URL=${UNIXNU_REPO_URL:-https://github.com/UniXNU/UniXNU.git}
UNIXNU_COMMIT=${UNIXNU_COMMIT:-47657585ad2b357de7d544e7bd94057d0cef6c13}
UNIXNU_DIR=${UNIXNU_SOURCE_DIR:-"$ROOT/UniXNU"}
UNIXNU_TOOLCHAIN=${UNIXNU_TOOLCHAIN:-/opt/unixnu-linux}
KDK_MANIFEST_URL=${KDK_MANIFEST_URL:-https://raw.githubusercontent.com/dortania/KdkSupportPkg/gh-pages/manifest.json}
MACOS_VERSION=${MACOS_VERSION:-13.5}
KDK_NAME=${KDK_NAME:-}
MACHINE_CONFIG=${MACHINE_CONFIG:-SWEET}
KERNEL_CONFIG=${KERNEL_CONFIG:-DEVELOPMENT}
KEEP_GOING=${KEEP_GOING:-true}

usage() {
	cat <<'EOF'
Usage: tools/build-linux.sh [--prepare-only | --check-only] [--install-toolchain]

Build the workflow's XNU 8796.141.3 SWEET kernel on Linux with UniXNU's
pinned Linux toolchain. The build downloads the matching KDK, stages the
project's pinned sources, applies xnu/patches, runs UniXNU's Linux XNU
builder, and packages the kernel and compile tree under XNU_BUILD_DIR.

Options:
  --prepare-only       fetch the pinned UniXNU source and KDK; do not build
  --check-only         verify the pinned source, KDK, and installed toolchain
  --install-toolchain  explicitly run UniXNU's root-required installer, then build
  -h, --help           show this help

The UniXNU installer may install host packages and writes xcrun, plutil, and
codesign shims under /usr/bin. It is never invoked unless explicitly requested.
Without --install-toolchain, install it separately with:
  sudo python3 "$UNIXNU_SOURCE_DIR/scripts/linux/setup-toolchain.py" \
    "$UNIXNU_TOOLCHAIN"

Environment:
  XNU_BUILD_DIR       persistent downloads/build/output (default ~/topaz-xnu-build)
  UNIXNU_SOURCE_DIR   UniXNU checkout (default XNU_BUILD_DIR/UniXNU)
  UNIXNU_TOOLCHAIN    installed toolchain (default /opt/unixnu-linux)
  KDKROOT             use an existing matching KDK instead of downloading it
  KERNEL_CONFIG       RELEASE, DEVELOPMENT, or DEBUG (default DEVELOPMENT)
  KEEP_GOING          true to continue compiling after errors (default true)
  JOBS                parallel jobs (default nproc)
EOF
}

die() {
	printf 'error: %s\n' "$*" >&2
	exit 1
}

check_config() {
	[[ $MACOS_VERSION == 13.5 ]] ||
		die "this Linux workflow is pinned to macOS 13.5/XNU 8796; got MACOS_VERSION=$MACOS_VERSION"
	[[ $MACHINE_CONFIG == SWEET ]] ||
		die "this Linux workflow supports MACHINE_CONFIG=SWEET; got $MACHINE_CONFIG"
	case $KERNEL_CONFIG in
		RELEASE|DEVELOPMENT|DEBUG) ;;
		*) die "KERNEL_CONFIG must be RELEASE, DEVELOPMENT, or DEBUG; got $KERNEL_CONFIG" ;;
	esac
	case $KEEP_GOING in
		true|false) ;;
		*) die 'KEEP_GOING must be true or false' ;;
	esac
	[[ $ROOT != *' '* && $UNIXNU_DIR != *' '* && $UNIXNU_TOOLCHAIN != *' '* ]] ||
		die 'build, source, and toolchain paths cannot contain spaces (required by UniXNU make variables)'
}

check_linux() {
	[[ $(uname -s) == Linux ]] || die 'this build script requires Linux'
	for tool in git python3; do
		command -v "$tool" >/dev/null 2>&1 || die "required tool not found: $tool"
	done
}

ensure_unixnu() {
	local fetch=${1:-true}
	if [[ $fetch == true ]]; then
		mkdir -p "$ROOT" "$(dirname "$UNIXNU_DIR")"
	fi
	if [[ -d $UNIXNU_DIR/.git ]]; then
		local actual dirty
		actual=$(git -C "$UNIXNU_DIR" rev-parse HEAD) ||
			die "cannot read UniXNU checkout: $UNIXNU_DIR"
		[[ $actual == "$UNIXNU_COMMIT" ]] ||
			die "UniXNU checkout must be $UNIXNU_COMMIT (found $actual): $UNIXNU_DIR"
		dirty=$(git -C "$UNIXNU_DIR" status --porcelain) ||
			die "cannot inspect UniXNU checkout: $UNIXNU_DIR"
		[[ -z $dirty ]] || die "UniXNU checkout has local changes: $UNIXNU_DIR"
	else
		[[ $fetch == true ]] ||
			die "pinned UniXNU source is not present at $UNIXNU_DIR; run --prepare-only to fetch it"
		[[ ! -e $UNIXNU_DIR ]] ||
			die "UniXNU source path exists but is not a Git checkout: $UNIXNU_DIR"
		git init -q "$UNIXNU_DIR"
		git -C "$UNIXNU_DIR" fetch -q --depth 1 "$UNIXNU_REPO_URL" "$UNIXNU_COMMIT"
		git -C "$UNIXNU_DIR" checkout -q --detach FETCH_HEAD
	fi

	for path in \
		scripts/build-xnu-4k-baseline.sh \
		scripts/extract-kdk-support.py \
		scripts/linux/prepare-xnu.py \
		scripts/linux/TargetConditionals.h \
		scripts/linux/setup-toolchain.py \
		scripts/linux/xcrun \
		scripts/prepare-xnu-source.py; do
		[[ -f $UNIXNU_DIR/$path ]] || die "UniXNU source is missing $path"
	done
}

check_kdk() {
	[[ -n ${KDKROOT:-} ]] || die 'KDKROOT is unset'
	[[ -d $KDKROOT/System/Library/KernelSupport ]] ||
		die "KDKROOT does not contain System/Library/KernelSupport: $KDKROOT"
}

download_kdk() {
	local work manifest payload_dir dmg pkg url tool
	for tool in curl jq 7z bsdtar find mktemp; do
		command -v "$tool" >/dev/null 2>&1 || die "required tool not found: $tool"
	done
	if [[ -z $KDK_NAME ]]; then
		case $MACOS_VERSION in
			13.5) KDK_NAME='Kernel Debug Kit 13.5 build 22G74' ;;
			*) die "set KDK_NAME to the matching KDK for MACOS_VERSION=$MACOS_VERSION" ;;
		esac
	fi

	work=$(mktemp -d "$ROOT/kdk-download.XXXXXX")
	manifest=$work/manifest.json
	dmg=$work/KDK.dmg
	curl --fail --location --silent --show-error "$KDK_MANIFEST_URL" -o "$manifest"
	url=$(jq -er --arg name "$KDK_NAME" \
		'[.[] | select(.name == $name) | .url] | first // empty' "$manifest") ||
		die "KDK not found in manifest: $KDK_NAME"
	[[ $url == https://* ]] || die "manifest returned an invalid KDK URL for: $KDK_NAME"

	printf 'Downloading %s\n' "$KDK_NAME"
	curl --fail --location --show-error --output "$dmg" "$url"
	mkdir -p "$work/dmg" "$work/payload"
	7z x -y "-o$work/dmg" "$dmg" >/dev/null
	pkg=$(find "$work/dmg" -type f -name '*.pkg' -print -quit)
	[[ -n $pkg ]] || die 'could not find a .pkg in the downloaded KDK disk image'

	payload_dir=$work/payload
	bsdtar -xOf "$pkg" KDK.pkg/Payload |
		python3 "$UNIXNU_DIR/scripts/extract-kdk-support.py" - \
			--include '*' --output "$payload_dir"
	KDKROOT=$payload_dir
	check_kdk
	[[ ! -e $ROOT/kdk ]] || die "$ROOT/kdk already exists; set KDKROOT or move it aside"
	mv "$payload_dir" "$ROOT/kdk"
	KDKROOT=$ROOT/kdk
	rm -rf "$work"
}

ensure_kdk() {
	if [[ -z ${KDKROOT:-} && -d $ROOT/kdk ]]; then
		KDKROOT=$ROOT/kdk
	fi
	if [[ -z ${KDKROOT:-} ]]; then
		download_kdk
	else
		check_kdk
	fi
	export KDKROOT
}

check_toolchain() {
	local clt=$UNIXNU_TOOLCHAIN/CommandLineTools/usr
	local xct=$UNIXNU_TOOLCHAIN/XcodeDefault.xctoolchain/usr
	local path
	for path in \
		"$UNIXNU_TOOLCHAIN/llvm/bin/clang" \
		"$clt/bin/clang" "$clt/bin/clang++" "$clt/bin/cc" \
		"$clt/bin/install" "$clt/bin/gm4" "$clt/bin/ld" "$clt/bin/libtool" \
		"$clt/bin/lipo" "$clt/bin/nm" "$clt/bin/mig" "$clt/bin/xnu-host-cc" \
		"$clt/libexec/migcom" "$xct/bin/iig" "$UNIXNU_TOOLCHAIN/bin/lzfse"; do
		[[ -x $path ]] || die "UniXNU toolchain is incomplete (missing executable $path)"
	done
}

install_toolchain() {
	local installer=$UNIXNU_DIR/scripts/linux/setup-toolchain.py
	local -a install_cmd
	install_cmd=(python3 "$installer" "$UNIXNU_TOOLCHAIN"
		--package-manager "${UNIXNU_PACKAGE_MANAGER:-auto}" --jobs "${JOBS:-$(nproc)}")
	if (( EUID == 0 )); then
		"${install_cmd[@]}"
	else
		command -v sudo >/dev/null 2>&1 || die '--install-toolchain needs root or sudo'
		sudo -E "${install_cmd[@]}"
	fi
}

prepare_workspace() {
	local workspace=$1
	local repo=$workspace/repo
	local xnu_work=$repo/.cache/xnu-work
	local fakeroot=$repo/.cache/fakeroot
	local xnu_tag=xnu-8796.141.3
	local xnu_commit=1b191cb58250d0705d8a51287127505aa4bc0789
	local patch patch_count=0

	git clone -q --shared --no-checkout "$UNIXNU_DIR" "$repo"
	git -C "$repo" checkout -q --detach "$UNIXNU_COMMIT"
	python3 - "$repo/scripts/linux/prepare-xnu.py" "$repo/scripts/build-firehose.sh" <<'PY'
from pathlib import Path
import sys

prepare, firehose = map(Path, sys.argv[1:])
text = prepare.read_text()
if text.count("'arm64-apple-ios17.0'") != 1:
    raise SystemExit(f"unexpected cc_kext target in {prepare}")
prepare.write_text(text.replace("'arm64-apple-ios17.0'", "'arm64-apple-ios16.0'"))

text = firehose.read_text()
old = '-mkernel -nostdinc -Wno-packed \\\n'
if text.count(old) != 1:
    raise SystemExit(f"unexpected Linux firehose flags in {firehose}")
firehose.write_text(text.replace(old, '-mkernel -nostdinc -Wno-packed -mcpu=cortex-a53 \\\n'))
PY
	mkdir -p "$repo/refer"
	git clone -q --depth 1 --branch "$xnu_tag" \
		https://github.com/apple-oss-distributions/xnu.git "$repo/refer/xnu"
	[[ $(git -C "$repo/refer/xnu" rev-parse HEAD) == "$xnu_commit" ]] ||
		die "XNU tag $xnu_tag resolved to an unexpected commit"
	git clone -q --shared "$repo/refer/xnu" "$xnu_work"

	mkdir -p "$fakeroot/usr/include" "$workspace/bin"
	cp "$UNIXNU_DIR/scripts/linux/TargetConditionals.h" \
		"$fakeroot/usr/include/TargetConditionals.h"
	cp "$UNIXNU_DIR/scripts/linux/xcrun" "$workspace/bin/xcrun"
	chmod +x "$workspace/bin/xcrun"

	local clt=$UNIXNU_TOOLCHAIN/CommandLineTools/usr
	local xct=$UNIXNU_TOOLCHAIN/XcodeDefault.xctoolchain/usr
	export PATH="$workspace/bin:$clt/bin:$UNIXNU_TOOLCHAIN/bin:$xct/bin:$PATH"
	export CLT_PREFIX=$clt XCTOOLCHAIN_PREFIX=$xct
	export XNU_TOOLCHAIN_BIN="$clt/bin $xct/bin"
	export UNIXNU_SDKROOT=$fakeroot UNIXNU_SDK_VERSION=16.0
	export UNIXNU_PLATFORM_PATH=$fakeroot/Platforms/iPhoneOS.platform
	export CROSS_CLANG=$UNIXNU_TOOLCHAIN/llvm/bin/clang
	export DARWIN_TRIPLE=arm64-apple-ios16.0
	export CROSS_EXTRA_FLAGS='-mcpu=cortex-a53 -mllvm -disable-atexit-based-global-dtor-lowering'
	export CCC_OVERRIDE_OPTIONS='# +-Wno-missing-designated-field-initializers +-Wno-unused-but-set-global'
	export PLATFORM=iPhoneOS HOST_CC=$clt/bin/xnu-host-cc MIGCOM=$clt/libexec/migcom
	export UNIXNU_XNU_TAG=$xnu_tag UNIXNU_XNU_COMMIT=$xnu_commit
	export UNIXNU_XNU_DARWIN=22.6.0 UNIXNU_XNU_VERSION=8796.141.3
	export UNIXNU_XNU_ARCH=arm64 UNIXNU_XNU_TARGET=ios UNIXNU_IOS_VERSION=16.0
	export UNIXNU_DRIVERKIT_TAG=$xnu_tag UNIXNU_TRUSTCACHE_TAG=xnu-8796.101.5
	export UNIXNU_LIBPLATFORM_TAG=libplatform-292.120.1.0.1
	export UNIXNU_LIBDISPATCH_TAG=libdispatch-1415.140.2
	export UNIXNU_AVAILABILITYVERSIONS_TAG=AvailabilityVersions-121
	export UNIXNU_PATCH_LIST=external
	export MACOS_VERSION MACHINE_CONFIG KERNEL_CONFIG
	export XNU_BUILD_TARGET=install
	export JOBS=${JOBS:-$(nproc)}
	if [[ $KEEP_GOING == true ]]; then
		export MAKEFLAGS=-k
	else
		export MAKEFLAGS=
	fi

	if command -v ccache >/dev/null 2>&1; then
		local ccache_bin=$workspace/ccache-bin
		mkdir -p "$ccache_bin"
		for tool in clang clang++; do
			printf '#!/bin/sh\nexec ccache "%s/bin/%s" "$@"\n' "$clt" "$tool" >"$ccache_bin/$tool"
			chmod +x "$ccache_bin/$tool"
		done
		export PATH="$ccache_bin:$PATH"
		export XNU_TOOLCHAIN_BIN="$ccache_bin $XNU_TOOLCHAIN_BIN"
		export CCACHE_DIR=${CCACHE_DIR:-$ROOT/.ccache}
		export CCACHE_BASEDIR=${CCACHE_BASEDIR:-$PROJECT_ROOT}
		export CCACHE_COMPILERCHECK=content CCACHE_MAXSIZE=${CCACHE_MAXSIZE:-3G}
		export CCACHE_SLOPPINESS=${CCACHE_SLOPPINESS:-time_macros,include_file_mtime,include_file_ctime,file_macro,pch_defines}
		ccache -z
	fi

	for patch in "$PROJECT_ROOT"/xnu/patches/*.sh; do
		[[ -f $patch ]] || continue
		printf 'Staging %s\n' "$(basename "$patch")"
		(cd "$xnu_work" && bash "$patch")
	done
	for patch in "$PROJECT_ROOT"/xnu/patches/*.patch; do
		[[ -f $patch ]] || continue
		git -C "$xnu_work" apply --check "$patch" ||
			die "patch does not apply cleanly: $patch"
		git -C "$xnu_work" apply "$patch"
		patch_count=$((patch_count + 1))
	done
	(( patch_count > 0 )) || die "no project XNU patches found under $PROJECT_ROOT/xnu/patches"
	cp "$xnu_work/EXTERNAL_HEADERS/Availability.h" \
		"$xnu_work/EXTERNAL_HEADERS/AvailabilityInternal.h" "$fakeroot/usr/include/"
	python3 - "$fakeroot/usr/include/Availability.h" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text()
marker = '#define __API_AVAILABLE(...)'
if text.count(marker) != 1:
    raise SystemExit(f'unexpected Availability.h from XNU: {path}')
text = text.replace(marker, '#ifndef __SPI_AVAILABLE\n#define __SPI_AVAILABLE(...)\n#endif\n\n' + marker)
path.write_text(text)
PY
	printf 'Applied %d project patches to %s\n' "$patch_count" "$xnu_tag"

	local runner=$repo/scripts/build-xnu-sweet-linux.sh
	cp "$repo/scripts/build-xnu-4k-baseline.sh" "$runner"
	python3 - "$runner" "$MACHINE_CONFIG" "$KERNEL_CONFIG" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
machine, config = sys.argv[2:]
text = path.read_text()
text = text.replace('BCM2837', machine).replace('bcm2837', machine.lower())
text = text.replace('DEVELOPMENT', config).replace('development', config.lower())
path.write_text(text)
PY
	[[ -x $runner ]] || chmod +x "$runner"
}

package_outputs() {
	local repo=$1
	local lower=${KERNEL_CONFIG,,}
	local kernels=$repo/build/xnu/ios-dst/System/Library/Kernels
	local output=$ROOT/out
	local kernel

	kernel=$kernels/kernel.$lower.sweet
	if [[ ! -s $kernel ]]; then
		kernel=$repo/build/xnu/ios-obj/${KERNEL_CONFIG}_ARM64_SWEET/mach.$lower.sweet.unstripped
	fi
	[[ -s $kernel ]] || die "build completed without a kernel artifact (checked $kernels)"

	mkdir -p "$output"
	cp "$kernel" "$output/kernel.$lower.sweet"
	(
		cd "$output"
		sha256sum "kernel.$lower.sweet" >SHA256SUMS
	)

	local kdk_libs=$output/kdk-libs
	mkdir -p "$kdk_libs"
	local lib name
	for lib in "$KDKROOT"/System/Library/KernelSupport/lib*.a; do
		[[ -f $lib ]] || continue
		name=$(basename "$lib" .a)
		ar t "$lib" >"$kdk_libs/$name.members.txt" 2>&1 || true
		nm -m "$lib" >"$kdk_libs/$name.nm.txt" 2>&1 || true
		"$UNIXNU_TOOLCHAIN/CommandLineTools/usr/bin/lipo" -info "$lib" \
			>>"$kdk_libs/arch.txt" 2>&1 || true
	done

	local platform=$repo/.cache/fakeroot/System/Library/Frameworks/Kernel.framework/Versions/A/PrivateHeaders/platform
	mkdir -p "$repo/sdk-kernel-platform"
	cp -R "$platform" "$repo/sdk-kernel-platform/"
	tar czf "$ROOT/buildtree.tgz" \
		--exclude='*.o' --exclude='*.cpo' --exclude='*.a' --exclude='*.dSYM' \
		--exclude='*.unstripped' --exclude="kernel.$lower.*" --exclude='.git' \
		-C "$repo" build/xnu/ios-obj .cache/fakeroot/usr/local/include \
		.cache/xnu-work sdk-kernel-platform
	printf 'Kernel: %s\n' "$output/kernel.$lower.sweet"
	printf 'Build tree: %s\n' "$ROOT/buildtree.tgz"
	cat "$output/SHA256SUMS"
}

run_build() {
	local workspace repo runner
	workspace=$(mktemp -d "$ROOT/unixnu-build.XXXXXX")
	repo=$workspace/repo
	prepare_workspace "$workspace"
	runner=$repo/scripts/build-xnu-sweet-linux.sh
	printf 'Building XNU with UniXNU at %s\n' "$UNIXNU_COMMIT"
	(
		cd "$repo"
		set -o pipefail
		bash "$runner" 2>&1 | tee "$workspace/build.log"
	)
	if command -v ccache >/dev/null 2>&1; then
		ccache -s
	fi
	package_outputs "$repo"
	printf 'Build log: %s\nWorkspace: %s\n' "$workspace/build.log" "$workspace"
}

main() {
	local mode=build install=0
	while (($#)); do
		case $1 in
			--prepare-only)
				[[ $mode == build ]] || die 'choose only one operation mode'
				mode=prepare
				;;
			--check-only)
				[[ $mode == build ]] || die 'choose only one operation mode'
				mode=check
				;;
			--install-toolchain)
				(( install == 0 )) || die '--install-toolchain specified more than once'
				install=1
				;;
			-h|--help)
				usage
				return 0
				;;
			*)
				usage >&2
				die "unknown argument: $1"
				;;
		esac
		shift
	done
	[[ $mode == build || $install == 0 ]] ||
		die '--install-toolchain can only be used with a build'

	check_config
	check_linux
	if [[ $mode == check ]]; then
		ensure_unixnu false
	else
		ensure_unixnu
	fi
	if [[ $mode == prepare ]]; then
		ensure_kdk
		printf 'UniXNU=%s\nKDKROOT=%s\n' "$UNIXNU_COMMIT" "$KDKROOT"
		return 0
	fi
	if [[ $mode == check ]]; then
		if [[ -z ${KDKROOT:-} && -d $ROOT/kdk ]]; then
			KDKROOT=$ROOT/kdk
		fi
		check_kdk
		check_toolchain
		printf 'Linux build inputs ready\nUniXNU=%s\nKDKROOT=%s\nUNIXNU_TOOLCHAIN=%s\n' \
			"$UNIXNU_COMMIT" "$KDKROOT" "$UNIXNU_TOOLCHAIN"
		return 0
	fi
	if [[ $install == 1 ]]; then
		install_toolchain
	fi
	check_toolchain
	ensure_kdk
	run_build
}

main "$@"
