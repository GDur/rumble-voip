#!/usr/bin/env bash
# Prints the SHA-256 of each APK's signing certificate. Fails if the APKs do not
# all carry the same one, or if it differs from ANDROID_CERT_SHA256 (when set).
#
#   scripts/check-apk-cert.sh app-release.apk
#   scripts/check-apk-cert.sh old/rumble-android.apk new/rumble-android.apk
set -euo pipefail

if [ $# -eq 0 ]; then
    echo "usage: $0 <apk> [<apk>...]" >&2
    exit 2
fi

apksigner="${APKSIGNER:-}"
if [ -z "$apksigner" ]; then
    sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
    # Newest installed build-tools.
    apksigner=$(ls -d "$sdk"/build-tools/*/apksigner 2>/dev/null | sort -V | tail -n 1 || true)
fi
if [ -z "$apksigner" ]; then
    echo "apksigner not found: set ANDROID_HOME or APKSIGNER" >&2
    exit 2
fi

# Accepts the "AB:CD:..." form of keytool as well as plain hex.
normalize() { printf '%s' "$1" | tr -d ': \r\n' | tr '[:upper:]' '[:lower:]'; }

expected=$(normalize "${ANDROID_CERT_SHA256:-}")
first=""
status=0

for apk in "$@"; do
    if ! output=$("$apksigner" verify --print-certs "$apk"); then
        echo "FAIL: $apk is not a validly signed APK" >&2
        exit 1
    fi
    # The label in front differs between build-tools versions ("Signer #1", or
    # the signature scheme), so match what follows. A source stamp is not the
    # signer.
    digest=$(printf '%s\n' "$output" | awk '/certificate SHA-256 digest:/ && !/Stamp/ { print $NF }' | sort -u)
    if [ -z "$digest" ]; then
        echo "FAIL: no signing certificate found in $apk. $apksigner printed:" >&2
        printf '%s\n' "$output" >&2
        exit 1
    fi
    digest=$(normalize "$digest")
    echo "$digest  $apk"

    if [ -n "$expected" ] && [ "$digest" != "$expected" ]; then
        echo "FAIL: $apk does not match the expected certificate $expected" >&2
        status=1
    fi
    if [ -n "$first" ] && [ "$digest" != "$first" ]; then
        echo "FAIL: $apk is signed with a different certificate than $1" >&2
        status=1
    fi
    first="${first:-$digest}"
done

exit $status
