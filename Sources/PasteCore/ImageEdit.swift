import CoreGraphics
import Foundation

/// 画像編集（⌘E）で使う道具。
/// 宣言した順がツールバーの並びであり、数字キー（1〜9、0）の割り当てでもある
public enum ImageTool: String, Equatable, CaseIterable, Sendable {
    /// 塗りつぶした矩形。見せたくない部分を隠すのに使う
    case redaction
    /// 選んだ範囲を粗くして読めなくする
    case mosaic
    /// フリーハンドの線
    case pen
    /// 半透明の線
    case highlighter
    /// 矢印
    case arrow
    /// 枠だけの四角。中身は塗らない（塗って隠すのは `redaction`）
    case rectangle
    /// 枠だけの楕円。ドラッグした範囲に収まる大きさになる
    case ellipse
    /// 文字の書き込み
    case text
    /// 連番の印
    case stamp
    /// 切り抜き範囲の指定
    case crop

    /// ドラッグの通過点をすべて形に使うか。false なら始点と終点だけで形が決まる
    public var usesAllPoints: Bool { self == .pen || self == .highlighter }

    /// 色と寸法（線なら太さ、文字なら大きさ）を選べる道具か。
    ///
    /// 隠す道具（黒塗り・モザイク）とトリミングでは選ばせない。半透明の色や
    /// 粗さの足りないモザイクを選べてしまうと、隠したつもりで隠せていない画像ができる
    public var usesStyle: Bool {
        switch self {
        case .pen, .highlighter, .arrow, .rectangle, .ellipse, .text, .stamp: return true
        case .redaction, .mosaic, .crop: return false
        }
    }

    /// 置いた後に選んで直せる道具か。
    ///
    /// 隠す道具（黒塗り・モザイク）は対象にしない。動かしたことに気づかないまま保存すると、
    /// 隠したはずの中身が出てしまう。取り消し（⌘Z）だけで直す
    public var isSelectable: Bool {
        switch self {
        case .pen, .highlighter, .arrow, .rectangle, .ellipse, .text, .stamp: return true
        case .redaction, .mosaic, .crop: return false
        }
    }

    /// 実際に使う色。選べない道具は不透明な黒で固定する
    public func color(selected: StrokeColor) -> StrokeColor {
        guard usesStyle else { return .black }
        guard self == .highlighter else { return selected }
        return StrokeColor(red: selected.red, green: selected.green, blue: selected.blue, alpha: 0.4)
    }

    /// ツールバーで区切る用途のまとまり
    public var group: ImageToolGroup {
        switch self {
        case .redaction, .mosaic: return .conceal
        case .pen, .highlighter: return .draw
        case .arrow, .rectangle, .ellipse, .text, .stamp: return .shape
        case .crop: return .crop
        }
    }

    /// 画像の上で押したときだけ操作を始めるか。
    ///
    /// 押した 1 点がそのまま形になる道具（番号・文字・ペンの点）は、画像の外を押したときに
    /// 端へ寄せて置くと、狙っていない場所に残る。範囲で決まる道具は、外から引き始めると
    /// 画像の端にぴったり揃えられるので、従来どおり端へ寄せて受け付ける
    public var startsOnImageOnly: Bool {
        switch self {
        case .pen, .highlighter, .text, .stamp: return true
        case .redaction, .mosaic, .arrow, .rectangle, .ellipse, .crop: return false
        }
    }
}

/// 道具の用途のまとまり。宣言した順がツールバーで区切る順になる。
/// 各まとまりの道具は `ImageTool` の宣言順のまま並べ、数字キーとの対応を崩さない
public enum ImageToolGroup: String, Equatable, CaseIterable, Sendable {
    /// 黒塗り・モザイク
    case conceal
    /// ペン・ハイライター
    case draw
    /// 矢印・四角・丸・テキスト・番号
    case shape
    /// トリミング
    case crop

    /// このまとまりに入る道具（`ImageTool` の宣言順）
    public var tools: [ImageTool] {
        ImageTool.allCases.filter { $0.group == self }
    }
}

