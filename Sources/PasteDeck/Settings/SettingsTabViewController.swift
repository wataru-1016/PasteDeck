import AppKit
import SwiftUI

/// 設定のタブを、ウィンドウ上端のツールバーに並べる。
///
/// SwiftUI の `TabView` は、macOS の版によってタブがウィンドウの中に並んだりツールバーへ
/// 移ったりする。どの版でもシステムの設定ウィンドウと同じ並べ方になるよう、AppKit に任せる
final class SettingsTabViewController: NSTabViewController {
    /// タブを移ったときに呼ぶ。引数は離れたタブ
    var onLeave: ((SettingsTab) -> Void)?
    private var currentTab: SettingsTab = .general

    init(makePane: (SettingsTab) -> SettingsView) {
        super.init(nibName: nil, bundle: nil)
        tabStyle = .toolbar
        for tab in SettingsTab.allCases {
            let host = NSHostingController(rootView: makePane(tab))
            // 大きさは `contentSize` で決める。SwiftUI からも伝えると、切り替えの途中で取り合いになる
            host.sizingOptions = []
            host.title = tab.title
            host.preferredContentSize = tab.contentSize
            let item = NSTabViewItem(viewController: host)
            item.label = tab.title
            item.image = NSImage(systemSymbolName: tab.symbolName, accessibilityDescription: nil)
            addTabViewItem(item)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) は使わない")
    }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        guard let tab = SettingsTab(rawValue: selectedTabViewItemIndex) else { return }
        let previous = currentTab
        currentTab = tab
        if previous != tab { onLeave?(previous) }
        fitWindow(to: tab)
    }

    /// ウィンドウの名前と高さを、表示中のタブに合わせる。上端の位置は動かさない
    func fitWindow(to tab: SettingsTab? = nil) {
        guard let window = view.window else { return }
        let tab = tab ?? currentTab
        window.title = tab.title

        let size = window.frameRect(forContentRect: NSRect(origin: .zero, size: tab.contentSize)).size
        let frame = NSRect(
            x: window.frame.minX,
            y: window.frame.maxY - size.height,
            width: size.width,
            height: size.height
        )
        guard frame != window.frame else { return }
        window.setFrame(frame, display: true, animate: window.isVisible && !DisplayAccessibility.reducesMotion)
    }
}
