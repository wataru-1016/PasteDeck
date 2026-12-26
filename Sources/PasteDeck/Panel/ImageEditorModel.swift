import AppKit
import Combine
import Foundation
import ImageIO
import PasteCore

/// 画像編集（⌘E）の状態と操作。
///
/// パネルの ViewModel（`PanelViewModel`）から切り出したもの。編集の開始・保存・中止に伴う
/// パネル側の後始末（パネルの高さ、即編集の結果の受け渡し、検索欄へのフォーカス）は
/// ViewModel が受け持ち、ここは画像と描き込みだけを扱う
final class ImageEditorModel: ObservableObject {
    /// ⌘E で画像を編集中のアイテム。読み込みが終わるまで `editingImage` は nil のまま
    @Published private(set) var editingImageItem: ClipboardItem?
    @Published private(set) var editingImage: ImageEditSource?
    @Published private(set) var imageTool: ImageTool = .redaction
    /// 選択モードか。置いた注釈を選んで直す間だけ true にし、道具を選ぶと描くモードへ戻る。
    /// 道具の並びと数字キーを変えないよう、`ImageTool` には足さず別の状態として持つ
    @Published private(set) var isSelectMode = false
    /// 選んでいる注釈。中身は持たず、読むたびにいまの内容から引く（`selectedAnnotation`）
    @Published private var selectedID: UUID? {
        didSet { nudgeBase = nil }
    }
    /// 次に描く注釈の色と太さ。編集画面を閉じても持ち越す（毎回選び直すのは煩わしい）
    @Published private(set) var imageColor: StrokeColor = .marker
    @Published private(set) var imageWeight: StrokeWeight = .regular
    /// 書き込む文字の大きさ（画像ピクセル）。色や太さと違い、画像を開くたびに
    /// その画像に合った既定値へ戻す。同じ 24px でも 4K のスクリーンショットでは
    /// 小さすぎ、小さな画像でははみ出すため、持ち越すと毎回直す羽目になる
    @Published private(set) var imageTextSize = ImageEditRules.minFontSize
    /// 大きさの数値欄に入力しているか。打った数字が道具の切り替えに吸われないようにする
    @Published var isEditingImageTextSize = false
    @Published var isEditingImageWidth = false
    @Published var isEditingStampStart = false
    /// 数値の欄のどれかに打っているか
    var isEditingNumber: Bool { isEditingImageTextSize || isEditingImageWidth || isEditingStampStart }
    /// 数値の欄に打っている途中の値を確定する処理。打っていなければ nil。画面には出さない
    var pendingNumberCommit: (() -> Void)?
    @Published var imageResizeTarget: ImageResizeTarget = .original {
        // 大きさを変えたら、直前の保存やコピーの失敗の知らせは古くなる（「大きすぎる」なら縮めれば済む）
        didSet { imageEditError = nil }
    }
    /// 寸法のボタンから開くリサイズ欄を出しているか。
    /// 開いている間は esc とキャンバスへのクリックが「欄を閉じる」に変わる
    @Published private(set) var isResizePanelOpen = false
    @Published var imageExportFeedback: String?
    var onCopyExportedImage: ((URL) -> Bool)?
    /// 画像の読み込みが終わったときの処理。PanelViewModel が設定する
    var onImageLoaded: (() -> Void)?
    var imageExportFormats: [ImageExportFormat] {
        let types = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        return ImageExportFormat.allCases.filter { $0 != .avif || types.contains($0.typeIdentifier) }
    }
    var imageCropSize: CGSize {
        guard let source = editingImage else { return .zero }
        return ImageEditRules.cropRect(in: imageContent, imageSize: source.size).integral.size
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
        commitPendingInput()
        endNumberEditing()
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
        commitPendingInput()
        guard let output = ImageAnnotationRenderer.render(source: source, content: imageContent, width: Int(imageOutputSize.width)),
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
    /// 取り消し（⌘Z）とやり直し（⇧⌘Z）の履歴。いまの編集内容は `imageContent`
    @Published private(set) var imageHistory = ImageEditHistory() {
        // 描き込みや取り消しをしたら、直前の保存やコピーの失敗の知らせは古くなる。
        // 知らせは画像の上に重ねて出すため、残すと画像の上端を隠し続ける
        didSet {
            imageEditError = nil
            nudgeBase = nil
        }
    }
    /// いまの編集内容（置いた注釈と切り抜き）。保存はこれを見る
    var imageContent: ImageEditContent { imageHistory.current }
    /// ドラッグ中の操作。離すまで編集内容には入れない
    @Published private(set) var imageDraft: ImageEdit?
    /// 入力中の文字。nil なら入力していない
    @Published private(set) var imageTextEntry: ImageTextEntry?
    @Published var imageText = ""
    @Published private(set) var imageEditError: String?

    private var imageDraftPoints: [CGPoint] = []
    /// 選択モードでのドラッグ。離すまで編集内容には入れない
    @Published private var selectionDrag: ImageSelectionDrag?
    /// 入力欄の枠かつまみのドラッグ。欄が途中で閉じても、離すまで残して続きの動きを捨てる
    private var textEntryDrag: ImageTextEntryDrag?
    /// いまのドラッグの押した点（キャンバス座標）。離すと nil に戻る
    private var dragStart: CGPoint?
    /// いまのドラッグを、離すまで無視するか。途中でモードが変わったときに、
    /// 描いていたつもりのドラッグで注釈が動くのを防ぐ
    private var ignoresDrag = false
    /// 選択モードで最後に押した注釈と時刻。ダブルクリックの判定に使う
    private var lastPress: ImageAnnotationPress?
    /// 矢印キーを押し続けている間の、動かし始める前の履歴。押し続けた分を 1 手にまとめるのに使う
    private var nudgeBase: ImageEditHistory?
    /// 読み込み中に取り消されたかどうかの判定に使う
    private var imageLoadToken = UUID()
    private let store: HistoryStore

    init(store: HistoryStore) {
        self.store = store
    }

    /// 画像を編集中か（読み込み中を含む）
    var isEditing: Bool { editingImageItem != nil }
    /// 文字の入力欄を出しているか。キー入力を入力欄へ通すかの判定に使う
    var isTypingImageText: Bool { imageTextEntry != nil }

    /// 画像の編集を始める。編集できない画像なら何もせず false を返す
    func begin(_ item: ClipboardItem) -> Bool {
        guard ImageEditRules.canEdit(kind: item.kind, byteSize: item.byteSize) else { return false }

        let token = UUID()
        imageLoadToken = token
        editingImageItem = item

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
                self.onImageLoaded?()
            }
        }
        return true
    }

    // MARK: - モードと道具

    /// 描く道具を選ぶ。選択モードなら、選択を外して描くモードへ戻る
    func chooseTool(_ tool: ImageTool) {
        guard isSelectMode || tool != imageTool else { return }
        // 入力途中の文字は道具を変えた時点で書き込む。捨てると打ち直しになる
        commitPendingInput()
        if isSelectMode {
            discardDrag()
            deselect()
            isSelectMode = false
        }
        endNumberEditing()
        imageTool = tool
        if tool == .highlighter && StrokeColor.choices.suffix(2).contains(where: { $0.color == imageColor }) {
            imageColor = StrokeColor.choices[1].color
        }
    }

    /// 置いた注釈を選んで直すモードに入る
    func enterSelectMode() {
        guard !isSelectMode else { return }
        commitPendingInput()
        discardDrag()
        endNumberEditing()
        isSelectMode = true
    }

    /// 数値の欄から抜ける。打った値は欄の側で確定する。
    /// 欄が画面から消えるのに入力中の扱いだけが残ると、数字キーが道具の切り替えに効かなくなる
    func endNumberEditing() {
        isEditingImageTextSize = false
        isEditingStampStart = false
    }

    /// 数値の欄に打っている途中の値を、すぐに確定する。欄に任せると、
    /// 確定が次の画面の更新まで遅れ、直後の保存や描き込みに間に合わない
    private func commitPendingNumber() {
        pendingNumberCommit?()
        pendingNumberCommit = nil
    }

    /// 打っている途中の数値と文字を、どちらも確定する。
    /// 大きさを打ちながら書いている文字があるので、数値が先
    private func commitPendingInput() {
        commitPendingNumber()
        commitImageText()
    }

    // MARK: - ドラッグ

    func canvasDragChanged(_ drag: ImageCanvasDrag) {
        guard let source = editingImage else { return }
        if dragStart != drag.canvasStart { beginDrag(drag, source: source) }
        guard !ignoresDrag else { return }
        if textEntryDrag != nil {
            updateTextEntryDrag(to: drag.location, source: source)
        } else if isSelectMode {
            selectionDrag = selectionDrag?.moved(to: drag.location)
        } else {
            // 画像の外へドラッグしても、描き込みは見えている範囲に留める
            let bounds = ImageEditRules.cropRect(in: imageContent, imageSize: source.size)
            updateImageDraft(at: ImageEditRules.clamp(drag.location, to: bounds), source: source)
        }
    }

    func canvasDragEnded() {
        // 入力欄の移動と大きさは、動かしている間に反映し終えている
        let isFinished = ignoresDrag || textEntryDrag != nil
        dragStart = nil
        ignoresDrag = false
        textEntryDrag = nil
        guard !isFinished else { return }
        if isSelectMode { commitSelectionDrag() } else { commitImageDraft() }
    }

    private func beginDrag(_ drag: ImageCanvasDrag, source: ImageEditSource) {
        // 離したことが届かないまま終わったドラッグ（窓がフォーカスを失ったときなど）の残りを捨てる
        clearDrafts()
        dragStart = drag.canvasStart
        // 打った数値は、これから置く・動かす注釈より先に効かせる
        commitPendingNumber()
        endNumberEditing()
        // 入力欄の枠とつまみは、どのモードでも先に受ける。後に回すと、
        // 欄の外を押したとみなして、打っている途中の文字を確定してしまう
        if let grab = drag.textEntryGrab, let entry = visibleTextEntry {
            ignoresDrag = false
            textEntryDrag = ImageTextEntryDrag(
                grab: grab,
                entry: entry,
                fontSize: entryFontSize,
                at: drag.start,
                pixelsPerPoint: drag.pixelsPerPoint
            )
            return
        }
        guard isSelectMode else {
            // 画像の外は端へ寄せて画像座標にする。範囲で決まる道具はそれで端に揃えられるが、
            // 番号や文字のように押した 1 点が形になる道具は、外を押しただけで端に残ってしまう
            ignoresDrag = imageTool.startsOnImageOnly && !drag.startsOnImage
            return
        }
        ignoresDrag = false
        // 打ち直しの途中で別の場所を押したら、先に書き込む
        commitImageText()
        let selection = ImageSelectionDrag(
            at: drag.start,
            selectedID: selectedID,
            content: imageContent,
            imageSize: source.size,
            pixelsPerPoint: drag.pixelsPerPoint,
            textSize: ImageTextStyle.size
        )
        selectedID = selection.targetID
        selectionDrag = selection
        lastPress = selection.targetID.map { ImageAnnotationPress(id: $0, time: drag.time, previous: lastPress) }
    }

    /// ドラッグの途中なら、何も残さずに打ち切る。離すまでの動きは無視する
    private func discardDrag() {
        guard dragStart != nil else { return }
        clearDrafts()
        ignoresDrag = true
    }

    private func clearDrafts() {
        imageDraftPoints = []
        imageDraft = nil
        selectionDrag = nil
        textEntryDrag = nil
    }

    /// ドラッグ中の操作を更新する。`point` は画像のピクセル座標
    private func updateImageDraft(at point: CGPoint, source: ImageEditSource) {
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
    private func commitImageDraft() {
        defer { clearDrafts() }
        guard let source = editingImage else { return }

        // 文字だけは離した時点では確定しない。押した位置に入力欄を出し、
        // 打ち終わってから（↩）書き込みになる
        if imageTool == .text {
            guard let point = imageDraftPoints.last else { return }
            // 入力欄を出したまま別の場所を押したときは、前の入力を先に書き込む
            commitImageText()
            imageTextEntry = ImageTextEntry(origin: ImageEditRules.textOrigin(
                forPressedPoint: point,
                fontSize: imageTextSize,
                in: ImageEditRules.cropRect(in: imageContent, imageSize: source.size)
            ))
            return
        }

        // 誤クリック相当の描き込みや小さすぎる切り抜きは、内容を変えずに捨てる
        guard let draft = imageDraft else { return }
        record(imageContent.applying(draft, imageSize: source.size))
    }

    // MARK: - 選んだ注釈

    /// 画面に出す内容。ドラッグ中の形を反映し、打ち直している文字は入力欄と二重に見えないよう隠す
    var displayedContent: ImageEditContent {
        if let retyping = imageTextEntry?.retyping {
            return imageContent.removing(retyping.id) ?? imageContent
        }
        return draggedContent ?? imageContent
    }

    /// 選んでいる注釈。ドラッグ中や打ち直しの途中なら、その時点の形を返す
    var selectedAnnotation: ImageAnnotation? {
        guard isSelectMode, let selectedID else { return nil }
        if let retyping = imageTextEntry?.retyping, retyping.id == selectedID { return retyping }
        return displayedContent.editableAnnotation(selectedID)
    }

    /// 選択枠とつまみを出す注釈。文字を打っている間は入力欄の枠だけにする
    var framedAnnotation: ImageAnnotation? {
        isTypingImageText ? nil : selectedAnnotation
    }

    private var draggedContent: ImageEditContent? {
        guard let source = editingImage else { return nil }
        return selectionDrag?.applied(to: imageContent, imageSize: source.size, textSize: ImageTextStyle.size)
    }

    private func commitSelectionDrag() {
        // 画面に出していた形をそのまま確定する
        let next = draggedContent
        // 動かしたときは位置の調整とみなし、続けて押してもダブルクリックには数えない
        if next != nil { lastPress = nil }
        clearDrafts()
        record(next)
        if let lastPress, lastPress.isDoubleClick { retypeText(lastPress.id) }
    }

    func deselect() {
        endNumberEditing()
        selectedID = nil
        lastPress = nil
    }

    func deleteSelection() {
        guard let id = selectedAnnotation?.id else { return }
        record(imageContent.removing(id))
        deselect()
    }

    /// 選んだ注釈を、画像のピクセル単位で動かす。
    /// - Parameter isRepeat: キーを押し続けて届いたものか。続いている分は 1 手にまとめる
    func nudgeSelection(by delta: CGVector, isRepeat: Bool) {
        guard let source = editingImage, let id = selectedAnnotation?.id,
              let stroke = imageContent.editableAnnotation(id)?.stroke
        else { return }
        let base = isRepeat ? nudgeBase ?? imageHistory : imageHistory
        let moved = ImageEditRules.moved(
            stroke,
            by: delta,
            in: ImageEditRules.cropRect(in: imageContent, imageSize: source.size),
            textSize: ImageTextStyle.size
        )
        guard let next = imageContent.replacing(id, with: moved) else { return }
        imageHistory = base.recording(next)
        nudgeBase = base
    }

    /// 内容を変えたときに 1 手として積む。変えられなかった（nil）ときは何もしない
    private func record(_ next: ImageEditContent?) {
        guard let next else { return }
        imageHistory = imageHistory.recording(next)
    }

    // MARK: - 設定

    /// 下段に出す設定。注釈を選んでいればその注釈の、描くモードなら次に描く注釈のもの。
    /// 選択モードで何も選んでいなければ nil
    var styleSettings: ImageStyleSettings? {
        guard isSelectMode else {
            return ImageStyleSettings(
                target: .nextStroke,
                tool: imageTool,
                color: imageTool.color(selected: imageColor),
                weight: imageWeight,
                fontSize: imageTextSize
            )
        }
        guard let annotation = selectedAnnotation, let source = editingImage else { return nil }
        return ImageStyleSettings(
            target: .annotation(annotation.id),
            tool: annotation.stroke.tool,
            color: annotation.stroke.color,
            weight: ImageEditRules.weight(forLineWidth: annotation.stroke.lineWidth, imageSize: source.size),
            fontSize: annotation.stroke.fontSize
        )
    }

    func setColor(_ color: StrokeColor, for target: ImageStyleTarget) {
        switch target {
        case .nextStroke:
            imageColor = color
        case .annotation(let id):
            guard !restyleRetyping(id, { $0.with(color: color) }) else { return }
            record(imageContent.recoloring(id, to: color))
        }
    }

    func setWeight(_ weight: StrokeWeight, for target: ImageStyleTarget) {
        switch target {
        case .nextStroke:
            imageWeight = weight
        case .annotation(let id):
            guard let source = editingImage else { return }
            record(imageContent.reweighting(id, to: weight, imageSize: source.size))
        }
    }

    /// 文字の大きさを画像ピクセルで指定する。
    /// 範囲外の値は入力欄から届きうるため、受け取る側で必ず丸める
    func setTextSize(_ size: CGFloat, for target: ImageStyleTarget) {
        // 読み込みが終わるまでは上限が決まらない。既定値のまま触らせない
        guard let source = editingImage else { return }
        let fontSize = ImageEditRules.clampedFontSize(size, forImageSize: source.size)
        switch target {
        case .nextStroke:
            imageTextSize = fontSize
        case .annotation(let id):
            guard !restyleRetyping(id, { $0.with(fontSize: fontSize) }),
                  let stroke = imageContent.editableAnnotation(id)?.stroke,
                  stroke.fontSize != fontSize
            else { return }
            record(imageContent.replacing(id, with: keepingVisible(stroke.with(fontSize: fontSize), source: source)))
        }
    }

    /// 開始番号を変える。置いてある番号もすべて振り直す
    func setStampStart(_ number: Int) {
        guard editingImage != nil else { return }
        record(imageContent.numberingStamps(from: number))
    }

    /// 入力中の文字の大きさを、いまの大きさから増減する（⌘+ / ⌘-）
    func changeEntryFontSize(by delta: CGFloat) {
        guard isTypingImageText, let settings = styleSettings else { return }
        setTextSize(entryFontSize + delta, for: settings.target)
    }

    /// その注釈を打ち直している途中なら、入力欄の見た目だけを変えて true を返す。
    /// 確定（↩）で文字と一緒に 1 手になり、取り消し（esc）で一緒に戻る
    private func restyleRetyping(_ id: UUID, _ change: (ImageStroke) -> ImageStroke) -> Bool {
        guard let entry = imageTextEntry, entry.retyping?.id == id else { return false }
        imageTextEntry = entry.restyled(change)
        return true
    }

    private func keepingVisible(
        _ stroke: ImageStroke,
        source: ImageEditSource,
        textSize: ImageTextMeasure = ImageTextStyle.size
    ) -> ImageStroke {
        ImageEditRules.keepingVisible(
            stroke,
            in: ImageEditRules.cropRect(in: imageContent, imageSize: source.size),
            textSize: textSize
        )
    }

    // MARK: - 文字の入力

    /// 入力欄に出す文字の色と大きさ
    var entryColor: StrokeColor { imageTextEntry?.retyping?.stroke.color ?? imageColor }
    var entryFontSize: CGFloat { imageTextEntry?.retyping?.stroke.fontSize ?? imageTextSize }

    /// 画面に出す入力欄。端へ動かしたあとに文字を減らしたり小さくしたりしても、
    /// 一部が必ず見える位置に出す。確定するときも同じ規則で位置を決める
    var visibleTextEntry: ImageTextEntry? {
        guard let entry = imageTextEntry, let source = editingImage else { return nil }
        let typed = ImageStroke(tool: .text, points: [entry.origin], lineWidth: 0, text: imageText, fontSize: entryFontSize)
        let visible = keepingVisible(typed, source: source, textSize: ImageTextEntryLayout.textSize)
        return visible.points.first.map(entry.moved) ?? entry
    }

    private func updateTextEntryDrag(to location: CGPoint, source: ImageEditSource) {
        guard let drag = textEntryDrag?.moved(to: location) else { return }
        textEntryDrag = drag
        // ドラッグの途中で確定や取り消しをしたら、離すまで何もしない
        guard let entry = imageTextEntry, entry.id == drag.entryID,
              let applied = drag.applied(
                  text: imageText,
                  currentFontSize: entryFontSize,
                  in: ImageEditRules.cropRect(in: imageContent, imageSize: source.size),
                  imageSize: source.size
              )
        else { return }
        let moved = entry.moved(to: applied.origin)
        if entry.retyping == nil {
            imageTextSize = applied.fontSize
            imageTextEntry = moved
        } else {
            imageTextEntry = moved.restyled { $0.with(fontSize: applied.fontSize) }
        }
    }

    /// 置いてあるテキストの打ち直しを始める（選択モードでのダブルクリック）
    private func retypeText(_ id: UUID) {
        guard let annotation = imageContent.editableAnnotation(id), annotation.stroke.tool == .text else { return }
        // 入力欄は作るときにだけ文字を受け取るので、欄を出すより先に入れておく
        imageText = annotation.stroke.text
        imageTextEntry = ImageTextEntry(retyping: annotation)
    }

    /// 入力中の文字を書き込みとして確定する。空なら何も残さない。
    /// どの経路を通っても、呼んだあとは入力欄が閉じて空になる
    func commitImageText() {
        guard let entry = imageTextEntry, let source = editingImage else {
            cancelImageText()
            return
        }
        let text = ImageEditRules.sanitizedText(imageText)
        cancelImageText()
        if let retyping = entry.retyping {
            commitRetyping(retyping, text: text, source: source)
            return
        }
        let stroke = ImageStroke(
            tool: .text,
            points: [entry.origin],
            lineWidth: lineWidth(for: .text, imageSize: source.size),
            color: imageColor,
            text: text,
            // 打ち終わった時点の大きさで書き込む。入力中に大きさを変えられるようにするため、
            // 入力欄を出した時点の値は覚えない
            fontSize: imageTextSize
        )
        record(imageContent.applying(.stroke(keepingVisible(stroke, source: source)), imageSize: source.size))
    }

    /// 打ち直した文字を、元の注釈と置き換える。空にしたら注釈ごと消す
    private func commitRetyping(_ retyping: ImageAnnotation, text: String, source: ImageEditSource) {
        guard !text.isEmpty else {
            record(imageContent.removing(retyping.id))
            deselect()
            return
        }
        let stroke = retyping.stroke.with(text: text)
        // 何も変えずに確定したときは、位置の調整もせずに元のままにする
        guard stroke != imageContent.editableAnnotation(retyping.id)?.stroke else { return }
        record(imageContent.replacing(retyping.id, with: keepingVisible(stroke, source: source)))
    }

    func cancelImageText() {
        imageTextEntry = nil
        imageText = ""
    }

    func undoImageEdit() {
        // 打ち直しの途中で「元に戻す」のボタンを押したら、打ち直しだけをやめる。
        // 先の手まで戻すと、打ち直している注釈そのものが消えることがある
        guard imageTextEntry?.retyping == nil else {
            cancelImageText()
            return
        }
        guard imageHistory.canUndo else { return }
        imageHistory = imageHistory.undone()
        if selectedID != nil, selectedAnnotation == nil { deselect() }
    }

    /// やり直せる手があるか。文字を打ち直している間は、打ち直している注釈そのものが
    /// 消えたり変わったりするため、やり直さない
    var canRedoImageEdit: Bool { imageHistory.canRedo && imageTextEntry?.retyping == nil }

    func redoImageEdit() {
        guard canRedoImageEdit else { return }
        imageHistory = imageHistory.redone()
        if selectedID != nil, selectedAnnotation == nil { deselect() }
    }

    /// 閉じると失われる変更があるか。確定していない入力中の文字も含める
    var hasUnsavedChanges: Bool {
        guard editingImage != nil else { return false }
        if hasRecordedChanges { return true }
        guard let entry = imageTextEntry else { return false }
        return imageText != (entry.retyping?.stroke.text ?? "")
    }

    /// 描き込み・トリミング・リサイズのどれかをしたか
    private var hasRecordedChanges: Bool {
        ImageEditRules.shouldSave(imageContent) || imageOutputSize != imageCropSize
    }

    /// 保存の結果。閉じるかどうかと、即編集の後始末は呼び出し側（`PanelViewModel`）が決める
    enum SaveOutcome {
        /// 読み込み中・読み込みに失敗・書き出しに失敗。編集は開いたままにする
        case kept
        /// 何も変えていない。履歴に触れずに閉じてよい
        case unchanged
        /// 保存した。保存後のアイテムが見つかれば添える
        case saved(ClipboardItem?)
    }

    /// 編集後の画像を履歴へ保存する。
    /// - Parameters:
    ///   - mode: 上書き（元のアイテムを書き換える）か、新規（元を残して増やす）か
    ///   - requiresUpdatedItem: 保存後のアイテムが見つからなければ失敗として扱うか（即編集で使う）
    func save(mode requestedMode: ImageSaveMode, requiresUpdatedItem: Bool) -> SaveOutcome {
        guard let item = editingImageItem else { return .kept }
        // 編集している間に、保持期間切れなどで元の画像が消えていたら、上書きする先が無い。
        // 新しい項目として残し、描き込みを失わないようにする
        let isOriginalGone = !store.items.contains { $0.id == item.id }
        let mode = isOriginalGone ? .addNew : requestedMode
        // 読み込み中と読み込みに失敗したときは、保存ボタンと同じく何もしない。
        // 閉じてしまうと、保存したつもりで何も残っていないことに気づけない
        guard editingImage != nil else { return .kept }
        // 入力欄に残ったままの文字と数値も書き込んでから保存する
        commitPendingInput()
        // 何も描いていなければ、どちらの保存でも履歴に触れずに閉じる。
        // 新規で増やしても元と同じ画像が並ぶだけで、探すときの邪魔にしかならない
        guard let source = editingImage, hasRecordedChanges else {
            return .unchanged
        }

        // フル解像度への描き込みはここで一度だけ行う。保存を押した直後の一瞬なので同期で処理する
        guard let output = ImageAnnotationRenderer.render(source: source, content: imageContent, width: Int(imageOutputSize.width)) else {
            imageEditError = "画像を書き出せませんでした"
            return .kept
        }
        guard ImageEditRules.canStore(byteCount: output.png.count) else {
            imageEditError = "編集後の画像が大きすぎるため保存できません"
            return .kept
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
        if requiresUpdatedItem, updated == nil {
            imageEditError = "編集内容を保存できませんでした"
            return .kept
        }
        return .saved(updated)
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
            let bounds = ImageEditRules.cropRect(in: imageContent, imageSize: source.size)
            let diameter = ImageEditRules.stampDiameter(lineWidth: lineWidth, in: bounds)
            stampDiameter = diameter
            points = [ImageEditRules.stampCenter(first, diameter: diameter, in: bounds)]
        } else { points = imageDraftPoints }
        return .stroke(ImageStroke(
            tool: imageTool,
            points: points,
            lineWidth: lineWidth,
            color: imageColor,
            stampNumber: imageTool == .stamp ? ImageEditRules.nextStampNumber(in: imageContent) : nil,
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

    /// 編集を閉じたときに呼ぶ。次の編集へ持ち越さない状態を戻す。
    /// 道具・色・太さは持ち越す（毎回選び直すのは煩わしい）
    func reset() {
        editingImageItem = nil
        editingImage = nil
        imageHistory = ImageEditHistory()
        clearDrafts()
        dragStart = nil
        ignoresDrag = false
        cancelImageText()
        pendingNumberCommit = nil
        // 開いた直後は置いた注釈が無いので、いつも描くモードから始める
        deselect()
        isSelectMode = false
        isEditingImageWidth = false
        isResizePanelOpen = false
        imageResizeTarget = .original
        imageExportFeedback = nil
        imageEditError = nil
        // 読み込み中だった場合、あとから届く結果を捨てさせる
        imageLoadToken = UUID()
    }
}
