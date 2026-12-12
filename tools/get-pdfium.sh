#!/bin/sh
set -eu
ver=8206
sha=d9a0530e58ba813240eb699ad47c1c699e4dd6f967941b4a76ca1e9e61f38d89
url=https://github.com/bblanchon/pdfium-binaries/releases/download/chromium/$ver/pdfium-linux-x64.tgz
dest=$HOME/.local/opt/pdfium-$ver
if [ -f "$dest/lib/libpdfium.so" ]; then
    ln -sfn "$dest" "$HOME/.local/opt/pdfium"
    exit 0
fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL --retry 3 -o "$tmp/pdfium.tgz" "$url"
echo "$sha  $tmp/pdfium.tgz" | sha256sum -c --quiet
mkdir -p "$dest"
tar -xzf "$tmp/pdfium.tgz" -C "$dest"
ln -sfn "$dest" "$HOME/.local/opt/pdfium"
echo "PDFium $ver in $dest"
