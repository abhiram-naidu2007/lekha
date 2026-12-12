#!/bin/sh
set -eu
sha=d54f092929cd2290f2330981f33d058faa852e95dde5e7ea3b5e4824d45233fa
url="https://drive.usercontent.google.com/download?id=1_F9B18_tMtWAsvkRvPRgme0RDxOBgSWb&export=download&confirm=t"
dest=${XDG_DATA_HOME:-$HOME/.local/share}/lekha
[ -f "$dest/htr.bin" ] && exit 0
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL --retry 3 -o "$tmp/w.zip" "$url"
echo "$sha  $tmp/w.zip" | sha256sum -c --quiet
mkdir -p "$tmp/x" "$dest"
unzip -q "$tmp/w.zip" -d "$tmp/x"
m="$tmp/x/dataIAMOnDB_featuresLinInterpol20DxDyDtN_decoderGreedy"
uv run -q --no-project --with numpy python -I "$here/htr-convert.py" "$m/checkpoints/last.ckpt" "$m/alphabet.json" "$dest/htr.bin"
