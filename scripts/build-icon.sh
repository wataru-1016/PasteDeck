#!/bin/bash
# アプリアイコンを作り直す（Xcode 26 以降が必要。普段のビルドには要らない）
# - Resources/AppIcon.icns と docs/images/icon.png: scripts/generate-icon.swift で描く
# - Resources/Assets.car: Resources/AppIcon.icon を変換する。外観（ダーク・クリア・淡色）ごとに変わる
# 絵を変えるときは、generate-icon.swift と AppIcon.icon（Icon Composer で開ける）の両方を直す
set -euo pipefail

cd "$(dirname "$0")/.."

if ! xcrun --find actool >/dev/null 2>&1; then
    echo "エラー: actool が見つかりません。Xcode を入れ、xcode-select で選んでから実行してください" >&2
    exit 1
fi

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

echo "==> 外観ごとに変わるアイコンを変換"
MIN_OS_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Resources/Info.plist)"
COMPILED="$WORK_DIR/compiled"
mkdir "$COMPILED"
xcrun actool Resources/AppIcon.icon --compile "$COMPILED" --app-icon AppIcon \
    --platform macosx --minimum-deployment-target "$MIN_OS_VERSION" \
    --output-partial-info-plist "$WORK_DIR/partial.plist" \
    --errors --warnings --output-format human-readable-text
cp "$COMPILED/Assets.car" Resources/Assets.car
echo "==> 完了: Resources/AppIcon.icns, Resources/Assets.car, docs/images/icon.png"
