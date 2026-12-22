import AppKit
import Combine
import Foundation
import ImageIO
import PasteCore

/// パネル UI の状態（検索・フィルター・選択）を管理する
final class PanelViewModel: ObservableObject {
    @Published private(set) var isHoldSelecting = false
    @Published private(set) var markedIDs: [UUID] = []
    @Published private(set) var actionFeedback: String?
    /// テキストと画像・ファイルが混ざった複数選択を ⌘C でまとめてコピーしようとしたときの案内
    static let mixedCopyFeedback = "テキストと画像・ファイルが混在しているためまとめてコピーできません（↩ で順番に貼り付けできます）"
    /// 同じ案内の短い文。コンパクトパレットの狭い帯でも、肝心の「↩ で順番に貼り付け」まで読めるようにする
    static let mixedCopyFeedbackShort = "混在のためまとめてコピー不可（↩ で順番に貼り付け）"
    @Published var query = "" { didSet { if query != oldValue { onHoldInteraction?() } } }
    @Published var pinnedOnly = false
    @Published var selectedKind: ItemKind?
    @Published private(set) var visible: [ClipboardItem] = []
    @Published var selectedID: UUID?
    /// シークレットモード中か
    @Published private(set) var isTemporaryMode = false
    /// クイックプレビュー表示中か
    @Published private(set) var isPreviewing = false
    /// インクリメントすると検索フィールドへフォーカスが移る
    @Published var focusToken = 0
    /// いま表示しているスタイル。開いている間に切り替わると配置と中身が食い違うため、
    /// `PanelController` が開く直前にだけ更新する
    @Published private(set) var panelStyle: PanelStyle = .bottomBar
    /// パネルを開くたびに増える。閉じている間もビューは残るため、同じ項目を選んだまま
    /// 開き直しても内容（ファイルが残っているかなど）を確かめ直すきっかけに使う
    @Published private(set) var showToken = 0

    /// ⌘E でテキストを編集中のアイテム。nil なら編集していない
    @Published private(set) var editingItem: ClipboardItem?
    @Published var editingText = ""
    /// 保存すると装飾が破棄されるか。編集画面での事前警告に使う
    @Published private(set) var editingDiscardsDecoration = false

    /// ⌘E で画像を編集中のアイテム。読み込みが終わるまで `editingImage` は nil のまま
    @Published private(set) var editingImageItem: ClipboardItem?
    @Published private(set) var editingImage: ImageEditSource?
    @Published var imageTool: ImageTool = .redaction {
        didSet {
            guard oldValue != imageTool else { return }
            // 入力途中の文字は道具を変えた時点で書き込む。捨てると打ち直しになる
            commitImageText()
            // 文字サイズの欄はテキストの道具でしか出ない。打っている途中でボタンから道具を
            // 替えると欄だけが消え、入力中の扱いが残って数字キーが道具の切り替えに効かなくなる
            isEditingImageTextSize = false
            if imageTool == .highlighter && StrokeColor.choices.suffix(2).contains(where: { $0.color == imageColor }) {
                imageColor = StrokeColor.choices[1].color
            }
        }
    }
    /// 選んでいる色と太さ。編集画面を閉じても持ち越す（毎回選び直すのは煩わしい）
    @Published var imageColor: StrokeColor = .marker
    @Published var imageWeight: StrokeWeight = .regular
    /// 書き込む文字の大きさ（画像ピクセル）。色や太さと違い、画像を開くたびに
    /// その画像に合った既定値へ戻す。同じ 24px でも 4K のスクリーンショットでは
    /// 小さすぎ、小さな画像でははみ出すため、持ち越すと毎回直す羽目になる
    @Published private(set) var imageTextSize = ImageEditRules.minFontSize
    /// 大きさの数値欄に入力しているか。打った数字が道具の切り替えに吸われないようにする
    @Published var isEditingImageTextSize = false
    @Published var isEditingImageWidth = false
    @Published var imageResizeTarget: ImageResizeTarget = .original {
        // 大きさを変えたら、直前の保存やコピーの失敗の知らせは古くなる（「大きすぎる」なら縮めれば済む）
        didSet { imageEditError = nil }
    }
    /// 寸法のボタンから開くリサイズ欄を出しているか。
    /// 開いている間は esc とキャンバスへのクリックが「欄を閉じる」に変わる
    @Published private(set) var isResizePanelOpen = false
    @Published var imageExportFeedback: String?
    var onCopyExportedImage: ((URL) -> Bool)?
    var imageExportFormats: [ImageExportFormat] {
        let types = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        return ImageExportFormat.allCases.filter { $0 != .avif || types.contains($0.typeIdentifier) }
    }
    var imageCropSize: CGSize {
        guard let source = editingImage else { return .zero }
        return ImageEditRules.cropRect(in: imageEdits, imageSize: source.size).integral.size
    }
    var imageOutputSize: CGSize {
        ImageEditRules.resizedSize(imageCropSize, target: imageResizeTarget)
    }
    func setResizePercent(_ percent: Int) {
        imageResizeTarget = percent == 100 ? .original : .percent(percent)
    }
    /// 書き出す幅をピクセルで指定する。幅の欄は画面から外れるときにも打った値を確定するため、
    /// 編集を閉じたあとに届くことがある。閉じたあとは次の画像へ持ち越さないよう受け付けない
    func setResizeWidth(_ width: Int) {
        guard editingImage != nil else { return }
        imageResizeTarget = .width(width)
    }
    /// 書き出す幅の、切り抜き後の幅に対する割合（%）。幅をピクセルで指定したときも
    /// スライダーと割合のボタンが追従するよう、指定のしかたに依らず実寸から求める
    var imageResizePercent: Int {
        guard imageCropSize.width > 0 else { return 100 }
        return Int((imageOutputSize.width / imageCropSize.width * 100).rounded())
    }

