#!/bin/sh
# Runs every script test headless (no window, nothing on screen). Usage: tests/run.sh [Debug|ReleaseFast]
set -eu
cd "$(dirname "$0")/.."
mode=${1:-Debug}
export LEKHA_AUDIO_FAKE=1
nice zig build -Doptimize="$mode"
fail=0
htr=${LEKHA_HTR:-${XDG_DATA_HOME:-$HOME/.local/share}/lekha/htr.bin}
for f in tests/*.lks; do
    case $f in tests/htr*|tests/inkchip*) [ -f "$htr" ] || { echo "$f: skipped, no model (tools/get-htr.sh)"; continue; } ;; esac
    case $f in tests/pdf*) [ -f "${LEKHA_PDFIUM:-$HOME/.local/opt/pdfium/lib/libpdfium.so}" ] || { echo "$f: skipped, no PDFium (tools/get-pdfium.sh)"; continue; } ;; esac
    case $f in tests/spell*) [ -f /usr/share/hunspell/en_US.dic ] || { echo "$f: skipped, no hunspell dictionary"; continue; } ;; esac
    case $f in tests/audio*) /sbin/ldconfig -p 2>/dev/null | grep -q 'libopus\.so\.0' || { echo "$f: skipped, no libopus"; continue; } ;; esac
    t=$(mktemp -d)
    out=$(XDG_CONFIG_HOME="$t/.cfg" LEKHA_DIR="$t" zig-out/bin/lekha --render "$t/out.png" --script "$f" 2>&1 | grep -v '^MESA' || true)
    if [ -n "$out" ]; then echo "$f: $out"; fail=1; fi
    rm -rf "$t"
done
t=$(mktemp -d)
out=$({ LEKHA_DIR="$t" zig-out/bin/lekha --capture --render "$t/out.png" --script tests/capture1.lkx; LEKHA_DIR="$t" zig-out/bin/lekha --render "$t/out.png" --script tests/capture2.lkx; } 2>&1 | grep -v '^MESA' || true)
if [ -n "$out" ]; then echo "quick capture: $out"; fail=1; fi
rm -rf "$t"
nice zig build test
[ $fail -eq 0 ] && echo "all tests pass ($mode)"
exit $fail
