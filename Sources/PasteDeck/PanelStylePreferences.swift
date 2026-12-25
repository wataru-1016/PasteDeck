import Foundation

/// 履歴パネルの表示スタイル。
///
/// 見た目の違いは `== .commandPalette` のような比較で書かず、下の性質で書く。
/// 比較で書くと、スタイルを足したときに直し忘れてもビルドが通り、黙って食い違う。
/// 性質のほうは網羅の `switch` にしてあるので、スタイルを足すとビルドが止まって気づける
enum PanelStyle: String, CaseIterable {
    /// 画面下端からスライドする横スクロールのカード列（従来の表示）
    case bottomBar
    /// 画面中央やや上に浮かぶ、縦リストと右プレビューのダイアログ
    case commandPalette
    /// コマンドパレットから右ペイン・キーヒント・ホバー操作を除いた、縦リスト 5 行ぶんの小さなダイアログ
    case compactPalette

    /// メニューに出す名前
    var title: String {
        switch self {
        case .bottomBar: return "下端バー"
        case .commandPalette: return "コマンドパレット"
        case .compactPalette: return "コンパクトパレット"
        }
    }

    /// 画面の中ほどに浮かぶダイアログか（下端バーは画面の下端に張り付く）。
    /// 窓の置き方・開閉のアニメーション・中身の張り方がこれで決まる
    var isFloatingDialog: Bool {
        switch self {
        case .bottomBar: return false
        case .commandPalette, .compactPalette: return true
        }
    }

    /// 履歴が縦に並ぶか。選択を動かす矢印（↑ ↓ か ← →）と、その表記がこれで決まる
    var isVerticalList: Bool { isFloatingDialog }

    /// 選択中の項目の概要を右ペインに常に出すか
    var showsPreviewPane: Bool {
        switch self {
        case .commandPalette: return true
        case .bottomBar, .compactPalette: return false
        }
    }

    /// 土台をガラスにし、履歴と内容だけを不透明の面に載せるか。
    /// macOS 26 より前にはガラスが無いので、従来の地のままにする
    var usesGlassBase: Bool {
        guard #available(macOS 26.0, *) else { return false }
        switch self {
        case .commandPalette, .compactPalette: return true
        case .bottomBar: return false
        }
    }

    /// 下端にキーヒント（と片手ホールド選択中の案内）を出すか
    var showsKeyHints: Bool {
        switch self {
        case .bottomBar, .commandPalette: return true
        case .compactPalette: return false
        }
    }

    /// 行やカードにポインタを合わせたとき、コピー・プレビュー・ピン・削除のボタンを出すか
    var showsHoverActions: Bool {
        switch self {
        case .bottomBar, .commandPalette: return true
        case .compactPalette: return false
        }
    }

    /// 上部の左端に PasteDeck のアイコンを出すか
    var showsHeaderIcon: Bool {
        switch self {
        case .bottomBar, .commandPalette: return true
        case .compactPalette: return false
        }
    }

    /// ピン留めの絞り込みチップに「ピン留め」の文字を出すか（出さないときはアイコンだけ）
    var showsPinnedChipTitle: Bool {
        switch self {
        case .bottomBar, .commandPalette: return true
        case .compactPalette: return false
        }
    }

    /// 拡大プレビュー（Space / ⌘Y）とテキスト編集の間、窓を通常のコマンドパレットの大きさへ
    /// 広げるか。コンパクトの窓のままでは、重ねる画面が小さすぎて読めない
    var expandsForOverlays: Bool {
        switch self {
        case .compactPalette: return true
        case .bottomBar, .commandPalette: return false
        }
    }

    /// 検索欄の右に表示中の件数を出すか
    var showsVisibleCount: Bool {
        switch self {
        case .bottomBar, .commandPalette: return true
        case .compactPalette: return false
        }
    }

    /// 種別チップとピンのチップの横に、キーの表示（Tab・⇧⌘P）を添えるか。
    /// 出さないときもキー操作そのものは効く（表示を省くだけ）
    var showsFilterKeycaps: Bool {
        switch self {
        case .bottomBar, .commandPalette: return true
        case .compactPalette: return false
        }
    }

    /// 行やカードに ⌘1〜⌘9 のキーの表示を出すか。出さないときも ⌘1〜⌘9 での貼り付けは効く
    var showsQuickPasteKeys: Bool {
        switch self {
        case .bottomBar, .commandPalette: return true
        case .compactPalette: return false
        }
    }

    /// ピンとシークレットモードのチップを並べて絞り込みの段の右端へ寄せ、
    /// シークレットモード中も「シークレット」の文字を出さずアイコンだけにするか。
    /// コンパクトは絞り込みの段の幅で窓の幅が決まるため、文字で広がると段が窓に収まらない
    /// （モード中であることは、チップの色とすぐ下の帯で分かる）
    var compactsTemporaryModeChip: Bool {
        switch self {
        case .compactPalette: return true
        case .bottomBar, .commandPalette: return false
        }
    }

    /// 窓が小さく、窓の高さを中身の定数から計算するか（上部の高さを固定し、帯や空の状態は
    /// 狭い幅でも読める短い文と、ボタンが潰れない並べ方にする。行の補助の文字は 1 本の文にして
    /// 末尾から省略する）
    var isCompactLayout: Bool {
        switch self {
        case .compactPalette: return true
        case .bottomBar, .commandPalette: return false
        }
    }

    /// 「パレットの位置」の設定（`PalettePlacement`）に従って、入力位置を起点に開けるか。
    /// 下端バーは画面の下端に張り付くので対象にしない
    var supportsCursorPlacement: Bool {
        switch self {
        case .commandPalette, .compactPalette: return true
        case .bottomBar: return false
        }
    }

    /// 選択を動かすキーの表記。`PanelController` のキー分岐と一致させる
    var moveKeysLabel: String { isVerticalList ? "↑ ↓" : "← →" }

    var previousKeyLabel: String { isVerticalList ? "↑" : "←" }

    var nextKeyLabel: String { isVerticalList ? "↓" : "→" }
}

enum PanelStylePreferences {
    private static let key = "panel.style"

    /// 内容を見ながら選べるので、既定はコマンドパレットにする
    static let defaultStyle = PanelStyle.commandPalette

    static func load() -> PanelStyle {
        UserDefaults.standard.string(forKey: key).flatMap(PanelStyle.init(rawValue:)) ?? defaultStyle
    }

    static func save(_ style: PanelStyle) {
        UserDefaults.standard.set(style.rawValue, forKey: key)
    }
}
