import CoreGraphics

/// コマンドパレットとコンパクトパレットを表示する大きさ
public enum PaletteSize: String, CaseIterable, Sendable {
    /// 開く画面の広さに合わせて決める
    case automatic
    case standard
    case percent125
    case percent150
    case percent175
    case percent200

    /// 選んだ倍率。画面に合わせて決める `automatic` は nil
    var fixedScale: CGFloat? {
        switch self {
        case .automatic: return nil
        case .standard: return 1
        case .percent125: return 1.25
        case .percent150: return 1.5
        case .percent175: return 1.75
        case .percent200: return 2
        }
    }
}

/// パレットの文字と余白に掛ける倍率を決める計算（純粋関数のみ・テスト対象）
public enum PaletteSizeRules {
    /// 標準（100%）の大きさがちょうどよく見える画面の上限。自動では、これより大きな画面でだけ広げる
    private static let referenceScreenSize = CGSize(width: 1920, height: 1080)
    /// 基準の画面より大きくなった分のうち、パレットの拡大に回す割合。
    /// 1 にすると画面に対する割合は変わらないが、WQHD で 130% になり、実際に見ると少し大きすぎた
    private static let automaticGrowthRatio: CGFloat = 2 / 3
    private static let maximumScale: CGFloat = 2
    /// 倍率の刻み（1 / 20 = 5%）。Dock の出し入れのような小さな差で、文字の大きさが変わらないようにする
    private static let stepsPerUnit: CGFloat = 20

    /// 1 以上の倍率を返す。選んだ倍率では画面に収まらないときは、収まるところまで下げる
    ///
    /// - Parameters:
    ///   - paletteSize: 標準（100%）のコマンドパレットの大きさ
    ///   - visibleSize: 開く画面のうち、メニューバーと Dock を除いた広さ
    ///   - margin: 画面の端との間に空ける余白
    public static func scale(
        for size: PaletteSize,
        paletteSize: CGSize,
        visibleSize: CGSize,
        margin: CGFloat
    ) -> CGFloat {
        let preferred = size.fixedScale ?? automaticScale(visibleSize: visibleSize)
        let fitting = min(
            (visibleSize.width - margin * 2) / paletteSize.width,
            (visibleSize.height - margin * 2) / paletteSize.height
        )
        guard preferred > fitting else { return preferred }
        return max((fitting * stepsPerUnit).rounded(.down) / stepsPerUnit, 1)
    }

    /// 幅と高さのうち、基準の画面に対する割合が小さいほうに合わせる。
    /// 横長の画面で高さから、縦置きの画面で幅からはみ出さない
    private static func automaticScale(visibleSize: CGSize) -> CGFloat {
        let ratio = min(
            visibleSize.width / referenceScreenSize.width,
            visibleSize.height / referenceScreenSize.height
        )
        let scale = 1 + (ratio - 1) * automaticGrowthRatio
        let stepped = (scale * stepsPerUnit).rounded() / stepsPerUnit
        return min(max(stepped, 1), maximumScale)
    }
}
