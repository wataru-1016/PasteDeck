import AppKit
import PasteCore
import QuartzCore
import SwiftUI

/// 借りたフォーカスでキー入力を受けられる borderless パネル
private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// 履歴パネルの表示・非表示とキーボード操作を管理する。
/// 表示スタイルは 3 つあり、下端バーは画面下からスライドイン、コマンドパレット
/// （通常とコンパクト）は画面中央やや上にフェードインする。どれも同じ窓と ViewModel を使い回す。
/// .nonactivatingPanel を使い、前面アプリをアクティブなまま保つのが貼り付けの要。
final class PanelController: NSObject, NSWindowDelegate {
    private static let panelHeight: CGFloat = 340
    /// クイックプレビュー中の高さ。長文や高精細な画像を見やすくしつつ、
    /// 画像編集よりは控えめにして「閲覧だけ」と「描き込み」の切り替えを直感的にする
    private static let previewHeightRatio: CGFloat = 0.72
    private static let minPreviewPanelHeight: CGFloat = 560
    private static let showDuration: TimeInterval = 0.22
    private static let hideDuration: TimeInterval = 0.16
    private static let resizeDuration: TimeInterval = 0.18
    /// 畳んだときの窓の高さ。0 は AppKit が最小サイズへ丸めることがあるため 1 にする
    private static let collapsedHeight: CGFloat = 1
    /// キー判定で意味を持つ修飾キー。`.deviceIndependentFlagsMask` には capsLock や
    /// numericPad も含まれるため、そのまま完全一致で比べると Caps Lock を点けている
    /// だけで ⌘P が成立しなくなる。判定に使う 4 つだけに絞る
    private static let significantModifiers: NSEvent.ModifierFlags = [.command, .shift, .option, .control]

    private let panel: KeyablePanel
    private let hostingView: NSHostingView<PanelRootView>
    let viewModel: PanelViewModel
    private var keyMonitor: Any?
    private var holdEventMonitor: Any?
    private var holdTimer: Timer?
    private var holdState = HoldSelectStateMachine()
    private var holdRequiredModifiers: HotkeyShortcut.Modifiers = []
    private(set) var isShown = false
    private var isAnimatingOut = false
    /// パネルを開いてから、Tab でフォーカスを動かしたか
    private var hasMovedFocusByTab = false
    /// いま中身に与えている高さ。プレビューと画像編集の間だけ `panelHeight` より高くなる（下端バー用）
    private var contentHeight = PanelController.panelHeight
    /// 表示中のスタイル。開くときに設定から読み、閉じるまで変えない。
    /// 開いている間に切り替えると、窓の置き方と中身の並びが食い違うため
    private var activeStyle: PanelStyle = .bottomBar
    /// コマンドパレットを開いたときの枠。画像編集で広げたあと、ここへ戻す
    private var paletteBaseFrame: NSRect = .zero
    /// コンパクトパレットで、拡大プレビューとテキスト編集の間だけ広げる枠
    /// （通常のコマンドパレットと同じ大きさ）。開いたときと同じ画面から計算して覚えておく
    private var paletteExpandedFrame: NSRect = .zero
    /// コマンドパレットの窓が向かっている枠。アニメーションの途中では `panel.frame` が追いついていない
    private var paletteTargetFrame: NSRect = .zero

    /// 貼り付け実行時の処理。AppDelegate が設定する
    var onPaste: ((ClipboardItem, _ alternate: Bool) -> Void)?
    var onCopy: ((ClipboardItem, Bool) -> Void)?
    var onPasteMultiple: (([ClipboardItem], Bool) -> Void)?
    var onCopyMultiple: (([ClipboardItem], Bool) -> Void)?

