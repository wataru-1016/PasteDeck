import AppKit
import Combine
import Foundation
import PasteCore
import SwiftUI

/// パネル UI の状態（検索・フィルター・選択）を管理する
final class PanelViewModel: ObservableObject {
    @Published private(set) var isHoldSelecting = false
    @Published private(set) var markedIDs: [UUID] = []
    @Published private(set) var actionFeedback: String?
    /// テキストと画像・ファイルが混ざった複数選択を ⌘C でまとめてコピーしようとしたときの案内
    static let mixedCopyFeedback = "テキストと画像・ファイルが混在しているためまとめてコピーできません（↩ で順番に貼り付けできます）"
    /// 同じ案内の短い文。コンパクトパレットの狭い帯でも、肝心の「↩ で順番に貼り付け」まで読めるようにする
    static let mixedCopyFeedbackShort = "混在のためまとめてコピー不可（↩ で順番に貼り付け）"
    /// 混ざった複数選択をドラッグしようとしたときの案内
    static let mixedDragFeedback = "テキストと画像・ファイルが混在しているためまとめてドラッグできません（↩ で順番に貼り付けできます）"
    static let mixedDragFeedbackShort = "混在のためまとめてドラッグ不可（↩ で順番に貼り付け）"
    @Published var query = "" {
        didSet {
            guard query != oldValue else { return }
            hasEditedQuerySinceDelete = true
            onHoldInteraction?()
        }
    }
    @Published var pinnedOnly = false
    @Published var selectedKind: ItemKind?
    @Published private(set) var visible: [ClipboardItem] = []
    @Published var selectedID: UUID? {
        didSet {
            // 前の項目についての案内を、別の項目を選んだあとまで残さない
            if selectedID != oldValue, actionFeedback != nil { actionFeedback = nil }
        }
    }
    /// クリップボードの監視を一時停止中か。帯で知らせる
    @Published private(set) var isMonitoringPaused = false
    /// シークレットモード中か
    @Published private(set) var isTemporaryMode = false
    /// クイックプレビュー表示中か
    @Published private(set) var isPreviewing = false
    /// インクリメントすると検索フィールドへフォーカスが移る
    @Published var focusToken = 0
    /// いま表示しているスタイル。開いている間に切り替わると配置と中身が食い違うため、
    /// `PanelController` が開く直前にだけ更新する
    @Published private(set) var panelStyle: PanelStyle = .bottomBar
    /// コマンドパレットとコンパクトパレットの文字と余白に掛ける倍率。下端バーでは使わない
    @Published private(set) var paletteScale: CGFloat = 1
    /// パネルを開くたびに増える。閉じている間もビューは残るため、同じ項目を選んだまま
    /// 開き直しても内容（ファイルが残っているかなど）を確かめ直すきっかけに使う
    @Published private(set) var showToken = 0

    /// ⌘E でテキストを編集中のアイテム。nil なら編集していない
    @Published private(set) var editingItem: ClipboardItem?
    @Published var editingText = ""
    /// 保存すると装飾が破棄されるか。編集画面での事前警告に使う
    @Published private(set) var editingDiscardsDecoration = false

    /// 変更を捨ててよいかを確かめているか。別ウィンドウのダイアログにすると、パネルが
    /// キーウィンドウでなくなって閉じるため、パネルの中に重ねて出す
    @Published private(set) var isConfirmingDiscard = false

    /// このパネルを開いてから消した項目。新しいものほど後ろ。
    /// 消した内容をいつまでも持たないよう、パネルを閉じたら捨てる
    @Published private var deletedItems: [DeletedItem] = []
    /// 最後に消したあとで検索欄を打ち変えたか。⌘Z を検索欄に渡すかの判定に使う
    private(set) var hasEditedQuerySinceDelete = false
    var canUndoDelete: Bool { !deletedItems.isEmpty }

    private var isQuickEditSession = false
    var onHoldInteraction: (() -> Void)?
    var onQuickEditSaved: ((ClipboardItem) -> Void)?
    var onQuickEditDismissed: (() -> Void)?
    private var editingOriginalText = ""

    /// ⌘E での画像編集の状態と操作
    let imageEditor: ImageEditorModel

