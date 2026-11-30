#!/usr/bin/env bash
set -euo pipefail

DXB_SHA=663906528d1cd5ea8fde7de6f16de73db9511549
KDK_MANIFEST_URL=${KDK_MANIFEST_URL:-https://raw.githubusercontent.com/dortania/KdkSupportPkg/gh-pages/manifest.json}
MACOS_VERSION=${MACOS_VERSION:-13.5}
KDK_NAME=${KDK_NAME:-}
ROOT=${XNU_BUILD_DIR:-"$HOME/topaz-xnu-build"}

usage() {
	cat <<'EOF'
Usage: tools/build-linux.sh [--check-only | --prepare-only]

Prepare the Linux-side inputs for the XNU workflow:
  --check-only    validate SDKROOT and KDKROOT without downloading anything
  --prepare-only  download/extract the KDK if needed, then validate the SDK

SDKROOT must point to a macOS SDK extracted from Xcode (the workflow uses
Xcode 15.x). If KDKROOT is unset, the matching KDK is downloaded from the
Dortania KDK manifest into XNU_BUILD_DIR.

The upstream blacktop/darwin-xnu-build build.sh requires Xcode tools
(xcodebuild, xcrun, hdiutil, mig, and Apple's CTF tools) and cannot build XNU
natively on Linux. This helper prepares/checks inputs; it does not claim to
perform the macOS workflow on Linux.
EOF
}

die() {
	printf 'error: %s\n' "$*" >&2
	exit 1
}

check_sdk() {
	[[ -n ${SDKROOT:-} ]] || die 'SDKROOT is unset; point it at a macOS SDK extracted from Xcode'
	[[ -d $SDKROOT/System/Library/Frameworks/Kernel.framework ]] ||
		die "SDKROOT does not contain System/Library/Frameworks/Kernel.framework: $SDKROOT"
}

check_kdk() {
	[[ -n ${KDKROOT:-} ]] || die 'KDKROOT is unset'
	[[ -d $KDKROOT/System/Library/KernelSupport ]] ||
		die "KDKROOT does not contain System/Library/KernelSupport: $KDKROOT"
	[[ -d $KDKROOT/System/Library/Frameworks/Kernel.framework ]] ||
		die "KDKROOT does not contain System/Library/Frameworks/Kernel.framework: $KDKROOT"
}

download_kdk() {
	local work manifest manifest_url pkg_dir payload_dir dmg pkg url
	for tool in curl jq 7z xar cpio; do
		command -v "$tool" >/dev/null 2>&1 || die "required tool not found: $tool"
	done

	mkdir -p "$ROOT"
	if [[ -z $KDK_NAME ]]; then
		case $MACOS_VERSION in
			13.5) KDK_NAME='Kernel Debug Kit 13.5 build 22G74' ;;
			*) die "set KDK_NAME to the matching KDK for MACOS_VERSION=$MACOS_VERSION" ;;
		esac
	fi
	work=$(mktemp -d "$ROOT/kdk-download.XXXXXX")
	manifest_url=$KDK_MANIFEST_URL
	manifest=$work/manifest.json
	dmg=$work/KDK.dmg
	curl --fail --location --silent --show-error "$manifest_url" -o "$manifest"
	url=$(jq -er --arg name "$KDK_NAME" \
		'[.[] | select(.name == $name) | .url] | first // empty' "$manifest") ||
		die "KDK not found in manifest: $KDK_NAME"
	[[ $url == https://* ]] || die "manifest returned an invalid KDK URL for: $KDK_NAME"

	printf 'Downloading %s\n' "$KDK_NAME"
	curl --fail --location --show-error --output "$dmg" "$url"

	mkdir -p "$work/dmg" "$work/pkg" "$work/payload"
	7z x -y "-o$work/dmg" "$dmg" >/dev/null
	pkg=$(find "$work/dmg" -type f -name '*.pkg' -print -quit)
	[[ -n $pkg ]] || die 'could not find a .pkg in the downloaded KDK disk image'
	pkg_dir=$work/pkg
	xar -xf "$pkg" -C "$pkg_dir"
	[[ -f $pkg_dir/Payload ]] || die 'KDK package has no Payload archive'

	payload_dir=$work/payload
	if gzip -t "$pkg_dir/Payload" >/dev/null 2>&1; then
		gzip -dc "$pkg_dir/Payload" | (cd "$payload_dir" && cpio -idm --quiet)
	else
		(cd "$payload_dir" && cpio -idm --quiet < "$pkg_dir/Payload")
	fi
	KDKROOT=$payload_dir
	check_kdk
	[[ ! -e $ROOT/kdk ]] || die "$ROOT/kdk already exists; set KDKROOT or move it aside"
	mv "$payload_dir" "$ROOT/kdk"
	KDKROOT=$ROOT/kdk
	rm -rf "$work"
}

main() {
	local mode=build
	case ${1:-} in
		'')
			;;
		--check-only)
			mode=check
			;;
		--prepare-only)
			mode=prepare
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
	[[ $# -le 1 ]] || die 'expected at most one argument'

	[[ $mode != build ]] ||
		die 'the upstream XNU build is macOS-only; use --prepare-only to fetch/check Linux-side inputs'
	check_sdk
	if [[ -z ${KDKROOT:-} ]]; then
		[[ $mode != check ]] || die 'KDKROOT is unset (use --prepare-only to download it)'
		download_kdk
	else
		check_kdk
	fi

	printf 'SDKROOT=%s\nKDKROOT=%s\n' "$SDKROOT" "$KDKROOT"
	[[ $mode == check ]] && return 0
	printf 'Linux build inputs are prepared; see the Linux limitation in tools/build-linux.sh --help.\n'
}

main "$@"
