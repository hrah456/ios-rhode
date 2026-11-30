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

SDKROOT=$TMP/sdk KDKROOT=$TMP/kdk "$SCRIPT" --prepare-only >"$TMP/prepare.out"
grep -q 'Linux build inputs are prepared' "$TMP/prepare.out"

"$SCRIPT" --help >"$TMP/help.out"
grep -q -- '--prepare-only' "$TMP/help.out"

if "$SCRIPT" >"$TMP/build.out" 2>&1; then
	echo 'expected native Linux build to be rejected' >&2
	exit 1
fi
grep -q 'the upstream XNU build is macOS-only' "$TMP/build.out"

if "$SCRIPT" --invalid >"$TMP/invalid.out" 2>&1; then
	echo 'expected unknown argument to fail' >&2
	exit 1
fi
grep -q 'unknown argument: --invalid' "$TMP/invalid.out"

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

# Exercise manifest lookup and the KDK download/extraction flow with fake tools.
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
	case $arg in -o*) out=${arg#-o} ;; esac
done
mkdir -p "$out"
: >"$out/KernelDebugKit.pkg"
EOF
cat >"$TMP/fake-bin/xar" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
while (($#)); do
	case $1 in
		-C) out=$2; shift 2 ;;
		*) shift ;;
	esac
done
printf 'payload\n' | gzip -c >"$out/Payload"
EOF
cat >"$TMP/fake-bin/cpio" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
mkdir -p System/Library/KernelSupport \
	System/Library/Frameworks/Kernel.framework
EOF
chmod +x "$TMP/fake-bin/curl" "$TMP/fake-bin/7z" "$TMP/fake-bin/xar" "$TMP/fake-bin/cpio"
PATH="$TMP/fake-bin:$PATH" \
	FIXTURE_MANIFEST=$TMP/manifest.json \
	SDKROOT=$TMP/sdk \
	XNU_BUILD_DIR=$TMP/download \
	KDK_MANIFEST_URL=https://fixture.test/manifest.json \
	"$SCRIPT" --prepare-only >"$TMP/download.out"
grep -q "KDKROOT=$TMP/download/kdk" "$TMP/download.out"
test -d "$TMP/download/kdk/System/Library/KernelSupport"

printf 'build-linux smoke tests passed\n'
