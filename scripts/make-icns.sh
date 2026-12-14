#!/bin/zsh
# Renders the icon and packs it into resources/AppIcon.icns.
set -euo pipefail
cd "${0:A:h}/.."
work=$(mktemp -d)
swift scripts/make-icon.swift "$work/icon-1024.png"
set_dir="$work/AppIcon.iconset"
mkdir -p "$set_dir" resources
for s in 16 32 128 256 512; do
  sips -z $s $s "$work/icon-1024.png" --out "$set_dir/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) "$work/icon-1024.png" --out "$set_dir/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$set_dir" -o resources/AppIcon.icns
cp "$work/icon-1024.png" resources/icon-1024.png
rm -rf "$work"
echo "Wrote resources/AppIcon.icns"
