import AppKit

/// 表示スタイルごとの窓の置き場所と、選択を動かすキーの割り当て。
/// どれも画面の情報を受け取って結果を返すだけの計算にしてある
enum PanelLayout {
    /// コマンドパレットの基本の大きさ。左に 9 行（⌘1〜⌘9）と 2 段のキーヒントが収まり、
    /// 右のプレビューにも十分な幅が残る大きさにする
    static let paletteSize = CGSize(width: 840, height: 600)
    /// 画面の上端からパレットの上端までの距離（画面の高さに対する割合）。
    /// 真ん中より少し上に置き、視線を大きく動かさずに済むようにする
    static let paletteTopInsetRatio: CGFloat = 0.14
    /// 画面の端との間に必ず空ける余白。影が隣の画面へ写り込まないようにする
    static let screenMargin: CGFloat = 16
    /// 画像編集中のパレットの幅の上限。編集画面のカード（`ImageEditorOverlay` の
    /// 最大 1440pt）と、その周りの余白 20pt ずつが収まる幅にする。
    /// これより狭い画面では、下端バーの画像編集と同じく画面の幅いっぱいまで使う
    /// （道具・色・リサイズ欄が 1 行に並ぶため、幅を割合で削ると窮屈になる）
    static let maxPaletteEditingWidth: CGFloat = 1480
    /// 画像編集中のパレットの高さ。画面に対する割合で広げ、低い画面でも下限までは確保しようとする
    static let paletteEditingHeightRatio: CGFloat = 0.88
    static let minPaletteEditingHeight: CGFloat = 720

    private static let leftArrowKeyCode: UInt16 = 123
    private static let rightArrowKeyCode: UInt16 = 124
    private static let downArrowKeyCode: UInt16 = 125
    private static let upArrowKeyCode: UInt16 = 126

    /// 開いたときのパレットの枠。マウスのある画面の `visibleFrame` の中だけに置き、
    /// 他の画面へはみ出さない
    static func paletteFrame(in visibleFrame: NSRect) -> NSRect {
        let size = fittedSize(paletteSize, in: visibleFrame)
        let top = visibleFrame.maxY - visibleFrame.height * paletteTopInsetRatio
        let proposed = NSRect(
            x: visibleFrame.midX - size.width / 2,
            y: top - size.height,
            width: size.width,
            height: size.height
        )
        return clamped(proposed, in: visibleFrame)
    }

    /// 画像編集中のパレットの枠。広げた分が画面からはみ出さないよう、画面の中央に置く
    static func paletteEditingFrame(in visibleFrame: NSRect) -> NSRect {
        let preferred = CGSize(
            width: maxPaletteEditingWidth,
            height: max(visibleFrame.height * paletteEditingHeightRatio, minPaletteEditingHeight)
        )
        let size = fittedSize(preferred, in: visibleFrame)
        let proposed = NSRect(
            x: visibleFrame.midX - size.width / 2,
            y: visibleFrame.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
        return clamped(proposed, in: visibleFrame)
    }

    /// 選択を前後へ動かすキーなら移動量を返す。スタイルごとに並びの向きが違うため、
    /// 下端バーは ← →、コマンドパレットは ↑ ↓ だけを受け付ける。
    /// 受け付けないほうの矢印は検索欄のカーソル移動に使えるよう nil を返す
    static func selectionDelta(forKeyCode keyCode: UInt16, style: PanelStyle) -> Int? {
        switch (style, keyCode) {
        case (.bottomBar, leftArrowKeyCode), (.commandPalette, upArrowKeyCode):
            return -1
        case (.bottomBar, rightArrowKeyCode), (.commandPalette, downArrowKeyCode):
            return 1
        default:
            return nil
        }
    }

    /// 余白を除いた画面に収まる大きさへ縮める
    private static func fittedSize(_ size: CGSize, in visibleFrame: NSRect) -> CGSize {
        let available = visibleFrame.insetBy(dx: screenMargin, dy: screenMargin)
        return CGSize(
            width: max(min(size.width, available.width), 0),
            height: max(min(size.height, available.height), 0)
        )
    }

    /// 枠が余白を除いた画面からはみ出す分だけ内側へずらす
    private static func clamped(_ frame: NSRect, in visibleFrame: NSRect) -> NSRect {
        let available = visibleFrame.insetBy(dx: screenMargin, dy: screenMargin)
        let x = min(max(frame.minX, available.minX), available.maxX - frame.width)
        let y = min(max(frame.minY, available.minY), available.maxY - frame.height)
        // 端数のまま置くと文字がにじむため、位置は整数へ丸める。
        // 大きさは切り捨てて、丸めで余白の外へ 1pt 出ないようにする
        return NSRect(
            x: x.rounded(),
            y: y.rounded(),
            width: frame.width.rounded(.down),
            height: frame.height.rounded(.down)
        )
    }
}