    /// 何らかの編集画面を開いているか。パネルのキー操作の分岐に使う
    var isEditing: Bool { editingItem != nil || imageEditor.isEditing }
    var isImageEditing: Bool { imageEditor.isEditing }
    /// 編集画面か拡大プレビューを重ねているか。その間は、裏の一覧を操作と読み上げの対象から外す
    var isShowingOverlay: Bool { isEditing || isPreviewing }
    /// 閉じると失われる変更があるか
    var hasUnsavedChanges: Bool {
        if editingItem != nil { return editingText != editingOriginalText }
        return imageEditor.hasUnsavedChanges
    }
    /// 現在の状態に応じたパネルの高さモード
    var panelHeightMode: PanelHeightMode {
        if isImageEditing { return .imageEditing(imageSize: imageEditor.editingImage?.size) }
        if editingItem != nil { return .textEditing }
        if isPreviewing { return .preview }
        return .compact
    }

    private var lastNotifiedHeightMode: PanelHeightMode = .compact

    let store: HistoryStore
    /// アイテム決定時（Enter / ダブルクリック）の処理。PanelController が設定する
    var onActivate: ((ClipboardItem, _ alternate: Bool) -> Void)?
    var onCopy: ((ClipboardItem, Bool) -> Void)?
    var onActivateMultiple: (([ClipboardItem], Bool) -> Void)?
    var onCopyMultiple: (([ClipboardItem], Bool) -> Void)?
    /// パネルの高さモード変化（通常 / プレビュー / 画像編集）。PanelController が設定する
    var onPanelHeightModeChange: ((PanelHeightMode) -> Void)?
    /// カードのドラッグが終わったときの処理。引数はどこかに置かれたかどうか。
    /// PanelController が設定する
    var onDragEnded: ((_ didDrop: Bool) -> Void)?
    /// 画像カードの ⌘R。AppDelegate が OCRController へ繋ぐ
    var onRecognizeText: ((ClipboardItem) -> Void)?
    /// 一時停止の帯の「再開」。AppDelegate が監視へ繋ぐ
    var onResumeMonitoring: (() -> Void)?
    /// シークレットモードの切替。AppDelegate が監視同期やアイコン更新とまとめて処理する
    var onToggleTemporaryMode: (() -> Void)?
    /// シークレットモードを切り替えるキーの表記（`⌥⇧⌘P` など）。キーは設定で変えられるため、
    /// 表示のたびに AppDelegate へ尋ねる。登録できていないときは nil
    var secretModeShortcutLabel: (() -> String?)?

    /// 進行中のドラッグ。AppKit 側は始めたセッションを保持しないため、終わるまでここで持つ。
    /// 入っている間は次のドラッグを始めない
    private var dragSession: CardDragSession?

    /// カードを運んでいる最中か。運んでいる間にパネルを閉じないための判定に使う
    var isDraggingCard: Bool { dragSession != nil }

    private var cancellables = Set<AnyCancellable>()

    init(store: HistoryStore) {
        self.store = store
        self.imageEditor = ImageEditorModel(store: store)
        self.isTemporaryMode = store.isTemporaryMode

        // 画像編集の状態が変わったら、パネルの中身（編集画面を出すかどうかなど）も描き直す
        imageEditor.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        // 画像の大きさは読み込むまで分からない。分かった時点でパネルの大きさを合わせる
        imageEditor.onImageLoaded = { [weak self] in self?.notifyHeightModeIfNeeded() }

        store.$isTemporaryMode
            .dropFirst()
            .sink { [weak self] enabled in
                guard let self else { return }
                // モード切替時に編集画面やプレビューが開いたままだと、
                // 切替前の履歴内容が画面に残ってしまうため即座に閉じる
                if self.isEditing { self.endEditing() }
                if self.isPreviewing { self.endPreview() }
                self.clearMarks()
                self.deletedItems = []
                self.isTemporaryMode = enabled
            }
            .store(in: &cancellables)

        store.$items.sink { [weak self] items in
            guard let self else { return }
            self.markedIDs = MultiPasteRules.pruned(self.markedIDs, existingIDs: Set(items.map(\.id)))
        }.store(in: &cancellables)

        Publishers.CombineLatest4(store.$items, $query, $pinnedOnly, $selectedKind)
            .map { items, query, pinnedOnly, selectedKind in
                SearchFilter.apply(items, query: query, pinnedOnly: pinnedOnly, kind: selectedKind)
            }
            .sink { [weak self] filtered in
                self?.visible = filtered
                self?.ensureSelectionValid()
            }
            .store(in: &cancellables)
    }