/// 描画色。PasteCore は AppKit に依存しないため RGBA の値で持つ
public struct StrokeColor: Equatable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// 黒塗り用。隠す用途なので不透明でなければならない
    public static let black = StrokeColor(red: 0, green: 0, blue: 0)
    /// 注釈用の赤。スクリーンショットの地の色に埋もれない彩度にする
    public static let marker = StrokeColor(red: 0.91, green: 0.17, blue: 0.16)

    /// 選べる色。白と黒も混ぜてあるのは、地の色と同系統になって
    /// 文字や矢印が見えなくなったときの逃げ道を残すため
    public static let choices: [StrokeColorChoice] = [
        StrokeColorChoice(name: "赤", color: .marker),
        StrokeColorChoice(name: "黄", color: StrokeColor(red: 0.98, green: 0.74, blue: 0.09)),
        StrokeColorChoice(name: "緑", color: StrokeColor(red: 0.16, green: 0.68, blue: 0.35)),
        StrokeColorChoice(name: "青", color: StrokeColor(red: 0.11, green: 0.47, blue: 0.95)),
        StrokeColorChoice(name: "白", color: StrokeColor(red: 1, green: 1, blue: 1)),
        StrokeColorChoice(name: "黒", color: .black),
    ]
}

/// 色の選択肢 1 つ分
public struct StrokeColorChoice: Equatable, Sendable, Identifiable {
    public let name: String
    public let color: StrokeColor

    public var id: String { name }

    public init(name: String, color: StrokeColor) {
        self.name = name
        self.color = color
    }
}

/// 線の太さの選択。実際の寸法は画像の大きさにも比例させる
/// （`ImageEditRules.lineWidth(forImageSize:weight:)`）。
/// 文字の大きさはこれを使わず、ピクセルで直に指定する（`ImageStroke.fontSize`）
public enum StrokeWeight: String, Equatable, CaseIterable, Sendable {
    case thin
    case regular
    case bold

    /// 標準の太さに対する倍率
    public var multiplier: CGFloat {
        switch self {
        case .thin: return 0.6
        case .regular: return 1
        case .bold: return 1.8
        }
    }
}

/// 1 回の操作で確定した描き込み。
/// 座標は元画像のピクセル（左上原点）で、線幅も画像ピクセル単位
public struct ImageStroke: Equatable, Sendable {
    /// ハイライターの、線の太さに対する倍率。蛍光ペンらしく幅を持たせる
    private static let highlighterWidthRatio: CGFloat = 3.5

    public let tool: ImageTool
    public let points: [CGPoint]
    /// 線の太さ（画像ピクセル）
    public let lineWidth: CGFloat
    /// 実際に描く色。`tool` が色を選べない道具なら、渡した色に関わらず黒になる
    public let color: StrokeColor
    /// `tool == .text` のときに書き込む文字。複数行なら改行で区切る。ほかの道具では空
    public let text: String
    /// 書き込む文字の大きさ（画像ピクセル）。`tool == .text` のときだけ意味を持つ。
    /// プレビューと保存で同じ値を使うため、比率ではなく確定した寸法として持つ
    public let fontSize: CGFloat
    public let stampNumber: Int?
    public let stampDiameter: CGFloat?

    /// - Parameter fontSize: 文字の大きさ（画像ピクセル）。省略すると線の太さから決まる
    public init(
        tool: ImageTool,
        points: [CGPoint],
        lineWidth: CGFloat,
        color: StrokeColor = .marker,
        text: String = "",
        fontSize: CGFloat? = nil,
        stampNumber: Int? = nil,
        stampDiameter: CGFloat? = nil
    ) {
        self.tool = tool
        self.points = points
        self.lineWidth = lineWidth
        // 道具に色を決めさせる。呼び出し側の渡し忘れで黒塗りが赤くなるような
        // 取り違えは、隠し損ねに直結するので型の側で防ぐ
        self.color = tool.color(selected: color)
        self.text = text
        self.fontSize = fontSize ?? ImageEditRules.fontSize(forLineWidth: lineWidth)
        self.stampNumber = stampNumber
        self.stampDiameter = stampDiameter
    }

    /// 一部だけを変えた写しを返す。渡さなかった値はそのまま引き継ぐ。
    /// `init` は省いた文字の大きさを線の太さから決め直すので、写しは必ずここを通して作る
    public func with(
        points: [CGPoint]? = nil,
        lineWidth: CGFloat? = nil,
        color: StrokeColor? = nil,
        text: String? = nil,
        fontSize: CGFloat? = nil,
        stampNumber: Int? = nil,
        stampDiameter: CGFloat? = nil
    ) -> ImageStroke {
        ImageStroke(
            tool: tool,
            points: points ?? self.points,
            lineWidth: lineWidth ?? self.lineWidth,
            color: color ?? self.color,
            text: text ?? self.text,
            fontSize: fontSize ?? self.fontSize,
            stampNumber: stampNumber ?? self.stampNumber,
            stampDiameter: stampDiameter ?? self.stampDiameter
        )
    }

