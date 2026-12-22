import AppKit
import Combine
import Foundation
import ImageIO
import PasteCore

/// 文字の入力 1 回分。打っている中身は `ImageEditorModel.imageText` が持つ
struct ImageTextEntry: Equatable, Identifiable {
    /// 入力欄を使い回すかどうかを、位置ではなくこれで決める。
    /// 別の場所を押して入力を始め直したら、変換や取り消しの履歴ごと新しい欄に替える
    let id = UUID()
    /// 文字の左上（画像座標）
    let origin: CGPoint
}

/// 画像編集（⌘E）の状態と操作。
///
/// パネルの ViewModel（`PanelViewModel`）から切り出したもの。編集の開始・保存・中止に伴う
/// パネル側の後始末（パネルの高さ、即編集の結果の受け渡し、検索欄へのフォーカス）は
/// ViewModel が受け持ち、ここは画像と描き込みだけを扱う
final class ImageEditorModel: ObservableObject {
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
    /// 取り消し（⌘Z）の履歴。いまの編集内容は `imageContent`
    @Published private(set) var imageHistory = ImageEditHistory() {
        // 描き込みや取り消しをしたら、直前の保存やコピーの失敗の知らせは古くなる。
        // 知らせは画像の上に重ねて出すため、残すと画像の上端を隠し続ける
        didSet { imageEditError = nil }
    }
    /// いまの編集内容（置いた注釈と切り抜き）。表示と保存はこれを見る
    var imageContent: ImageEditContent { imageHistory.current }
    /// ドラッグ中の操作。離すまで編集内容には入れない
    @Published private(set) var imageDraft: ImageEdit?
    /// 入力中の文字。nil なら入力していない
    @Published private(set) var imageTextEntry: ImageTextEntry?
    @Published var imageText = ""
    @Published private(set) var imageEditError: String?

    private var imageDraftPoints: [CGPoint] = []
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
            }
        }
        return true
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
            imageTextEntry = ImageTextEntry(origin: ImageEditRules.textOrigin(
                forPressedPoint: point,
                fontSize: imageTextSize,
                in: ImageEditRules.cropRect(in: imageContent, imageSize: source.size)
            ))
            return
        }

        // 誤クリック相当の描き込みや小さすぎる切り抜きは、内容を変えずに捨てる
        guard let draft = imageDraft,
              let next = imageContent.applying(draft, imageSize: source.size) else { return }
        imageHistory = imageHistory.recording(next)
    }

    /// 入力中の文字を書き込みとして確定する。空なら何も残さない。
    /// どの経路を通っても、呼んだあとは入力欄が閉じて空になる
    func commitImageText() {
        guard let entry = imageTextEntry, let source = editingImage else {
            cancelImageText()
            return
        }
        let stroke = ImageStroke(
            tool: .text,
            points: [entry.origin],
            lineWidth: lineWidth(for: .text, imageSize: source.size),
            color: imageColor,
            text: ImageEditRules.sanitizedText(imageText),
            // 打ち終わった時点の大きさで書き込む。入力中に大きさを変えられるようにするため、
            // 入力欄を出した時点の値は覚えない
            fontSize: imageTextSize
        )
        cancelImageText()
        guard let next = imageContent.applying(.stroke(stroke), imageSize: source.size) else { return }
        imageHistory = imageHistory.recording(next)
    }

    func cancelImageText() {
        imageTextEntry = nil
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
        guard imageHistory.canUndo else { return }
        imageHistory = imageHistory.undone()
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
    func save(mode: ImageSaveMode, requiresUpdatedItem: Bool) -> SaveOutcome {
        guard let item = editingImageItem else { return .kept }
        // 読み込み中と読み込みに失敗したときは、保存ボタンと同じく何もしない。
        // 閉じてしまうと、保存したつもりで何も残っていないことに気づけない
        guard editingImage != nil else { return .kept }
        // 入力欄に残ったままの文字も書き込んでから保存する
        commitImageText()
        // 何も描いていなければ、どちらの保存でも履歴に触れずに閉じる。
        // 新規で増やしても元と同じ画像が並ぶだけで、探すときの邪魔にしかならない
        guard let source = editingImage, (ImageEditRules.shouldSave(imageContent) || (imageOutputSize != imageCropSize)) else {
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
        imageDraft = nil
        imageDraftPoints = []
        imageTextEntry = nil
        imageText = ""
        isEditingImageTextSize = false
        isEditingImageWidth = false
        isResizePanelOpen = false
        imageResizeTarget = .original
        imageExportFeedback = nil
        imageEditError = nil
        // 読み込み中だった場合、あとから届く結果を捨てさせる
        imageLoadToken = UUID()
    }
}