    var selectedItem: ClipboardItem? {
        visible.first { $0.id == selectedID }
    }

    var selectedIndex: Int? {
        visible.firstIndex { $0.id == selectedID }
    }

    func setHoldSelecting(_ selecting: Bool) { isHoldSelecting = selecting }

    func setMonitoringPaused(_ paused: Bool) {
        guard isMonitoringPaused != paused else { return }
        isMonitoringPaused = paused
    }

    func resumeMonitoring() { onResumeMonitoring?() }

    /// 狭い帯に出す文。短い言い方が無い案内は、そのまま返す
    static func shortFeedback(for feedback: String) -> String {
        switch feedback {
        case mixedCopyFeedback: return mixedCopyFeedbackShort
        case mixedDragFeedback: return mixedDragFeedbackShort
        default: return feedback
        }
    }

    /// 操作できなかった理由などを、帯（拡大プレビュー中は下端）に短く出す
    func showNotice(_ message: String) {
        actionFeedback = message
        AccessibilityNotification.Announcement(message).post()
    }

    func setPanelStyle(_ style: PanelStyle) {
        guard panelStyle != style else { return }
        panelStyle = style
    }

    func setPaletteScale(_ scale: CGFloat) {
        guard paletteScale != scale else { return }
        paletteScale = scale
    }

    func panelWillShow() {
        isHoldSelecting = false
        clearMarks()
        // 編集中やプレビュー中にパネルが閉じた（他アプリをクリックした）場合、
        // 状態は破棄した扱いにする。残したままだと次に開いたときに前回の画面が載る。
        // ただし保存していない変更があれば、続きから編集できるように残す
        isConfirmingDiscard = false
        if isEditing, !hasUnsavedChanges { endEditing() }
        if isPreviewing { isPreviewing = false }
        lastNotifiedHeightMode = .compact
        query = ""
        pinnedOnly = false
        selectedKind = nil
        selectedID = visible.first?.id
        showToken += 1
        focusToken += 1
    }

    /// パネルを開き終えたときに呼ぶ。残しておいた編集があれば、窓をその大きさへ広げる
    func panelDidShow() {
        notifyHeightModeIfNeeded()
    }

    /// パネルを閉じるときに呼ぶ。消した内容の控えを捨てる
    func panelWillHide() {
        deletedItems = []
    }

    // MARK: - シークレットモード

    func toggleTemporaryMode() {
        onToggleTemporaryMode?()
    }

    // MARK: - 種別フィルター

    func cycleKindFilter(reverse: Bool = false) {
        selectKindFilter(SearchFilter.nextKind(after: selectedKind, reverse: reverse))
    }

    /// 種別を切り替えたら、選択を一覧の先頭へ戻す。前の種別で選んでいた項目が切り替え先にも
    /// 残っていると選択が途中の行に留まり、切り替えるたびに見る位置が変わってしまうため
    func selectKindFilter(_ kind: ItemKind?) {
        guard kind != selectedKind else { return }
        selectedKind = kind
        // `visible` は上の代入の中で（`$selectedKind` の購読が同期で）新しい種別のものに替わっている
        selectedID = visible.first?.id
    }

    // MARK: - クイックプレビュー

    func beginPreview(_ item: ClipboardItem) {
        guard !isEditing else { return }
        guard visible.contains(where: { $0.id == item.id }) else { return }
        selectedID = item.id
        isPreviewing = true
        notifyHeightModeIfNeeded()
    }

    func togglePreview() {
        onHoldInteraction?()
        guard !isEditing else { return }
        if isPreviewing {
            endPreview()
        } else if let item = selectedItem {
            beginPreview(item)
        }
    }

    func endPreview() {
        guard isPreviewing else { return }
        isPreviewing = false
        notifyHeightModeIfNeeded()
        focusToken += 1
    }

