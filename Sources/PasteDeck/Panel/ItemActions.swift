import PasteCore
import SwiftUI

// 履歴 1 件分の操作の出し方。ポインタを合わせたときのボタンと、右クリックのメニュー

/// ポインタを合わせたときに出す操作ボタン（コピー・プレビュー・ピン・削除）
struct ItemHoverActions: View {
    /// 削除だけ離す間隔。隣を押そうとして消さないようにする
    private static let deleteGap: CGFloat = 8

    let item: ClipboardItem
    @ObservedObject var viewModel: PanelViewModel
    @Environment(\.paletteColors) private var palette
    @Environment(\.paletteScale) private var scale

    var body: some View {
        // ボタンの押せる範囲どうしを隙間なく並べ、間を押しても何も起きない場所を作らない
        HStack(spacing: 0) {
            button("コピー", symbol: "doc.on.doc") { viewModel.copy(item) }
            button("プレビュー（Space / ⌘Y）", symbol: "eye") { viewModel.beginPreview(item) }
            button(item.isPinned ? "ピンを外す" : "ピン留め", symbol: item.isPinned ? "pin.slash" : "pin") {
                viewModel.togglePin(item)
            }
            button("削除", symbol: "trash") { viewModel.delete(item) }
                .padding(.leading, Self.deleteGap * scale)
        }
        .foregroundStyle(paletteStyle(palette?.secondaryText, else: Color.readableSecondary))
    }

    private func button(_ help: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(ItemHoverButtonStyle(scale: scale, highlight: palette?.controlFill))
            .help(help)
    }
}

/// 小さなアイコンのまま、押せる範囲を広げるボタン。押せる範囲はポインタを合わせると見える
private struct ItemHoverButtonStyle: ButtonStyle {
    /// 押せる範囲の一辺。HIG が macOS で最小とする 20pt より広くする
    private static let side: CGFloat = 24
    private static let iconSize: CGFloat = 12
    private static let highlightRadius: CGFloat = 6

    let scale: CGFloat
    let highlight: Color?

    func makeBody(configuration: Configuration) -> some View {
        HoverBody(configuration: configuration, scale: scale, highlight: highlight)
    }

    private struct HoverBody: View {
        let configuration: Configuration
        let scale: CGFloat
        let highlight: Color?
        @StateWrapper private var isHovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: highlightRadius * scale, style: .continuous)
            configuration.label
                .font(.system(size: iconSize * scale, weight: .semibold))
                .frame(width: side * scale, height: side * scale)
                .background(shape.fill(isHovering ? (highlight ?? Color.primary.opacity(0.08)) : Color.clear))
                .opacity(configuration.isPressed ? 0.6 : 1)
                .contentShape(Rectangle())
                .onHover { isHovering = $0 }
        }
    }
}

/// カードと行の右クリックのメニュー。
///
/// どの操作もキーやボタンからもできる。HIG に合わせて、いま使えない項目は薄くせずに隠し、
/// キーの表記は付けず、削除は最後に置く
struct ItemContextMenu: View {
    let item: ClipboardItem
    let viewModel: PanelViewModel

    var body: some View {
        Section {
            Button { viewModel.activate(item) } label: {
                Label("貼り付け", systemImage: "doc.on.clipboard")
            }
            if let alternate = alternatePasteTitle {
                Button { viewModel.activate(item, alternate: true) } label: {
                    Label(alternate.title, systemImage: alternate.symbol)
                }
            }
            Button { viewModel.copy(item) } label: {
                Label("コピー", systemImage: "doc.on.doc")
            }
        }
        Section {
            Button { viewModel.beginPreview(item) } label: {
                Label("プレビュー", systemImage: "eye")
            }
            if ItemPreviewMeta.canEdit(item) {
                Button { viewModel.edit(item) } label: {
                    Label("編集", systemImage: "pencil")
                }
            }
            if item.kind == .image {
                Button { viewModel.recognize(item) } label: {
                    Label("文字を読み取る", systemImage: "text.viewfinder")
                }
            }
            Button { viewModel.togglePin(item) } label: {
                Label(item.isPinned ? "ピンを外す" : "ピン留め", systemImage: item.isPinned ? "pin.slash" : "pin")
            }
        }
        Section {
            Button(role: .destructive) { viewModel.delete(item) } label: {
                Label("削除", systemImage: "trash")
            }
        }
    }

    /// ⇧↩ と同じ貼り方。ファイルの履歴は、普通の貼り付けと結果が変わらないので出さない
    private var alternatePasteTitle: (title: String, symbol: String)? {
        guard item.kind != .fileList else { return nil }
        switch PasteRules.alternatePaste(for: item.kind) {
        case .plainText: return ("プレーンテキストで貼り付け", "textformat")
        case .file: return ("ファイルとして貼り付け", "doc")
        }
    }
}
