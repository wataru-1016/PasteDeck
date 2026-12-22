import CoreGraphics

/// 画像編集（⌘E）の窓の大きさを、画像に合わせて決める計算（純粋関数のみ・テスト対象）
public enum ImageEditWindowRules {
    /// `maximum` の窓で見せるのと同じ倍率のまま、画像のまわりの余りを削った大きさ。
    /// 小さな画像で `minimum` を下回るときは `minimum` に揃える。
    ///
    /// - Parameters:
    ///   - imageSize: 画像のピクセル数。読み込みが終わるまでと、読み込めなかったときは nil（`minimum` を返す）
    ///   - chrome: 窓のうち、画像を置けない部分（道具・設定・余白）の幅と高さの合計
    ///   - maximum: 上限。画面が狭くて `minimum` に届かないときは、こちらを優先する
    public static func windowSize(
        forImageSize imageSize: CGSize?,
        chrome: CGSize,
        minimum: CGSize,
        maximum: CGSize
    ) -> CGSize {
        let display = imageSize.map { size in
            ImageEditRules.fit(sourceSize: size, in: CGSize(
                width: maximum.width - chrome.width,
                height: maximum.height - chrome.height
            )).displayRect.size
        } ?? .zero
        // 端数は切り上げる。1pt でも足りないと、等倍で見せられる画像がわずかに縮んでにじむ
        return CGSize(
            width: min(max((display.width + chrome.width).rounded(.up), minimum.width), maximum.width),
            height: min(max((display.height + chrome.height).rounded(.up), minimum.height), maximum.height)
        )
    }
}