    func toggleResizePanel() {
        guard !isResizePanelOpen else {
            closeResizePanel()
            return
        }
        guard editingImage != nil else { return }
        // 入力途中の文字は先に書き込む。欄を開いたまま打つと、どちらへ届くかが分からない
        commitImageText()
        isEditingImageTextSize = false
        isResizePanelOpen = true
    }

    func closeResizePanel() {
        isEditingImageWidth = false
        isResizePanelOpen = false
    }

    /// 編集後の画像を、選んだ形式の一時ファイルにしてクリップボードへ入れる。
    /// 履歴への保存（常に PNG）とは別の経路で、履歴には何も足さない
    func copyExportedImage(as format: ImageExportFormat) {
        guard let source = editingImage, let item = editingImageItem else { return }
        commitImageText()
        guard let output = ImageAnnotationRenderer.render(source: source, edits: imageEdits, width: Int(imageOutputSize.width)),
              let imageSource = CGImageSourceCreateWithData(output.png as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(imageSource, 0, nil),
              let data = ImageAnnotationRenderer.encode(image, format: format, logicalScale: source.logicalScale),
              let url = ImageFileExporter.write(data: data, item: item, fileExtension: format.fileExtension),
              onCopyExportedImage?(url) == true else {
            imageEditError = "形式変換コピーに失敗しました"
            return
        }
        imageEditError = nil
        let feedback = "\(format.label)・\(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)) をコピーしました"
        imageExportFeedback = feedback
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            if self?.imageExportFeedback == feedback { self?.imageExportFeedback = nil }
        }
    }
    /// 確定済みの操作。末尾から取り消す（⌘Z）
    @Published private(set) var imageEdits: [ImageEdit] = [] {
        // 描き込みや取り消しをしたら、直前の保存やコピーの失敗の知らせは古くなる。
        // 知らせは画像の上に重ねて出すため、残すと画像の上端を隠し続ける
        didSet { imageEditError = nil }
    }
    /// ドラッグ中の操作。離すまで `imageEdits` には入れない
    @Published private(set) var imageDraft: ImageEdit?
    /// 文字を書き込む位置（画像座標）。nil なら入力していない
    @Published private(set) var imageTextAnchor: CGPoint?
    @Published var imageText = ""
    @Published private(set) var imageEditError: String?

    private var isQuickEditSession = false
    var onHoldInteraction: (() -> Void)?
    var onQuickEditSaved: ((ClipboardItem) -> Void)?
    var onQuickEditDismissed: (() -> Void)?
    private var editingOriginalText = ""
    private var imageDraftPoints: [CGPoint] = []
    /// 読み込み中に取り消されたかどうかの判定に使う
    private var imageLoadToken = UUID()