    init(viewModel: PanelViewModel) {
        self.viewModel = viewModel
        self.hostingView = NSHostingView(rootView: PanelRootView(viewModel: viewModel))
        self.panel = KeyablePanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        super.init()

        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        // パネルは前面アプリをアクティブにしたまま出すので、このアプリは常に非アクティブ。
        // AppKit は既定で非アクティブなアプリの窓にツールチップを出さず、
        // 道具の名前やキーの案内（`.help`）がどこにも出なくなる
        panel.allowsToolTipsWhenApplicationIsInactive = true
        // isFloatingPanel = true は level を .floating へ上書きするため使わない

        // 中身は contentView に直接せず、入れ物の NSView に「上端固定」でぶら下げる。
        // 表示・非表示は窓の高さだけを変えるスライドで（理由は show() のコメントを参照）、
        // 高さが変わる間の追従は autoresizing（下側の余白だけが伸縮）に任せる
        hostingView.autoresizingMask = [.width, .minYMargin]
        let container = NSView()
        container.addSubview(hostingView)
        panel.contentView = container
        panel.delegate = self

        viewModel.onHoldInteraction = { [weak self] in self?.stopHoldSession() }
        viewModel.onActivate = { [weak self] item, alternate in
            // 閉じアニメーション中のダブルクリックで、パネルがまだ key のうちに
            // ⌘V が合成されるのを防ぐ（表示中のときだけ受け付ける）
            guard let self, self.isShown else { return }
            self.hide { self.onPaste?(item, alternate) }
        }
        viewModel.onCopy = { [weak self] item, alternate in
            guard let self, self.isShown else { return }
            self.hide { self.onCopy?(item, alternate) }
        }
        viewModel.onActivateMultiple = { [weak self] items, alternate in
            guard let self, self.isShown else { return }
            self.hide { self.onPasteMultiple?(items, alternate) }
        }
        viewModel.onCopyMultiple = { [weak self] items, alternate in
            guard let self, self.isShown else { return }
            self.hide { self.onCopyMultiple?(items, alternate) }
        }
        viewModel.onPanelHeightModeChange = { [weak self] mode in
            self?.setHeightMode(mode)
        }
        viewModel.onDragEnded = { [weak self] didDrop in
            guard let self else { return }
            // 渡し終えたら閉じる。貼り付けと同じで、用が済んだパネルが置いた先に
            // 覆いかぶさったままにならないようにする。
            // 置かずに放した場合でも、運んでいる間にフォーカスが他へ移っていれば閉じる
            // （その間は windowDidResignKey の自動クローズを止めているため）
            if didDrop || !self.panel.isKeyWindow { self.hide() }
        }
        installKeyMonitor()
    }

    deinit {
        holdTimer?.invalidate()
        if let holdEventMonitor { NSEvent.removeMonitor(holdEventMonitor) }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
    }

    func handlePanelHotkey(requiredModifiers: HotkeyShortcut.Modifiers, holdSelectEnabled: Bool) {
        if !isShown {
            show()
            guard isShown, holdSelectEnabled,
                  !HoldSelectStateMachine.areAllRequiredModifiersReleased(
                    current: Self.currentModifiers(), required: requiredModifiers
                  ) else { return }
            holdRequiredModifiers = requiredModifiers
            holdState.openedByHotkey(modifiersHeld: true)
            startHoldMonitoring()
        } else if holdState.phase != .inactive {
            if holdState.hotkeyPressedAgain() == .moveNext {
                viewModel.moveSelection(1)
                viewModel.setHoldSelecting(true)
            }
        } else {
            hide()
        }
    }

    func showAndEdit(itemID: UUID) {
        if !isShown { show() }
        guard isShown else { return }
        viewModel.beginQuickEdit(itemID: itemID)
    }