    func select(_ item: ClipboardItem) {
        // 削除ボタンとカードのタップが同時発火した場合に、
        // 削除済みアイテムが選択されるのを防ぐ
        guard visible.contains(where: { $0.id == item.id }) else { return }
        selectedID = item.id
    }

    func moveSelection(_ delta: Int) {
        guard !visible.isEmpty else { return }
        let current = visible.firstIndex { $0.id == selectedID } ?? 0
        let next = min(max(current + delta, 0), visible.count - 1)
        selectedID = visible[next].id
    }

    /// - Parameter alternate: ⇧ を押しながら決定したか（⇧↩ での貼り付け）
    func activate(_ item: ClipboardItem, alternate: Bool = false) {
        onActivate?(item, alternate)
    }

    var markedItems: [ClipboardItem] {
        markedIDs.compactMap { id in store.items.first { $0.id == id } }
    }

    var markedPlan: MultiPastePlan? { MultiPasteRules.plan(for: markedItems) }

    func markOrder(for id: UUID) -> Int? { MultiPasteRules.orderNumber(of: id, in: markedIDs) }

    func toggleMark(_ item: ClipboardItem) {
        markedIDs = MultiPasteRules.toggled(item.id, in: markedIDs)
        actionFeedback = nil
    }

    func toggleMarkSelected() {
        guard let item = selectedItem else { return }
        toggleMark(item)
    }

    func clearMarks() {
        markedIDs = []
        actionFeedback = nil
    }

    func copy(_ item: ClipboardItem) { onCopy?(item, false) }

    func copySelected(alternate: Bool) {
        if !markedItems.isEmpty {
            if case .sequential = markedPlan {
                showNotice(Self.mixedCopyFeedback)
                return
            }
            onCopyMultiple?(markedItems, alternate)
        } else if let item = selectedItem {
            onCopy?(item, alternate)
        }
    }

    func activateSelected(alternate: Bool) {
        if !markedItems.isEmpty {
            onActivateMultiple?(markedItems, alternate)
        } else if let item = selectedItem {
            activate(item, alternate: alternate)
        }
    }

    /// ⌘1〜⌘9。並びの n 番目（0 始まり）を選ばずにそのまま貼り付ける。
    ///
    /// 数えるのは表示中の並びで、検索で絞り込んだあとは絞り込んだ結果の先頭からになる。
    /// カードに出しているキー表記と同じ数え方でなければ、見えている番号と貼られるものがずれる
    func activate(at index: Int, alternate: Bool) {
        guard visible.indices.contains(index) else { return }
        activate(visible[index], alternate: alternate)
    }

    // MARK: - ドラッグして書き出す

    /// カードを Finder などへドラッグする。渡せるものが無ければ何も起きない。
    ///
    /// 貼り付けと違って前面アプリを選ばないため、パネルを開いたまま
    /// 目的の場所へ直接置ける（複数ファイルの履歴も一式のまま渡せる）。
    /// 複数選択した項目をつかんだときは、選んだ順にまとめて運ぶ
    func beginDrag(_ item: ClipboardItem) {
        guard dragSession == nil else { return }
        let items = draggedItems(grabbing: item)
        if case .sequential = MultiPasteRules.plan(for: items) {
            // 動かしている間は何度も呼ばれる。同じ案内を繰り返し読み上げない
            if actionFeedback != Self.mixedDragFeedback { showNotice(Self.mixedDragFeedback) }
            return
        }
        dragSession = CardDragSession.begin(items: items, store: store) { [weak self] didDrop in
            guard let self else { return }
            self.dragSession = nil
            // 置いたときだけ、貼り付けたときと同じ扱いにする。使ったものが先頭に
            // 来ないと、次に開いたときまた探し直すことになる。
            // どこにも置かずに放したときは履歴の並びを触らない
            if didDrop {
                for id in MultiPasteRules.moveToFrontOrder(for: items.map(\.id)) { self.store.moveToFront(id) }
            }
            self.onDragEnded?(didDrop)
        }
    }

    /// `item` をつかんだときに運ぶ項目。複数選択に入っていれば、選んだ順の全件
    func draggedItems(grabbing item: ClipboardItem) -> [ClipboardItem] {
        let ids = MultiPasteRules.draggedIDs(grabbing: item.id, in: markedIDs)
        return ids.count > 1 ? markedItems : [item]
    }