    /// 実際に引く線の幅（画像ピクセル）。画面・保存・当たり判定で同じ値を使う
    public var drawnLineWidth: CGFloat {
        tool == .highlighter ? lineWidth * Self.highlighterWidthRatio : lineWidth
    }

    /// 始点と終点。矢印と、四角・丸・黒塗りなど範囲で決まる形はこの 2 点だけで決まる
    public var endpoints: (from: CGPoint, to: CGPoint)? {
        guard points.count >= 2, let from = points.first, let to = points.last else { return nil }
        return (from, to)
    }

    /// 矩形として見たときの範囲。ドラッグの向きに依らず正の幅・高さになる
    public var rect: CGRect? {
        guard let endpoints else { return nil }
        return ImageEditRules.rect(from: endpoints.from, to: endpoints.to)
    }
}

/// 編集した画像の保存のしかた。
///
/// 取り違えると元の画像が戻せなくなるため、呼び出し側で bool を回さず名前で扱う
public enum ImageSaveMode: String, Equatable, CaseIterable, Sendable {
    /// 元のアイテムを編集後の画像で置き換える（履歴の件数は増えない）
    case overwrite
    /// 元のアイテムを残したまま、編集後の画像を履歴へ追加する
    case addNew
}

/// 編集中の内容へ加える 1 手。ドラッグ中の下書きもこの形で持つ。
///
/// 座標はトリミング後の座標系へ移さず、常に元画像のピクセルで持つ。
/// 移してしまうと、トリミングを取り消したときに描き込みの位置がずれる
public enum ImageEdit: Equatable, Sendable {
    case stroke(ImageStroke)
    case crop(CGRect)
}

/// 画像に置いた注釈 1 つ。識別子で、選ぶ・動かす・消す対象を指す
public struct ImageAnnotation: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let stroke: ImageStroke

    public init(id: UUID = UUID(), stroke: ImageStroke) {
        self.id = id
        self.stroke = stroke
    }
}

/// 編集中の内容。画面の表示と保存は、これだけを見て描く。
///
/// 選んでいる注釈のような操作の途中の状態は持たない。持たせなければ、
/// 保存の処理は選択を知りようがなく、選択枠が画像に写り込むことを構造で防げる
public struct ImageEditContent: Equatable, Sendable {
    public static let empty = ImageEditContent()

    /// 置いた順の注釈。後ろほど手前に描く
    public let annotations: [ImageAnnotation]
    /// 切り抜く範囲（元画像のピクセル）。nil なら切り抜いていない
    public let crop: CGRect?
    /// 最初の番号。番号の注釈は、置いた順にここから 1 ずつ増える
    public let stampStart: Int

    public init(annotations: [ImageAnnotation] = [], crop: CGRect? = nil, stampStart: Int = 1) {
        self.annotations = annotations
        self.crop = crop
        self.stampStart = stampStart
    }

    /// 描き込みを、描く順に並べたもの
    public var strokes: [ImageStroke] { annotations.map(\.stroke) }

    /// 1 手を加えた内容を返す。誤クリック相当の描き込みや小さすぎる切り抜きなら nil（何も変えない）。
    /// 切り抜きは、今の範囲と重なる部分だけを残す
    public func applying(_ edit: ImageEdit, imageSize: CGSize) -> ImageEditContent? {
        switch edit {
        case .stroke(let stroke):
            guard ImageEditRules.isDrawable(stroke) else { return nil }
            return replacingAnnotations(annotations + [ImageAnnotation(stroke: stroke)])
        case .crop(let rect):
            let current = ImageEditRules.cropRect(in: self, imageSize: imageSize)
            guard ImageEditRules.isValidCrop(rect, in: current) else { return nil }
            return ImageEditContent(
                annotations: annotations,
                crop: rect.intersection(current),
                stampStart: stampStart
            )
        }
    }
}

/// 画像の書き出し形式。対応状況の確認はアプリ側で行う。
public enum ImageExportFormat: String, CaseIterable, Sendable {
    case png, jpeg, heic, avif
    public var fileExtension: String { self == .jpeg ? "jpg" : rawValue }
    public var typeIdentifier: String { self == .jpeg ? "public.jpeg" : "public." + rawValue }
    public var label: String { rawValue.uppercased() }
}