    private static func currentModifiers() -> HotkeyShortcut.Modifiers {
        let flags = NSEvent.modifierFlags
        var modifiers: HotkeyShortcut.Modifiers = []
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.control) { modifiers.insert(.control) }
        return modifiers
    }

    private func startHoldMonitoring() {
        stopHoldMonitoring()
        holdEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .flagsChanged { self.checkHoldModifiers() }
            else { self.stopHoldSession() }
            return event
        }
        let timer = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
            self?.checkHoldModifiers()
        }
        RunLoop.main.add(timer, forMode: .common)
        holdTimer = timer
    }

    private func checkHoldModifiers() {
        guard holdState.phase != .inactive else { return }
        if !isShown || viewModel.isEditing || viewModel.isPreviewing {
            stopHoldSession()
            return
        }
        guard HoldSelectStateMachine.areAllRequiredModifiersReleased(
            current: Self.currentModifiers(), required: holdRequiredModifiers
        ) else { return }
        let action = holdState.modifiersReleased()
        stopHoldSession()
        if action == .confirmPaste { viewModel.activateSelected(alternate: false) }
    }

    private func stopHoldMonitoring() {
        holdTimer?.invalidate()
        holdTimer = nil
        if let holdEventMonitor { NSEvent.removeMonitor(holdEventMonitor) }
        holdEventMonitor = nil
    }

    private func stopHoldSession() {
        stopHoldMonitoring()
        holdState.reset()
        viewModel.setHoldSelecting(false)
    }

    func toggle() {
        isShown ? hide() : show()
    }

    func show() {
        guard !isShown, !isAnimatingOut else { return }

        // メニューや設定ウィンドウで切り替えた設定は、次に開くときから効かせる
        let style = PanelStylePreferences.load()
        // 入力位置は、パネルがキーウィンドウになる前（前面のアプリにフォーカスがある間）に調べる
        let anchor = style.supportsCursorPlacement && PalettePlacementPreferences.load() == .cursor
            ? cursorAnchor()
            : nil
        guard let screen = anchor?.screen ?? screenWithMouse() else { return }

        activeStyle = style
        hasMovedFocusByTab = false
        viewModel.setPanelStyle(activeStyle)
        switch activeStyle {
        case .bottomBar:
            showBottomBar(in: screen.visibleFrame)
        case .commandPalette, .compactPalette:
            showPalette(in: screen.visibleFrame, anchor: anchor?.rect)
        }
    }

    /// カーソル位置を起点に開くときの起点と、その起点がある画面。
    /// 入力位置（キャレット、分からなければ入力欄の枠）が分かればそれを、
    /// 分からなければマウスポインタの位置を使う
    private func cursorAnchor() -> (rect: NSRect, screen: NSScreen)? {
        if let caret = CaretLocator.inputAnchorRect(),
           let screen = Self.screen(containing: NSPoint(x: caret.minX, y: caret.midY)) {
            return (caret, screen)
        }
        guard let screen = screenWithMouse() else { return nil }
        return (NSRect(origin: NSEvent.mouseLocation, size: .zero), screen)
    }

    private func showBottomBar(in visibleFrame: NSRect) {
        let endFrame = NSRect(
            x: visibleFrame.minX,
            y: visibleFrame.minY,
            width: visibleFrame.width,
            height: Self.panelHeight
        )
        // 窓ごと画面の下の外からスライドさせてはいけない。ディスプレイを縦に並べていると
        // 「上の画面の下端の外」は下の画面の上端そのものなので、アニメーションの間だけ
        // 下の画面に映ってしまう。窓は最初から表示先の画面内に置き、高さだけを広げる。
        // 中身は窓の上端に固定してあり、窓の外は描画されないため、見た目は同じ
        // スライドインのまま他の画面には一切はみ出さない。
        // 「視差効果を減らす」がオンのときは、最初から最終の高さに置いてフェードインする
        let fadesIn = DisplayAccessibility.reducesMotion
        var startFrame = endFrame
        if !fadesIn { startFrame.size.height = Self.collapsedHeight }

        contentHeight = Self.panelHeight
        viewModel.panelWillShow()
        // コマンドパレットを閉じたあとの状態が残っていても、ここで下端バー用に戻す
        panel.alphaValue = fadesIn ? 0 : 1
        panel.setFrame(startFrame, display: false)
        hostingView.autoresizingMask = [.width, .minYMargin]
        pinContentToTop()
        panel.makeKeyAndOrderFront(nil)
        isShown = true
        if fadesIn {
            fade(to: 1, duration: Self.showDuration) { [weak self] in self?.panel.invalidateShadow() }
        } else {
            animate(to: endFrame, duration: Self.showDuration)
        }
        viewModel.panelDidShow()
    }

    /// コマンドパレットは画面の中ほどに浮かぶため、スライドではなくその場でフェードインする。
    /// 枠は最初から最終の位置に置くので、隣の画面へ映り込むことはない。
    /// コンパクトパレットも同じ開き方で、枠だけが小さい
    /// `anchor` があるとき（「パレットの位置」で「カーソル位置」を選んでいるとき）は、そこを起点に置く
    private func showPalette(in visibleFrame: NSRect, anchor: NSRect?) {
        let scale = PanelLayout.paletteScale(for: PaletteSizePreferences.load(), in: visibleFrame)
        viewModel.setPaletteScale(scale)

        let frame: NSRect
        if let anchor {
            if activeStyle.expandsForOverlays {
                frame = PanelLayout.compactPaletteFrame(anchoredTo: anchor, in: visibleFrame, scale: scale)
                paletteExpandedFrame = PanelLayout.paletteExpandedFrame(
                    around: frame,
                    in: visibleFrame,
                    scale: scale
                )
            } else {
                frame = PanelLayout.paletteFrame(anchoredTo: anchor, in: visibleFrame, scale: scale)
                paletteExpandedFrame = frame
            }
        } else {
            paletteExpandedFrame = PanelLayout.paletteFrame(in: visibleFrame, scale: scale)
            frame = activeStyle.expandsForOverlays
                ? PanelLayout.compactPaletteFrame(in: visibleFrame, scale: scale)
                : paletteExpandedFrame
        }
        paletteBaseFrame = frame
        paletteTargetFrame = frame

        viewModel.panelWillShow()
        panel.alphaValue = 0
        panel.setFrame(frame, display: false)
        fillContent()
        panel.makeKeyAndOrderFront(nil)
        isShown = true
        fade(to: 1, duration: Self.showDuration) { [weak self] in
            // 窓の影は中身の形から作られる。前面に出した時点ではまだ中身が描かれて
            // いないことがあるため、出しきったところで描き直させる
            self?.panel.invalidateShadow()
        }
        viewModel.panelDidShow()
    }

    func hide(completion: (() -> Void)? = nil) {
        stopHoldSession()
        guard isShown, !isAnimatingOut else {
            completion?()
            return
        }
        isAnimatingOut = true
        isShown = false
        viewModel.panelWillHide()

        // 窓を下ろしてから completion を呼ぶ。貼り付け（⌘V の合成）や画面の読み取りは、
        // パネルが前面から消えていることを前提にしている
        let finish: () -> Void = { [weak self] in
            self?.panel.orderOut(nil)
            self?.isAnimatingOut = false
            completion?()
        }
        switch activeStyle {
        case .bottomBar where DisplayAccessibility.reducesMotion:
            fade(to: 0, duration: Self.hideDuration, completion: finish)
        case .bottomBar:
            // show() と同じ理由で、画面外へ動かす代わりに高さを畳んで消す
            var downFrame = panel.frame
            downFrame.size.height = Self.collapsedHeight
            animate(to: downFrame, duration: Self.hideDuration, completion: finish)
        case .commandPalette, .compactPalette:
            fade(to: 0, duration: Self.hideDuration, completion: finish)
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        // カードを運んでいる間は閉じない。窓を下ろすと運んでいるものの出どころが
        // 無くなり、置く前にドラッグごと取り消されてしまう。
        // 運び終えたあとの後始末は onDragEnded で行う
        guard !viewModel.isDraggingCard else { return }
        if isShown {
            hide()
        }
    }

    // MARK: - キーボード操作

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isShown, self.panel.isKeyWindow else { return event }
            return self.handleKey(event)
        }
    }

    /// 検索欄で未確定の変換文字列（marked text）を持っているか。
    /// SwiftUI の `TextField` はフィールドエディタ（`NSTextView`）を first responder にするため、
    /// `NSTextInputClient` として問い合わせられる
    private var isComposingText: Bool {
        guard let client = panel.firstResponder as? NSTextInputClient else { return false }
        return client.hasMarkedText()
    }

    /// 消費したら nil、検索フィールドへ流すならイベントを返す
    private func handleKey(_ event: NSEvent) -> NSEvent? {
        if holdState.phase != .inactive {
            if event.keyCode == 53 {
                _ = holdState.cancelByEscape()
                stopHoldSession()
                hide()
                return nil
            }
            stopHoldSession()
        }
        let modifiers = event.modifierFlags.intersection(Self.significantModifiers)

        // 確認を出している間は、裏の編集欄（変換中の文字も含む）へキーを通さない
        if viewModel.isConfirmingDiscard {
            handleDiscardConfirmationKey(event, modifiers: modifiers)
            return nil
        }

        // 日本語入力の変換中はすべてのキーを IME へ渡す。↩ は変換の確定、← → は
        // 変換範囲の調整、↑ ↓ は候補の選択、esc は変換の取り消しに使われるため、
        // ここで奪うと検索が打てない（コマンドパレットの ↑ ↓ もこの判定より後で扱う）
        if isComposingText {
            // 画像に打つ文字の大きさ（⌘+ / ⌘-）だけは、変換に使われないので先に受ける
            return imageEditingKeys.changeFontSize(event, modifiers: modifiers) ? nil : event
        }

        if isFocusingControl(event, modifiers: modifiers) { return event }

        if viewModel.isEditing {
            return handleEditingKey(event, modifiers: modifiers)
        }
        if viewModel.isPreviewing {
            return handlePreviewKey(event, modifiers: modifiers)
        }
        // 選択の移動は、横に並ぶ下端バーが ← →、縦に並ぶパレット（通常・コンパクト）が ↑ ↓。
        // 使わないほうの矢印は検索欄へ通し、カーソル移動に使えるようにする
        if let delta = PanelLayout.selectionDelta(forKeyCode: event.keyCode, style: activeStyle) {
            viewModel.moveSelection(delta)
            return nil
        }

        switch event.keyCode {
        case 53:  // esc
            if viewModel.markedIDs.isEmpty { hide() } else { viewModel.clearMarks() }
            return nil
        case 8 where modifiers == .command:  // ⌘C
            if ((panel.firstResponder as? NSTextView)?.selectedRange().length ?? 0) > 0 { return event }
            viewModel.copySelected(alternate: false)
            return nil
        case 48 where modifiers.subtracting([.control, .shift]).isEmpty:  // Tab / ⇧Tab（⌃ を足しても同じ）
            // キーボードナビゲーションがオンのときの ⌃ なしの Tab は、`isFocusingControl` が先に受ける
            viewModel.cycleKindFilter(reverse: modifiers.contains(.shift))
            return nil
        case 49 where modifiers.isEmpty:  // Space（検索欄が空のときだけプレビュー）
            guard PreviewRules.canOpenPreviewWithSpace(
                query: viewModel.query,
                hasItems: !viewModel.visible.isEmpty
            ) else { return event }
            viewModel.togglePreview()
            return nil
        case 16 where modifiers == .command:  // ⌘Y
            viewModel.togglePreview()
            return nil
        case 6 where modifiers == .command:  // ⌘Z
            return handleUndo(event)
        case 36, 76:  // return / keypad enter
            if modifiers == .option || modifiers == [.option, .shift] {
                viewModel.copySelected(alternate: modifiers.contains(.shift))
            } else if modifiers.isEmpty || modifiers == .shift {
                viewModel.activateSelected(alternate: modifiers.contains(.shift))
            }
            return nil
        case 2 where modifiers == .command:  // ⌘D
            viewModel.toggleMarkSelected()
            return nil
        // 修飾キーは `contains(.command)` ではなく完全一致で判定する。
        // `contains` は ⇧⌘ の組み合わせにも一致するため、⌘◯ と ⇧⌘◯ を
        // 別の動作に割り当てられなくなる
        case 51 where modifiers == .command:  // ⌘⌫
            viewModel.deleteSelected()
            return nil
        // ⇧⌘P は ⌘P より先に置く。switch は上から順にマッチするため、
        // 逆順だと ⇧⌘P が ⌘P の分岐に吸われて到達しない
        case 35 where modifiers == [.command, .shift]:  // ⇧⌘P
            viewModel.pinnedOnly.toggle()
            return nil
        case 35 where modifiers == .command:  // ⌘P
            viewModel.togglePinSelected()
            return nil
        case 14 where modifiers == .command:  // ⌘E
            viewModel.beginEditingSelected()
            return nil
        case 15 where modifiers == .command:  // ⌘R
            viewModel.recognizeSelected()
            return nil
        default:
            // ⌘1〜⌘9 は並びの n 番目を、選び直さずにそのまま貼る。
            // 修飾キー無しの数字は検索の文字として通したいので ⌘ を要る形にしてある。
            // ⇧ を足したときは ⇧↩ と同じ貼り方になる
            let isQuickPaste = modifiers == .command || modifiers == [.command, .shift]
            if isQuickPaste, let index = NumberKeyRules.index(forKeyCode: event.keyCode) {
                viewModel.activate(at: index, alternate: modifiers.contains(.shift))
                return nil
            }
            return event
        }
    }

    /// ⌘Z。削除したあとは項目を戻し、それ以外は検索欄の取り消しに任せる。
    /// 削除のあとに検索欄を打ち変えていたら、新しい操作である検索欄のほうを先に取り消す
    private func handleUndo(_ event: NSEvent) -> NSEvent? {
        guard viewModel.canUndoDelete else { return event }
        if viewModel.hasEditedQuerySinceDelete,
           (panel.firstResponder as? NSTextView)?.undoManager?.canUndo == true {
            return event
        }
        viewModel.undoDelete()
        return nil
    }

    /// ボタンなどへフォーカスを移すキーと、フォーカスしたボタンを押すキーか。
    ///
    /// Tab と ⇧Tab をフォーカスの移動に使うのは、システム設定の「キーボードナビゲーション」が
    /// オンのときと、編集中だけ。オフのときは Tab でボタンへ移れないので、種別の切り替えに使う。
    /// Space は、オンのときに Tab で文字の欄の外へ移ったあとだけボタンへ渡す
    /// （それ以外の Space は、これまでどおりプレビューの開閉に使う）
    private func isFocusingControl(_ event: NSEvent, modifiers: NSEvent.ModifierFlags) -> Bool {
        switch event.keyCode {
        case 48 where modifiers.isEmpty || modifiers == .shift:  // Tab / ⇧Tab
            guard KeyboardNavigation.isEnabled || viewModel.isEditing else { return false }
            hasMovedFocusByTab = true
            return true
        case 49 where modifiers.isEmpty:  // Space
            return hasMovedFocusByTab
                && KeyboardNavigation.isEnabled
                && panel.firstResponder !== panel
                && !(panel.firstResponder is NSTextView)
        default:
            return false
        }
    }

    /// 破棄の確認を出している間のキー操作。割り当ての無いキーは何もしない
    private func handleDiscardConfirmationKey(_ event: NSEvent, modifiers: NSEvent.ModifierFlags) {
        switch event.keyCode {
        case 53:  // esc
            viewModel.continueEditing()
        case 51 where modifiers == .command:  // ⌘⌫
            viewModel.cancelEditing()
        default:
            break
        }
    }

    /// クイックプレビュー中のキー操作。
    /// ⌘C や ⌘A はプレビュー内の文字選択コピーに活かすためメインメニューへ通し、
    /// 修飾キーのない文字入力は裏の検索欄へ漏れないようここで消費する
    private func handlePreviewKey(
        _ event: NSEvent,
        modifiers: NSEvent.ModifierFlags
    ) -> NSEvent? {
        // 前後の項目への切り替え。向きは一覧の並びと同じにする
        if let delta = PanelLayout.selectionDelta(forKeyCode: event.keyCode, style: activeStyle) {
            viewModel.moveSelection(delta)
            return nil
        }

        switch event.keyCode {
        case 53:  // esc
            viewModel.endPreview()
            return nil
        case 49 where modifiers.isEmpty:  // Space
            viewModel.endPreview()
            return nil
        case 16 where modifiers == .command:  // ⌘Y
            viewModel.endPreview()
            return nil
        case 36, 76:  // return / keypad enter
            if modifiers == .option || modifiers == [.option, .shift] {
                viewModel.copySelected(alternate: modifiers.contains(.shift))
            } else if modifiers.isEmpty || modifiers == .shift {
                viewModel.activateSelected(alternate: modifiers.contains(.shift))
            }
            return nil
        case 2 where modifiers == .command:  // ⌘D
            viewModel.toggleMarkSelected()
            return nil
        case 14 where modifiers == .command:  // ⌘E
            viewModel.beginEditingSelected()
            return nil
        case 15 where modifiers == .command:  // ⌘R
            viewModel.recognizeSelected()
            return nil
        case 35 where modifiers == .command:  // ⌘P
            viewModel.togglePinSelected()
            return nil
        case 51 where modifiers == .command:  // ⌘⌫
            viewModel.deleteSelected()
            return nil
        case 6 where modifiers == .command:  // ⌘Z
            return handleUndo(event)
        default:
            return modifiers.contains(.command) ? event : nil
        }
    }

    /// 画像編集中のキー操作の受け手
    private var imageEditingKeys: ImageEditingKeyHandler {
        ImageEditingKeyHandler(viewModel: viewModel) { [weak self] in self?.panel.firstResponder }
    }

    /// 編集中のキー操作。↩ は改行として編集欄へ渡すため、保存は ⌘↩ に割り当てる。
    /// ⌘A や ⌘C などの標準編集キーは `default` で通し、メインメニュー（`MainMenu`）へ任せる
    private func handleEditingKey(
        _ event: NSEvent,
        modifiers: NSEvent.ModifierFlags
    ) -> NSEvent? {
        if viewModel.isImageEditing {
            return imageEditingKeys.handle(event, modifiers: modifiers)
        }

        switch event.keyCode {
        case 53:  // esc
            viewModel.requestCancelEditing()
            return nil
        case 36, 76:  // return / keypad enter
            guard modifiers.contains(.command) else { return event }
            viewModel.commitEditing()
            return nil
        default:
            return event
        }
    }

    // MARK: - 内部処理

    /// 中身を窓の上端に張り付ける。窓の高さが collapsedHeight のときは中身のほぼ全体が
    /// 窓の下端からはみ出すが、窓の外は描画されないので画面には映らない。
    /// 画面が変わると窓の幅も変わるため、表示のたびに呼び直す
    private func pinContentToTop() {
        guard let container = panel.contentView else { return }
        hostingView.frame = NSRect(
            x: 0,
            y: container.bounds.height - contentHeight,
            width: container.bounds.width,
            height: contentHeight
        )
    }

    /// 高さモードに応じたパネルの高さ。画面をはみ出さない範囲で計算する
    private static func height(for mode: PanelHeightMode, inside visibleFrame: NSRect) -> CGFloat {
        switch mode {
        case .compact, .textEditing:
            // テキスト編集は従来どおり、通常の高さのまま重ねる
            return panelHeight
        case .preview:
            let preferred = max(visibleFrame.height * previewHeightRatio, minPreviewPanelHeight)
            return min(preferred, visibleFrame.height)
        case .imageEditing(let imageSize):
            // 340pt のままではキャンバスが小さすぎて塗る場所を狙えない。
            // 幅は画面いっぱいで変わらないので、画像に合わせるのは高さだけ
            return PanelLayout.imageEditingSize(
                forImageSize: imageSize,
                in: visibleFrame,
                margin: 0,
                scale: 1
            ).height
        }
    }

    /// プレビューや画像編集の間だけパネルを広げる。広げ方は表示スタイルで変わる
    private func setHeightMode(_ mode: PanelHeightMode) {
        guard isShown, !isAnimatingOut else { return }
        switch activeStyle {
        case .bottomBar:
            setBottomBarHeight(for: mode)
        case .commandPalette, .compactPalette:
            setPaletteSize(for: mode)
        }
    }

    /// 下端バーは高さだけを変える。
    ///
    /// 高さが変わる間は中身を窓へ張り付ける（`.height`）。上端固定（`.minYMargin`）の
    /// ままだと、伸びた分がそのまま中身の下の空白として残ってしまう
    private func setBottomBarHeight(for mode: PanelHeightMode) {
        guard let screen = panel.screen ?? screenWithMouse() else { return }

        let height = Self.height(for: mode, inside: screen.visibleFrame)
        guard height != contentHeight else { return }
        contentHeight = height

        hostingView.autoresizingMask = [.width, .height]
        if let container = panel.contentView {
            hostingView.frame = container.bounds
        }

        var frame = panel.frame
        frame.size.height = height
        animate(to: frame, duration: Self.resizeDuration) { [weak self] in
            guard let self else { return }
            self.hostingView.autoresizingMask = [.width, .minYMargin]
            self.pinContentToTop()
        }
    }

    /// コマンドパレットは画像編集の間だけ大きくし、終わったら開いたときの枠へ戻す。
    /// 道具 10 個とキャンバスは元の大きさに収まらないため。
    /// 拡大プレビュー（Space / ⌘Y）とテキスト編集は、通常のパレットでは元の大きさのまま
    /// ダイアログ全体に重ねる。コンパクトパレットは小さすぎて読めないため、その間だけ
    /// 通常のパレットの大きさへ広げる（上端はそろえてあるので、下と左右にだけ広がる）
    private func setPaletteSize(for mode: PanelHeightMode) {
        let target: NSRect
        switch mode {
        case .imageEditing(let imageSize):
            guard let screen = panel.screen ?? screenWithMouse() else { return }
            target = PanelLayout.paletteEditingFrame(
                forImageSize: imageSize,
                around: paletteBaseFrame,
                in: screen.visibleFrame,
                scale: viewModel.paletteScale
            )
        case .preview, .textEditing:
            target = activeStyle.expandsForOverlays ? paletteExpandedFrame : paletteBaseFrame
        case .compact:
            target = paletteBaseFrame
        }
        // いまの枠と比べると、広がり始める前に閉じたとき「もう元の枠にある」とみなして戻し損ねる
        guard target != paletteTargetFrame else { return }
        paletteTargetFrame = target

        // 中身は常に窓いっぱいに張ってあるので、枠を動かすだけで追従する
        animate(to: target, duration: Self.resizeDuration) { [weak self] in
            // 角丸の外形が変わるため、窓の影を描き直させる
            self?.panel.invalidateShadow()
        }
    }

    /// 中身を窓いっぱいに張る（コマンドパレット用）。下端バーの上端固定とは違い、
    /// 窓の大きさが変わっても中身がそのまま追従する
    private func fillContent() {
        guard let container = panel.contentView else { return }
        hostingView.autoresizingMask = [.width, .height]
        hostingView.frame = container.bounds
    }

    private func fade(to alpha: CGFloat, duration: TimeInterval, completion: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = alpha
        }, completionHandler: completion)
    }

    /// 「視差効果を減らす」がオンのときは、伸び縮みを見せずにその場で切り替える
    private func animate(to frame: NSRect, duration: TimeInterval, completion: (() -> Void)? = nil) {
        guard !DisplayAccessibility.reducesMotion else {
            panel.setFrame(frame, display: true)
            completion?()
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(frame, display: true)
        }, completionHandler: completion)
    }

    private func screenWithMouse() -> NSScreen? {
        Self.screen(containing: NSEvent.mouseLocation) ?? NSScreen.main
    }

    private static func screen(containing point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) }
    }
}