    /// ⇧↩ を押すと何が起きるか。選んでいるアイテムの種別で変わるためヒント表示に使う。
    /// 何も選んでいなければ、履歴の大半を占めるテキストの挙動を出しておく
    var alternatePaste: AlternatePaste {
        PasteRules.alternatePaste(for: selectedItem?.kind ?? .text)
    }

    func togglePin(_ item: ClipboardItem) {
        store.togglePin(item.id)
    }

    func delete(_ item: ClipboardItem) {
        let index = visible.firstIndex { $0.id == item.id }
        let neighborID: UUID? = index.flatMap { i in
            if i + 1 < visible.count { return visible[i + 1].id }
            if i > 0 { return visible[i - 1].id }
            return nil
        }
        let wasSelected = selectedID == item.id
        if let deleted = store.delete(item.id) {
            deletedItems.append(deleted)
            hasEditedQuerySinceDelete = false
        }
        if wasSelected {
            selectedID = neighborID ?? visible.first?.id
        }
    }

    func deleteSelected() {
        guard let item = selectedItem else { return }
        delete(item)
    }

    /// 最後に消した項目を元へ戻し、選んだ状態にする
    func undoDelete() {
        guard let deleted = deletedItems.last else { return }
        deletedItems.removeLast()
        guard let restoredID = store.restore(deleted) else {
            showNotice("削除した項目を元に戻せませんでした")
            return
        }
        if visible.contains(where: { $0.id == restoredID }) { selectedID = restoredID }
    }

    func togglePinSelected() {
        guard let item = selectedItem else { return }
        togglePin(item)
    }

    // MARK: - 編集（⌘E）

    /// 選択中が画像のときだけ読み取る。文字は既に読めているので対象外。
    /// 読み取り結果は新しいカードとして増えるため、パネルは閉じない
    func recognizeSelected() {
        guard let item = selectedItem else { return }
        recognize(item)
    }

    func recognize(_ item: ClipboardItem) {
        guard item.kind == .image else {
            showNotice("文字を読み取れるのは画像だけです")
            return
        }
        onRecognizeText?(item)
    }

    /// 選択中の項目で ⌘E・⌘R が使えるか。使えないキーは案内しない
    var canEditSelected: Bool { selectedItem.map(ItemPreviewMeta.canEdit) ?? false }
    var canRecognizeSelected: Bool { selectedItem?.kind == .image }

    /// 項目を選んでから編集画面を開く（右クリックのメニューと読み上げの操作）
    func edit(_ item: ClipboardItem) {
        select(item)
        beginEditingSelected()
    }

    func beginQuickEdit(itemID: UUID) {
        // 保存していない編集が残っていたら、それを優先する（上書きすると失われる）
        guard !isEditing else { return }
        guard visible.contains(where: { $0.id == itemID }) else { return }
        selectedID = itemID
        isQuickEditSession = true
        beginEditingSelected()
        if !isEditing { isQuickEditSession = false }
    }

    /// 選択中アイテムの編集を開始する。開く画面は種別で決まる
    func beginEditingSelected() {
        onHoldInteraction?()
        guard let item = selectedItem else { return }
        switch item.kind {
        case .text, .link:
            beginTextEditing(item)
        case .image:
            beginImageEditing(item)
        case .fileList:
            // ファイルは実体がディスク上にあり、履歴側で書き換えるものではない
            showNotice("ファイルは編集できません")
        }
    }

    // MARK: - テキスト編集

    /// 編集対象は `preview`（先頭 400 文字）ではなく flavor に入っている全文
    private func beginTextEditing(_ item: ClipboardItem) {
        guard TextEditRules.canEdit(kind: item.kind, byteSize: item.byteSize) else {
            showNotice("テキストが大きすぎるため編集できません")
            return
        }

        let flavors = store.flavors(for: item.id) ?? [:]
        guard let data = flavors[CaptureRules.plainTextType],
              let text = String(data: data, encoding: .utf8)
        else {
            showNotice("内容を読み込めないため編集できません")
            return
        }

        if isPreviewing { isPreviewing = false }
        editingOriginalText = text
        editingText = text
        editingDiscardsDecoration = TextEditRules.discardsDecoration(flavors)
        editingItem = item
        notifyHeightModeIfNeeded()
    }

