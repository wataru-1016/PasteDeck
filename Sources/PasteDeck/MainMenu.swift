import AppKit

/// 標準のテキスト編集ショートカットを有効にするためのメインメニュー。
///
/// ⌘A や ⌘C は responder chain へ直接届くのではなく、メインメニューのキー等価として
/// 配送される。`.accessory` なアプリはメニューバーを表示しないためメニュー自体は
/// 目に見えないが、登録していないと検索欄で ⌘A・⌘C・⌘X・⌘V・⌘Z がすべて無反応になる。
enum MainMenu {
    static func make(settingsTarget: AnyObject, settingsAction: Selector) -> NSMenu {
        let menu = NSMenu()

        // 先頭のメニューはアプリケーションメニューとして扱われる。目には見えないが、
        // メニューバーのアイコンが隠れていても ⌘, と ⌘Q が効くように項目を置く
        let appItem = NSMenuItem()
        appItem.submenu = appMenu(settingsTarget: settingsTarget, settingsAction: settingsAction)
        menu.addItem(appItem)

        let editItem = NSMenuItem()
        editItem.submenu = editMenu()
        menu.addItem(editItem)

        return menu
    }

    private static func appMenu(settingsTarget: AnyObject, settingsAction: Selector) -> NSMenu {
        let menu = NSMenu(title: "PasteDeck")
        let settingsItem = menu.addItem(withTitle: "設定…", action: settingsAction, keyEquivalent: ",")
        settingsItem.target = settingsTarget
        menu.addItem(.separator())
        menu.addItem(
            withTitle: "PasteDeck を終了",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        return menu
    }

    private static func editMenu() -> NSMenu {
        let menu = NSMenu(title: "編集")

        // undo: / redo: は Swift から参照できる宣言がないためセレクタ名で指定する
        menu.addItem(withTitle: "取り消す", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = menu.addItem(
            withTitle: "やり直す",
            action: Selector(("redo:")),
            keyEquivalent: "z"
        )
        redoItem.keyEquivalentModifierMask = [.command, .shift]

        menu.addItem(.separator())
        menu.addItem(withTitle: "カット", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: "コピー", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: "ペースト", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        menu.addItem(
            withTitle: "すべてを選択",
            action: #selector(NSText.selectAll(_:)),
            keyEquivalent: "a"
        )

        return menu
    }
}
