#!/usr/bin/env bash
set -euo pipefail

SCRIPT=$(cd "$(dirname "$0")" && pwd)/build-linux.sh
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/fixture/scripts/linux"
for path in \
	scripts/build-xnu-4k-baseline.sh \
	scripts/extract-kdk-support.py \
	scripts/prepare-xnu-source.py \
	scripts/linux/prepare-xnu.py \
	scripts/linux/TargetConditionals.h \
	scripts/linux/setup-toolchain.py \
	scripts/linux/xcrun; do
	mkdir -p "$TMP/fixture/$(dirname "$path")"
	printf 'fixture\n' >"$TMP/fixture/$path"
done
cat >"$TMP/fixture/scripts/extract-kdk-support.py" <<'EOF'
import pathlib
import sys

assert sys.argv[1:3] == ['-', '--include']
assert sys.argv[3] == '*'
assert sys.stdin.buffer.read() == b'fixture pbzx\n'
output = pathlib.Path(sys.argv[5])
(output / 'System/Library/KernelSupport').mkdir(parents=True)
EOF
git -C "$TMP/fixture" init -q
git -C "$TMP/fixture" config user.email test@example.invalid
git -C "$TMP/fixture" config user.name test
git -C "$TMP/fixture" add .
git -C "$TMP/fixture" commit -qm fixture
FIXTURE_COMMIT=$(git -C "$TMP/fixture" rev-parse HEAD)

mkdir -p "$TMP/kdk/System/Library/KernelSupport"
mkdir -p "$TMP/fake-bin"
cat >"$TMP/manifest.json" <<'EOF'
[{"name":"Kernel Debug Kit 13.5 build 22G74","url":"https://fixture.test/KDK.dmg"}]
EOF
cat >"$TMP/fake-bin/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
out=
url=
while (($#)); do
	case $1 in
		-o|--output) out=$2; shift 2 ;;
		--*) shift ;;
		*) url=$1; shift ;;
	esac
done
if [[ $url == *manifest.json ]]; then
	cp "$FIXTURE_MANIFEST" "$out"
else
	printf 'mock dmg\n' >"$out"
fi
EOF
cat >"$TMP/fake-bin/7z" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
for arg; do
	case $arg in
		-o*) out=${arg#-o} ;;
		*.dmg) input=$arg ;;
	esac
done
mkdir -p "$out"
mkdir -p "$out/Kernel Debug Kit"
: >"$out/Kernel Debug Kit/KernelDebugKit.pkg"
EOF
cat >"$TMP/fake-bin/bsdtar" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ $1 == -xOf && $3 == KDK.pkg/Payload ]]
printf 'fixture pbzx\n'
EOF
chmod +x "$TMP/fake-bin/"*

COMMON_ENV=(
	"UNIXNU_REPO_URL=file://$TMP/fixture"
	"UNIXNU_COMMIT=$FIXTURE_COMMIT"
	"UNIXNU_SOURCE_DIR=$TMP/unixnu"
)

"$SCRIPT" --help >"$TMP/help.out"
grep -q -- '--install-toolchain' "$TMP/help.out"
grep -q -- '--prepare-only' "$TMP/help.out"

env PATH="$TMP/fake-bin:$PATH" \
	FIXTURE_MANIFEST="$TMP/manifest.json" \
	XNU_BUILD_DIR="$TMP/download" \
	KDK_MANIFEST_URL=https://fixture.test/manifest.json \
	"${COMMON_ENV[@]}" \
	"$SCRIPT" --prepare-only >"$TMP/prepare.out"
grep -q "UniXNU=$FIXTURE_COMMIT" "$TMP/prepare.out"
grep -q "KDKROOT=$TMP/download/kdk" "$TMP/prepare.out"
test -d "$TMP/download/kdk/System/Library/KernelSupport"

TOOLCHAIN=$TMP/toolchain
for path in \
	llvm/bin/clang \
	CommandLineTools/usr/bin/clang \
	CommandLineTools/usr/bin/clang++ \
	CommandLineTools/usr/bin/cc \
	CommandLineTools/usr/bin/install \
	CommandLineTools/usr/bin/gm4 \
	CommandLineTools/usr/bin/ld \
	CommandLineTools/usr/bin/libtool \
	CommandLineTools/usr/bin/lipo \
	CommandLineTools/usr/bin/nm \
	CommandLineTools/usr/bin/mig \
	CommandLineTools/usr/bin/xnu-host-cc \
	CommandLineTools/usr/libexec/migcom \
	XcodeDefault.xctoolchain/usr/bin/iig \
	bin/lzfse; do
	mkdir -p "$TOOLCHAIN/$(dirname "$path")"
	printf '#!/bin/sh\nexit 0\n' >"$TOOLCHAIN/$path"
	chmod +x "$TOOLCHAIN/$path"
done

env "${COMMON_ENV[@]}" \
	XNU_BUILD_DIR="$TMP/download" \
	KDKROOT="$TMP/download/kdk" \
	UNIXNU_TOOLCHAIN="$TOOLCHAIN" \
	"$SCRIPT" --check-only >"$TMP/check.out"
grep -q 'Linux build inputs ready' "$TMP/check.out"
grep -q "UNIXNU_TOOLCHAIN=$TOOLCHAIN" "$TMP/check.out"

if env \
	"UNIXNU_REPO_URL=file://$TMP/fixture" \
	"UNIXNU_COMMIT=$FIXTURE_COMMIT" \
	"UNIXNU_SOURCE_DIR=$TMP/not-fetched" \
	XNU_BUILD_DIR="$TMP/no-fetch-build" \
	KDKROOT="$TMP/download/kdk" \
	UNIXNU_TOOLCHAIN="$TOOLCHAIN" \
	"$SCRIPT" --check-only >"$TMP/no-source.out" 2>&1; then
	echo 'expected check-only to reject a missing UniXNU checkout' >&2
	exit 1
fi
grep -q 'run --prepare-only to fetch it' "$TMP/no-source.out"
test ! -e "$TMP/not-fetched"
test ! -e "$TMP/no-fetch-build"

if env "${COMMON_ENV[@]}" \
	XNU_BUILD_DIR="$TMP/no-kdk" \
	UNIXNU_TOOLCHAIN="$TOOLCHAIN" \
	"$SCRIPT" --check-only >"$TMP/no-kdk.out" 2>&1; then
	echo 'expected check-only to reject an unset KDKROOT' >&2
	exit 1
fi
grep -q 'KDKROOT is unset' "$TMP/no-kdk.out"

if env "${COMMON_ENV[@]}" \
	XNU_BUILD_DIR="$TMP/download" \
	KDKROOT="$TMP/download/kdk" \
	UNIXNU_TOOLCHAIN="$TMP/missing-toolchain" \
	"$SCRIPT" >"$TMP/no-toolchain.out" 2>&1; then
	echo 'expected build to reject a missing toolchain' >&2
	exit 1
fi
grep -q 'UniXNU toolchain is incomplete' "$TMP/no-toolchain.out"

if env "${COMMON_ENV[@]}" MACOS_VERSION=14.0 "$SCRIPT" --check-only \
	>"$TMP/version.out" 2>&1; then
	echo 'expected unsupported macOS version to fail' >&2
	exit 1
fi
grep -q 'pinned to macOS 13.5' "$TMP/version.out"

if env "${COMMON_ENV[@]}" "$SCRIPT" --invalid >"$TMP/invalid.out" 2>&1; then
	echo 'expected unknown argument to fail' >&2
	exit 1
fi
grep -q 'unknown argument: --invalid' "$TMP/invalid.out"

printf 'build-linux smoke tests passed\n'