    /// 何らかの編集画面を開いているか。パネルのキー操作の分岐に使う
    var isEditing: Bool { editingItem != nil || editingImageItem != nil }
    var isImageEditing: Bool { editingImageItem != nil }
    /// 文字の入力欄を出しているか。キー入力を入力欄へ通すかの判定に使う
    var isTypingImageText: Bool { imageTextAnchor != nil }
    /// 現在の状態に応じたパネルの高さモード
    var panelHeightMode: PanelHeightMode {
        if isImageEditing { return .imageEditing }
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
        self.isTemporaryMode = store.isTemporaryMode

        store.$isTemporaryMode
            .dropFirst()
            .sink { [weak self] enabled in
                guard let self else { return }
                // モード切替時に編集画面やプレビューが開いたままだと、
                // 切替前の履歴内容が画面に残ってしまうため即座に閉じる
                if self.isEditing { self.endEditing() }
                if self.isPreviewing { self.endPreview() }
                self.clearMarks()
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

    func setPanelStyle(_ style: PanelStyle) {
        guard panelStyle != style else { return }
        panelStyle = style
    }

    func panelWillShow() {
        isHoldSelecting = false
        clearMarks()
        // 編集中やプレビュー中にパネルが閉じた（他アプリをクリックした）場合、
        // 状態は破棄した扱いにする。残したままだと次に開いたときに前回の画面が載る
        if isEditing { endEditing() }
        if isPreviewing { isPreviewing = false }
        lastNotifiedHeightMode = .compact
        query = ""
        pinnedOnly = false
        selectedKind = nil
        selectedID = visible.first?.id
        showToken += 1
        focusToken += 1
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
                actionFeedback = Self.mixedCopyFeedback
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
    /// 目的の場所へ直接置ける（複数ファイルの履歴も一式のまま渡せる）
    func beginDrag(_ item: ClipboardItem) {
        guard dragSession == nil else { return }
        dragSession = CardDragSession.begin(item: item, store: store) { [weak self] didDrop in
            guard let self else { return }
            self.dragSession = nil
            // 置いたときだけ、貼り付けたときと同じ扱いにする。使ったものが先頭に
            // 来ないと、次に開いたときまた探し直すことになる。
            // どこにも置かずに放したときは履歴の並びを触らない
            if didDrop { self.store.moveToFront(item.id) }
            self.onDragEnded?(didDrop)
        }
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
        store.delete(item.id)
        if wasSelected {
            selectedID = neighborID ?? visible.first?.id
        }
    }

    func deleteSelected() {
        guard let item = selectedItem else { return }
        delete(item)
    }

    func togglePinSelected() {
        guard let item = selectedItem else { return }
        togglePin(item)
    }

    // MARK: - 編集（⌘E）

    /// 選択中アイテムの編集を開始する。開く画面は種別で決まる
    /// 選択中が画像のときだけ読み取る。文字は既に読めているので対象外。
    /// 読み取り結果は新しいカードとして増えるため、パネルは閉じない
    func recognizeSelected() {
        guard let item = selectedItem, item.kind == .image else { return }
        onRecognizeText?(item)
    }

    func beginQuickEdit(itemID: UUID) {
        guard visible.contains(where: { $0.id == itemID }) else { return }
        selectedID = itemID
        isQuickEditSession = true
        beginEditingSelected()
        if !isEditing { isQuickEditSession = false }
    }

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
            break
        }
    }

    // MARK: - テキスト編集

    /// 編集対象は `preview`（先頭 400 文字）ではなく flavor に入っている全文
    private func beginTextEditing(_ item: ClipboardItem) {
        guard TextEditRules.canEdit(kind: item.kind, byteSize: item.byteSize) else { return }

        let flavors = store.flavors(for: item.id) ?? [:]
        guard let data = flavors[CaptureRules.plainTextType],
              let text = String(data: data, encoding: .utf8)
        else { return }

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
        if shouldSave {
            store.replaceText(editingText, for: item.id)
            RichTextProvider.shared.invalidate(id: item.id)
        }
        let expectedHash = CaptureRules.contentHash(
            flavors: TextEditRules.flavors(forEditedText: editingText), fileURLs: []
        )
        let updated = shouldSave ? store.items.first(where: { $0.id == item.id && $0.contentHash == expectedHash }) : nil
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

    func cancelEditing() {
        let wasQuickEdit = isQuickEditSession
        endEditing()
        if wasQuickEdit { onQuickEditDismissed?() }
    }

    // MARK: - 画像編集

    private func beginImageEditing(_ item: ClipboardItem) {
        guard ImageEditRules.canEdit(kind: item.kind, byteSize: item.byteSize) else { return }

        if isPreviewing { isPreviewing = false }
        let token = UUID()
        imageLoadToken = token
        editingImageItem = item
        notifyHeightModeIfNeeded()

        // 数 MB の PNG を展開する間パネルが固まらないよう、読み込みだけ別スレッドで行う
        let flavorReader = store.flavorReader
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let source = flavorReader.loadFlavors(id: item.id)
                .flatMap { ImageEditLoader.load(flavors: $0) }
            DispatchQueue.main.async {
                // 読み込んでいる間に esc で閉じられていたら結果を捨てる
                guard let self, self.imageLoadToken == token else { return }
                guard let source else {
                    self.imageEditError = "この画像は編集できません"
                    return
                }
                self.editingImage = source
                self.imageTextSize = ImageEditRules.defaultFontSize(forImageSize: source.size)
            }
        }
    }

    /// ドラッグ中の操作を更新する。`point` は画像のピクセル座標
    func updateImageDraft(at point: CGPoint) {
        guard let source = editingImage else { return }

        // 文字は押した位置に入力欄を出すだけで、ドラッグでは形を作らない
        guard imageTool != .text else {
            imageDraftPoints = [point]
            return
        }

        if imageDraftPoints.isEmpty {
            imageDraftPoints = [point]
        } else if imageTool == .stamp {
            return
        } else if imageTool.usesAllPoints {
            imageDraftPoints.append(point)
        } else {
            // 形が始点と終点で決まる道具は、途中の点を捨てて 2 点だけ保つ
            imageDraftPoints = [imageDraftPoints[0], point]
        }
        imageDraft = makeImageDraft(lineWidth: lineWidth(for: imageTool, imageSize: source.size))
    }

    /// ドラッグを離したときに呼ぶ。誤クリック相当の操作はここで捨てる
    func commitImageDraft() {
        defer {
            imageDraftPoints = []
            imageDraft = nil
        }
        guard let source = editingImage else { return }

        // 文字だけは離した時点では確定しない。押した位置に入力欄を出し、
        // 打ち終わってから（↩）書き込みになる
        if imageTool == .text {
            guard let point = imageDraftPoints.last else { return }
            // 入力欄を出したまま別の場所を押したときは、前の入力を先に書き込む
            commitImageText()
            imageTextAnchor = point
            return
        }

        guard let draft = imageDraft else { return }
        switch draft {
        case .crop(let rect):
            let current = ImageEditRules.cropRect(in: imageEdits, imageSize: source.size)
            guard ImageEditRules.isValidCrop(rect, in: current) else { return }
            imageEdits.append(.crop(rect.intersection(current)))
        case .stroke(let stroke):
            guard ImageEditRules.isDrawable(stroke) else { return }
            imageEdits.append(.stroke(stroke))
        }
    }

    /// 入力中の文字を書き込みとして確定する。空なら何も残さない。
    /// どの経路を通っても、呼んだあとは入力欄が閉じて空になる
    func commitImageText() {
        guard let anchor = imageTextAnchor, let source = editingImage else {
            cancelImageText()
            return
        }
        let stroke = ImageStroke(
            tool: .text,
            points: [anchor],
            lineWidth: lineWidth(for: .text, imageSize: source.size),
            color: imageColor,
            text: ImageEditRules.sanitizedText(imageText),
            // 打ち終わった時点の大きさで書き込む。入力中に大きさを変えられるようにするため、
            // 入力欄を出した時点の値は覚えない
            fontSize: imageTextSize
        )
        cancelImageText()
        guard ImageEditRules.isDrawable(stroke) else { return }
        imageEdits.append(.stroke(stroke))
    }

    func cancelImageText() {
        imageTextAnchor = nil
        imageText = ""
    }

    /// 文字の大きさを画像ピクセルで指定する。
    /// 範囲外の値は入力欄から届きうるため、受け取る側で必ず丸める
    func setImageTextSize(_ size: CGFloat) {
        // 読み込みが終わるまでは上限が決まらない。既定値のまま触らせない
        guard let source = editingImage else { return }
        imageTextSize = ImageEditRules.clampedFontSize(size, forImageSize: source.size)
    }

    func undoImageEdit() {
        guard !imageEdits.isEmpty else { return }
        imageEdits.removeLast()
    }

    /// - Parameter mode: 上書き（元のアイテムを書き換える）か、新規（元を残して増やす）か
    func commitImageEditing(mode: ImageSaveMode = .overwrite) {
        guard let item = editingImageItem else { return }
        // 読み込み中と読み込みに失敗したときは、保存ボタンと同じく何もしない。
        // 閉じてしまうと、保存したつもりで何も残っていないことに気づけない
        guard editingImage != nil else { return }
        let wasQuickEdit = isQuickEditSession
        // 入力欄に残ったままの文字も書き込んでから保存する
        commitImageText()
        // 何も描いていなければ、どちらの保存でも履歴に触れずに閉じる。
        // 新規で増やしても元と同じ画像が並ぶだけで、探すときの邪魔にしかならない
        guard let source = editingImage, (ImageEditRules.shouldSave(imageEdits) || (imageOutputSize != imageCropSize)) else {
            endEditing()
            if wasQuickEdit { onQuickEditDismissed?() }
            return
        }

        // フル解像度への描き込みはここで一度だけ行う。保存を押した直後の一瞬なので同期で処理する
        guard let output = ImageAnnotationRenderer.render(source: source, edits: imageEdits, width: Int(imageOutputSize.width)) else {
            imageEditError = "画像を書き出せませんでした"
            return
        }
        guard ImageEditRules.canStore(byteCount: output.png.count) else {
            imageEditError = "編集後の画像が大きすぎるため保存できません"
            return
        }

        switch mode {
        case .overwrite:
            store.replaceImage(
                output.png,
                pixelWidth: output.pixelWidth,
                pixelHeight: output.pixelHeight,
                for: item.id
            )
            // 同じ ID のまま中身が変わるため、カードのサムネイルを読み直させる
            ThumbnailProvider.shared.invalidate(id: item.id)
        case .addNew:
            // 取り込みと同じ経路に乗せる。重複排除・保持ポリシー・永続化を
            // 二重に書かずに済み、コピーで増えたアイテムと同じ扱いになる
            store.ingest(CapturedContent(
                flavors: ImageEditRules.flavors(forEditedPNG: output.png),
                sourceAppName: item.sourceAppName,
                sourceAppBundleID: item.sourceAppBundleID,
                imageSizeLabel: ImageEditRules.sizeLabel(
                    pixelWidth: output.pixelWidth,
                    pixelHeight: output.pixelHeight
                )
            ))
            // 元のカードは変わらないので、サムネイルの作り直しは要らない
        }
        let expectedHash = CaptureRules.contentHash(
            flavors: ImageEditRules.flavors(forEditedPNG: output.png), fileURLs: []
        )
        let updated: ClipboardItem?
        switch mode {
        case .overwrite: updated = store.items.first { $0.id == item.id && $0.contentHash == expectedHash }
        case .addNew: updated = store.items.first.flatMap { $0.contentHash == expectedHash ? $0 : nil }
        }
        if wasQuickEdit, updated == nil {
            imageEditError = "編集内容を保存できませんでした"
            return
        }
        endEditing()
        if wasQuickEdit, let updated { onQuickEditSaved?(updated) }
    }

    private func makeImageDraft(lineWidth: CGFloat) -> ImageEdit? {
        guard let first = imageDraftPoints.first, let last = imageDraftPoints.last else { return nil }
        guard imageTool != .crop else {
            guard imageDraftPoints.count >= 2 else { return nil }
            return .crop(ImageEditRules.rect(from: first, to: last))
        }
        let points: [CGPoint]
        var stampDiameter: CGFloat?
        if imageTool == .stamp, let source = editingImage {
            let bounds = ImageEditRules.cropRect(in: imageEdits, imageSize: source.size)
            let diameter = ImageEditRules.stampDiameter(lineWidth: lineWidth, in: bounds)
            stampDiameter = diameter
            points = [ImageEditRules.stampCenter(first, diameter: diameter, in: bounds)]
        } else { points = imageDraftPoints }
        return .stroke(ImageStroke(
            tool: imageTool,
            points: points,
            lineWidth: lineWidth,
            color: imageColor,
            stampNumber: imageTool == .stamp ? ImageEditRules.nextStampNumber(in: imageEdits) : nil,
            stampDiameter: stampDiameter
        ))
    }

    /// 描き込みの寸法。太さを選べない道具は、選択に関わらず標準の太さで描く
    private func lineWidth(for tool: ImageTool, imageSize: CGSize) -> CGFloat {
        ImageEditRules.lineWidth(
            forImageSize: imageSize,
            weight: tool.usesStyle ? imageWeight : .regular
        )
    }

    // MARK: - 編集の終了

    private func endEditing() {
        isQuickEditSession = false
        editingItem = nil
        editingText = ""
        editingOriginalText = ""
        editingDiscardsDecoration = false

        editingImageItem = nil
        editingImage = nil
        imageEdits = []
        imageDraft = nil
        imageDraftPoints = []
        imageTextAnchor = nil
        imageText = ""
        isEditingImageTextSize = false
        isEditingImageWidth = false
        isResizePanelOpen = false
        imageResizeTarget = .original
        imageExportFeedback = nil
        imageEditError = nil
        // 読み込み中だった場合、あとから届く結果を捨てさせる
        imageLoadToken = UUID()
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
