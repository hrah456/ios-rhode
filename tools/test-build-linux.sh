#!/usr/bin/env bash
set -euo pipefail

SCRIPT=$(cd "$(dirname "$0")" && pwd)/build-linux.sh
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/sdk/System/Library/Frameworks/Kernel.framework"
mkdir -p "$TMP/kdk/System/Library/KernelSupport"
mkdir -p "$TMP/kdk/System/Library/Frameworks/Kernel.framework"

SDKROOT=$TMP/sdk KDKROOT=$TMP/kdk "$SCRIPT" --check-only >"$TMP/check.out"
grep -q "SDKROOT=$TMP/sdk" "$TMP/check.out"
grep -q "KDKROOT=$TMP/kdk" "$TMP/check.out"

"$SCRIPT" --help >"$TMP/help.out"
grep -q -- '--prepare-only' "$TMP/help.out"

if SDKROOT=$TMP/missing KDKROOT=$TMP/kdk "$SCRIPT" --check-only >"$TMP/missing.out" 2>&1; then
	echo 'expected invalid SDKROOT to fail' >&2
	exit 1
fi
grep -q 'SDKROOT does not contain' "$TMP/missing.out"

if SDKROOT=$TMP/sdk "$SCRIPT" --check-only >"$TMP/no-kdk.out" 2>&1; then
	echo 'expected missing KDKROOT to fail' >&2
	exit 1
fi
grep -q 'KDKROOT is unset' "$TMP/no-kdk.out"

printf 'build-linux smoke tests passed\n'
