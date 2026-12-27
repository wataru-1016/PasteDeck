#!/bin/bash
# アプリアイコンを描き直し、Resources/AppIcon.icns と docs/images/icon.png を作る
# 絵そのものは scripts/generate-icon.swift で変える
set -euo pipefail

cd "$(dirname "$0")/.."

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
ICONSET="$WORK_DIR/AppIcon.iconset"
FULL="$WORK_DIR/full.png"
SMALL="$WORK_DIR/small.png"
mkdir "$ICONSET"

echo "==> アイコンを描画"
swift scripts/generate-icon.swift "$FULL"
swift scripts/generate-icon.swift "$SMALL" --small

resize() { # <元の PNG> <一辺の px> <出力先>
    sips -z "$2" "$2" "$1" --out "$3" >/dev/null
}

echo "==> 各サイズに縮小"
# 16・32 pt は、文字の行がつぶれるので簡略版を使う。
# 1 倍の 16・32 px は入れない。入れると、macOS 26 以降がその大きさのときだけ
# 灰色の枠の中に縮めて表示する（無ければ大きい画像から縮めて表示される）
for points in 16 32; do
    resize "$SMALL" "$((points * 2))" "$ICONSET/icon_${points}x${points}@2x.png"
done
for points in 128 256 512; do
    resize "$FULL" "$points" "$ICONSET/icon_${points}x${points}.png"
    resize "$FULL" "$((points * 2))" "$ICONSET/icon_${points}x${points}@2x.png"
done

iconutil -c icns "$ICONSET" -o Resources/AppIcon.icns
resize "$FULL" 256 docs/images/icon.png
echo "==> 完了: Resources/AppIcon.icns, docs/images/icon.png"