    func commitEditing() {
        guard let item = editingItem else { return }
        let wasQuickEdit = isQuickEditSession
        let shouldSave = TextEditRules.shouldSave(editingText, original: editingOriginalText)
        // 編集している間に、保持期間切れなどで元の項目が消えていることがある。
        // そのときは新しい項目として残し、打った内容を失わないようにする
        let isOriginalGone = !store.items.contains { $0.id == item.id }
        if shouldSave, isOriginalGone {
            store.ingest(CapturedContent(
                flavors: TextEditRules.flavors(forEditedText: editingText),
                sourceAppName: item.sourceAppName,
                sourceAppBundleID: item.sourceAppBundleID
            ))
        } else if shouldSave {
            store.replaceText(editingText, for: item.id)
            RichTextProvider.shared.invalidate(id: item.id)
        }
        let expectedHash = CaptureRules.contentHash(
            flavors: TextEditRules.flavors(forEditedText: editingText), fileURLs: []
        )
        let updated = shouldSave ? store.items.first(where: {
            (isOriginalGone || $0.id == item.id) && $0.contentHash == expectedHash
        }) : nil
        if wasQuickEdit && shouldSave && updated == nil {
            Log.error("即編集のテキストを保存できませんでした")
            endEditing()
            onQuickEditDismissed?()
            return
        }
        endEditing()
        if wasQuickEdit {
            if let updated { onQuickEditSaved?(updated) }
            else { onQuickEditDismissed?() }
        }
    }

    /// 編集をやめる。保存していない変更があれば、先に捨ててよいかを確かめる
    func requestCancelEditing() {
        guard hasUnsavedChanges else {
            cancelEditing()
            return
        }
        isConfirmingDiscard = true
    }

    /// 破棄の確認をやめて、編集に戻る
    func continueEditing() {
        isConfirmingDiscard = false
    }

    /// 変更を捨てて編集を閉じる
    func cancelEditing() {
        let wasQuickEdit = isQuickEditSession
        endEditing()
        if wasQuickEdit { onQuickEditDismissed?() }
    }

    // MARK: - 画像編集

    private func beginImageEditing(_ item: ClipboardItem) {
        guard imageEditor.begin(item) else {
            showNotice("画像が大きすぎるため編集できません")
            return
        }
        if isPreviewing { isPreviewing = false }
        notifyHeightModeIfNeeded()
    }

    /// - Parameter mode: 上書き（元のアイテムを書き換える）か、新規（元を残して増やす）か
    func commitImageEditing(mode: ImageSaveMode = .overwrite) {
        let wasQuickEdit = isQuickEditSession
        // 即編集では、保存後のアイテムを呼び出し元へ返す。見つからなければ失敗として開いたままにする
        switch imageEditor.save(mode: mode, requiresUpdatedItem: wasQuickEdit) {
        case .kept:
            return
        case .unchanged:
            endEditing()
            if wasQuickEdit { onQuickEditDismissed?() }
        case .saved(let updated):
            endEditing()
            if wasQuickEdit, let updated { onQuickEditSaved?(updated) }
        }
    }

    // MARK: - 編集の終了

    private func endEditing() {
        isQuickEditSession = false
        isConfirmingDiscard = false
        editingItem = nil
        editingText = ""
        editingOriginalText = ""
        editingDiscardsDecoration = false

        imageEditor.reset()
        notifyHeightModeIfNeeded()

        // 編集欄を閉じたあとは検索欄へフォーカスを戻す
        focusToken += 1
    }

    private func notifyHeightModeIfNeeded() {
        let mode = panelHeightMode
        guard mode != lastNotifiedHeightMode else { return }
        lastNotifiedHeightMode = mode
        onPanelHeightModeChange?(mode)
    }

    private func ensureSelectionValid() {
        if visible.isEmpty {
            if isPreviewing { endPreview() }
            selectedID = nil
            return
        }
        if selectedID == nil || !visible.contains(where: { $0.id == selectedID }) {
            selectedID = visible.first?.id
        }
    }
}
