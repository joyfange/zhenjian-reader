import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

// MARK: - 划线样式、颜色的小控件（阅读页选中条、笔记编辑页、笔记列表共用）

/// 一个样式的小样：一个「文」字 + 这种笔的画法（荧光底色 / 直线 / 波浪线 / 删除线）
struct HighlightStyleGlyph: View {
    let style: HighlightStyle
    var color: UIColor = HighlightColors.color(0)
    var size: CGFloat = 22

    var body: some View {
        Canvas { context, canvas in
            let tint = Color(uiColor: color)
            let glyphRect = CGRect(x: canvas.width * 0.12, y: canvas.height * 0.12, width: canvas.width * 0.76, height: canvas.height * 0.76)
            if style == .marker {
                context.fill(Path(roundedRect: glyphRect.insetBy(dx: -1, dy: 1), cornerRadius: 3), with: .color(tint.opacity(0.45)))
            }
            context.draw(Text("文").font(.system(size: size * 0.62, weight: style == .textColor ? .bold : .medium))
                            .foregroundColor(style == .textColor ? tint : .primary),
                         at: CGPoint(x: canvas.width / 2, y: canvas.height * 0.47))
            var path = Path()
            var dash: [CGFloat] = []
            switch style {
            case .marker, .textColor:
                return
            case .dashed:
                let y = canvas.height * 0.88
                path.move(to: CGPoint(x: glyphRect.minX, y: y))
                path.addLine(to: CGPoint(x: glyphRect.maxX, y: y))
                dash = [size * 0.16, size * 0.1]
            case .underline:
                let y = canvas.height * 0.86
                path.move(to: CGPoint(x: glyphRect.minX, y: y))
                path.addLine(to: CGPoint(x: glyphRect.maxX, y: y))
            case .wavy:
                let y = canvas.height * 0.86
                let steps = 24
                for step in 0...steps {
                    let t = CGFloat(step) / CGFloat(steps)
                    let x = glyphRect.minX + glyphRect.width * t
                    let point = CGPoint(x: x, y: y + 1.6 * sin(t * 2 * .pi * 2.2))
                    if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
            case .strike:
                let y = canvas.height * 0.48
                path.move(to: CGPoint(x: glyphRect.minX, y: y))
                path.addLine(to: CGPoint(x: glyphRect.maxX, y: y))
            }
            context.stroke(path, with: .color(tint), style: StrokeStyle(lineWidth: 1.6, lineCap: dash.isEmpty ? .round : .butt,
                                                                         lineJoin: .round, dash: dash))
        }
        .frame(width: size, height: size)
        .accessibilityLabel(style.name)
    }
}

/// 样式选择：四个小样排一行，选中的加底色
struct HighlightStylePicker: View {
    let selected: HighlightStyle?
    var color: UIColor = HighlightColors.color(0)
    /// 单行只画笔形（阅读页选中条用，矮一些；点按区 40pt，名称留给读屏）
    var compact = false
    let onPick: (HighlightStyle) -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    var body: some View {
        if compact { compactRow } else { grid }
    }

    private var compactRow: some View {
        HStack(spacing: 6) {
            ForEach(HighlightStyle.allCases) { style in
                let isOn = selected == style
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    onPick(style)
                } label: {
                    HighlightStyleGlyph(style: style, color: color, size: 22)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(isOn ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05), in: Capsule())
                        .overlay(Capsule().stroke(isOn ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1))
                        // 点按区是真实排版高度（28 + 上下各 6 = 40pt），不和上下两行的点按区重叠
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(style.name)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    private var grid: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(HighlightStyle.allCases) { style in
                let isOn = selected == style
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    onPick(style)
                } label: {
                    HStack(spacing: 3) {
                        HighlightStyleGlyph(style: style, color: color, size: 22)
                        Text(style.shortName).font(.caption2.weight(isOn ? .semibold : .regular))
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .frame(maxWidth: .infinity)
                    .background(isOn ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05), in: Capsule())
                    .overlay(Capsule().stroke(isOn ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(style.name)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}

/// 颜色选择：一排色点（7 种 + 跟随阅读主题的主题色），选中的带勾；onEdit 给了就在最后放一个「改颜色」按钮
struct HighlightColorPicker: View {
    let selected: Int?
    var dotSize: CGFloat = 26
    /// 点按区上下再加多少（阅读页选中条用）：算进排版高度，不往外扩，不会和相邻一行的点按区重叠
    var hitPadding: CGFloat = 0
    let onPick: (Int) -> Void
    var onEdit: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<HighlightColors.count, id: \.self) { index in
                Button {
                    onPick(index)
                } label: {
                    Circle()
                        .fill(Color(uiColor: HighlightColors.color(index)))
                        .frame(width: dotSize, height: dotSize)
                        .overlay {
                            if selected == index {
                                Image(systemName: "checkmark").font(.system(size: dotSize * 0.45, weight: .bold)).foregroundStyle(.white)
                            } else if index == HighlightColors.themeIndex {
                                Image(systemName: "sparkles").font(.system(size: dotSize * 0.42, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .padding(.vertical, hitPadding)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(HighlightColors.name(index) + "色")
                .accessibilityAddTraits(selected == index ? .isSelected : [])
            }
            if let onEdit {
                Button(action: onEdit) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: dotSize * 0.46, weight: .medium))
                        .frame(width: dotSize, height: dotSize)
                        .background(Color.primary.opacity(0.07), in: Circle())
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .padding(.vertical, hitPadding)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("笔记颜色与划线设置")
            }
        }
    }
}

// MARK: - 列表里的一条划线 / 想法 / 书签

struct NoteItemRow: View {
    let annotation: Annotation
    /// 显示章名（按章分组时不用再显示）
    var showsChapter = true
    var lineLimit = 4

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy/M/d HH:mm"
        return formatter
    }()

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if annotation.isBookmark {
                Image(systemName: "bookmark.fill").font(.footnote).foregroundStyle(.orange).padding(.top, 2).frame(width: 14)
            } else {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color(uiColor: HighlightColors.color(annotation.colorIndex)))
                    .frame(width: 4)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(annotation.text.isEmpty ? annotation.chapterTitle : annotation.displayText)
                    .font(.themed(.subheadline))
                    .lineLimit(lineLimit)
                if !annotation.isBookmark {
                    NoteImageStrip(id: annotation.id, side: 40)
                }
                if annotation.hasNote {
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: "text.bubble").font(.caption2).foregroundStyle(.tint).padding(.top, 2)
                        Text(annotation.note).font(.themed(.footnote)).foregroundStyle(.secondary).lineLimit(lineLimit)
                    }
                }
                HStack(spacing: 6) {
                    if annotation.favoritedAt != nil {
                        // 收藏（置顶）的笔记（v0.64.0）
                        Image(systemName: "star.fill").foregroundStyle(.orange).accessibilityLabel("已收藏")
                    }
                    if !annotation.isBookmark {
                        if annotation.hasLine {
                            HighlightStyleGlyph(style: annotation.style, color: HighlightColors.color(annotation.colorIndex), size: 16)
                        } else {
                            // 线已擦掉、只留想法（v0.61.1）
                            Text("仅想法")
                        }
                    }
                    Text((showsChapter && !annotation.chapterTitle.isEmpty ? annotation.chapterTitle + " · " : "")
                         + Self.dateFormatter.string(from: annotation.createdAt))
                        .lineLimit(1)
                    ForEach(annotation.tags.prefix(3), id: \.self) { tag in
                        Text("#" + tag).foregroundStyle(.tint)
                    }
                }
                .font(.themed(.caption2))
                .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }
}

// MARK: - 笔记编辑页：想法 + 颜色 + 样式 + #标签

struct NoteEditor: View {
    let annotation: Annotation
    /// 用过的标签（点一下插入）
    var knownTags: [String] = []
    let onSave: (_ note: String, _ color: Int, _ style: HighlightStyle) -> Void
    @State private var text = ""
    @State private var color = 0
    @State private var style = HighlightStyle.marker
    @State private var images: [URL] = []
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var importingFile = false
    @State private var viewing: NoteImageViewing?
    /// 正在识别图片里的文字（v0.64.0）
    @State private var recognizing = false
    @State private var ocrMessage: String?
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(annotation.text.isEmpty ? annotation.chapterTitle : annotation.displayText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(6)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glassPanel(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    if !annotation.isBookmark {
                        VStack(alignment: .leading, spacing: 10) {
                            HighlightStylePicker(selected: style, color: HighlightColors.color(color)) { style = $0 }
                            HighlightColorPicker(selected: color, dotSize: 24) { color = $0 }
                        }
                        .padding(12)
                        .glassPanel(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $text)
                            .focused($focused)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 160)
                        if text.isEmpty {
                            Text("写下这一刻的想法…  用 #标签 给想法分类")
                                .foregroundStyle(.tertiary)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }
                    .padding(8)
                    .glassPanel(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    if !annotation.isBookmark { imageSection }
                    let unused = knownTags.filter { !NoteTags.parse(text).contains($0) }
                    if !unused.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(unused.prefix(12), id: \.self) { tag in
                                    Button {
                                        let spacer = text.isEmpty || text.hasSuffix(" ") || text.hasSuffix("\n") ? "" : " "
                                        text += spacer + "#" + tag + " "
                                    } label: {
                                        Text("#" + tag)
                                            .font(.caption)
                                            .padding(.horizontal, 10).padding(.vertical, 5)
                                            .background(Color.primary.opacity(0.06), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    if let updated = annotation.updatedAt {
                        Text("创建于 \(annotation.createdAt.formatted(date: .abbreviated, time: .shortened)) · 修改于 \(updated.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                }
                .padding(16)
            }
            // 往下拖列表就收起键盘，键盘下面的标签行、图片也能看到（v0.60.8）
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: pickerItems) { _, items in
                guard !items.isEmpty else { return }
                let id = annotation.id
                Task {
                    for item in items {
                        if let data = try? await item.loadTransferable(type: Data.self) { NoteAttachments.add(data, to: id) }
                    }
                    images = NoteAttachments.images(for: id)
                    pickerItems = []
                }
            }
            .fileImporter(isPresented: $importingFile, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                for url in urls {
                    let scoped = url.startAccessingSecurityScopedResource()
                    if let data = try? Data(contentsOf: url) { NoteAttachments.add(data, to: annotation.id) }
                    if scoped { url.stopAccessingSecurityScopedResource() }
                }
                images = NoteAttachments.images(for: annotation.id)
            }
            .sheet(item: $viewing) { item in
                NoteImageViewer(url: item.url)
            }
            .navigationTitle(annotation.isBookmark ? "书签备注" : "想法")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("收起键盘") { focused = false }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        onSave(text, color, style)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                text = annotation.note
                color = min(max(annotation.colorIndex, 0), HighlightColors.count - 1)
                images = NoteAttachments.images(for: annotation.id)
                style = annotation.style
                if annotation.note.isEmpty { focused = true }
            }
        }
    }
}

extension NoteEditor {
    /// 想法里的图片：缩略图一排（点开看大图、右上角删掉），加图：相册 / 文件
    @ViewBuilder var imageSection: some View {
        let remaining = max(NoteAttachments.limit - images.count, 0)
        VStack(alignment: .leading, spacing: 8) {
            if !images.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(images, id: \.self) { url in
                            Button {
                                viewing = NoteImageViewing(url: url)
                            } label: {
                                NoteThumbnail(url: url, side: 64)
                            }
                            .buttonStyle(.plain)
                            .overlay(alignment: .topTrailing) {
                                Button {
                                    NoteAttachments.remove(url)
                                    images = NoteAttachments.images(for: annotation.id)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 17))
                                        .symbolRenderingMode(.palette)
                                        .foregroundStyle(.white, .black.opacity(0.55))
                                }
                                .buttonStyle(.plain)
                                .offset(x: 5, y: -5)
                                .accessibilityLabel("删除这张图")
                            }
                        }
                    }
                    .padding(.top, 6)
                    .padding(.trailing, 6)
                }
            }
            HStack(spacing: 10) {
                PhotosPicker(selection: $pickerItems, maxSelectionCount: max(remaining, 1), matching: .images) {
                    Label("相册", systemImage: "photo.on.rectangle")
                        .font(.footnote)
                }
                .disabled(remaining == 0)
                Button {
                    importingFile = true
                } label: {
                    Label("图片文件", systemImage: "doc.richtext")
                        .font(.footnote)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .disabled(remaining == 0)
                if !images.isEmpty {
                    Button { recognizeText() } label: {
                        Label(recognizing ? "识别中…" : "识别文字", systemImage: "text.viewfinder")
                            .font(.footnote)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                    .disabled(recognizing)
                }
                Spacer()
                Text(images.isEmpty ? "可附 \(NoteAttachments.limit) 张图" : "\(images.count)/\(NoteAttachments.limit)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(12)
        .glassPanel(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        if let ocrMessage {
            Text(ocrMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        }
    }

    /// 识别这条笔记所有图片里的文字，接在想法后面（可以再改；不点「保存」就不会存）
    func recognizeText() {
        guard !recognizing, !images.isEmpty else { return }
        recognizing = true
        ocrMessage = nil
        let urls = images
        Task { @MainActor in
            let found = await NoteOCR.recognize(urls)
            recognizing = false
            guard !found.isEmpty else {
                ocrMessage = "图片里没有识别出文字。"
                return
            }
            let spacer = text.isEmpty || text.hasSuffix("\n") ? "" : "\n"
            text += spacer + found
            ocrMessage = "已把识别出的文字接在想法后面，可以再改。"
        }
    }
}

struct NoteImageViewing: Identifiable {
    let url: URL
    var id: String { url.path }
}

/// 想法图片的缩略图（圆角方块，按文件缓存）
struct NoteThumbnail: View {
    let url: URL
    var side: CGFloat = 56

    var body: some View {
        Group {
            if let image = NoteAttachments.thumbnail(url, side: side) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Color.primary.opacity(0.08).overlay(Image(systemName: "photo").foregroundStyle(.secondary))
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// 列表、气泡里的一排小图（没有图时什么都不画）
struct NoteImageStrip: View {
    let id: UUID
    var side: CGFloat = 40
    @State private var viewing: NoteImageViewing?

    var body: some View {
        let urls = NoteAttachments.images(for: id)
        if !urls.isEmpty {
            HStack(spacing: 6) {
                ForEach(urls.prefix(4), id: \.self) { url in
                    NoteThumbnail(url: url, side: side)
                        .onTapGesture { viewing = NoteImageViewing(url: url) }
                }
                if urls.count > 4 {
                    Text("+\(urls.count - 4)").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .sheet(item: $viewing) { item in NoteImageViewer(url: item.url) }
        }
    }
}

/// 看想法里的一张图（可分享、存到相册）
struct NoteImageViewer: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let image = UIImage(contentsOfFile: url.path) {
                    ScrollView([.horizontal, .vertical]) {
                        Image(uiImage: image).resizable().scaledToFit()
                            .frame(maxWidth: .infinity)
                    }
                } else {
                    Text("图片已不在").foregroundStyle(.secondary)
                }
            }
            .navigationTitle("想法图片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                }
            }
        }
    }
}

// MARK: - 导出

enum NotesExporter {
    enum Format: String, CaseIterable, Identifiable {
        case markdown = "Markdown", plain = "纯文本"
        var id: String { rawValue }
    }

    /// 一本或多本书的笔记：书 › 章 › 每条（按书中位置）
    static func export(_ groups: [(title: String, author: String, items: [Annotation])], format: Format) -> String {
        var lines: [String] = []
        switch format {
        case .markdown: lines += ["# 枕简笔记", ""]
        case .plain: break
        }
        for group in groups where !group.items.isEmpty {
            let highlights = group.items.filter { !$0.isBookmark }.count
            let thoughts = group.items.filter(\.hasNote).count
            let heading = "《\(group.title)》" + (group.author.isEmpty ? "" : " \(group.author)")
            switch format {
            case .markdown:
                lines.append("## " + heading)
                lines.append("")
                lines.append("划线 \(highlights) · 想法 \(thoughts)")
                lines.append("")
            case .plain:
                lines.append(heading)
                lines.append("划线 \(highlights) · 想法 \(thoughts)")
                lines.append(String(repeating: "─", count: 12))
            }
            var chapter: String?
            for item in group.items.sorted(by: { ($0.chapterIndex, $0.offset) < ($1.chapterIndex, $1.offset) }) {
                if item.chapterTitle != chapter {
                    chapter = item.chapterTitle
                    switch format {
                    case .markdown: lines += ["### \(item.chapterTitle)", ""]
                    case .plain: lines += ["", "◆ \(item.chapterTitle)", ""]
                    }
                }
                let text = item.displayText.replacingOccurrences(of: "\n", with: " ")
                switch format {
                case .markdown:
                    lines.append(item.isBookmark ? "- 🔖 \(text)" : "> \(text)")
                    if item.hasNote {
                        lines.append("")
                        lines.append(item.note)
                    }
                    let images = NoteAttachments.count(for: item.id)
                    if images > 0 {
                        lines.append("")
                        lines.append("*附图 \(images) 张*")
                    }
                    lines.append("")
                case .plain:
                    lines.append(item.isBookmark ? "🔖 \(text)" : "◼︎ \(text)")
                    if item.hasNote { lines.append("    想法：\(item.note.replacingOccurrences(of: "\n", with: "\n    "))") }
                    let images = NoteAttachments.count(for: item.id)
                    if images > 0 { lines.append("    （附图 \(images) 张）") }
                    lines.append("")
                }
            }
            if format == .plain { lines.append("") }
        }
        return lines.joined(separator: "\n")
    }

    /// Obsidian 预设（v0.64.0）：Markdown 前面加一段 YAML 属性（front matter），放进 Obsidian 库就能按属性、标签检索；
    /// 正文和普通 Markdown 导出一样（想法里的 #标签 在 Obsidian 里本来就是标签）
    static func obsidian(_ groups: [(title: String, author: String, items: [Annotation])], title: String) -> String {
        let books = groups.filter { !$0.items.isEmpty }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        var lines = ["---", "title: " + yaml(title), "source: 枕简"]
        if books.count == 1, let book = books.first {
            lines.append("book: " + yaml(book.title))
            if !book.author.isEmpty { lines.append("author: " + yaml(book.author)) }
        } else {
            lines.append("books:")
            lines += books.map { "  - " + yaml($0.title) }
        }
        let highlightCount = books.reduce(0) { total, book in total + book.items.filter { !$0.isBookmark }.count }
        lines.append("highlights: \(highlightCount)")
        lines.append("created: " + formatter.string(from: Date()))
        lines += ["tags:", "  - 枕简", "  - 读书笔记", "---", ""]
        return lines.joined(separator: "\n") + export(books, format: .markdown)
    }

    /// YAML 里的一个字符串：总是加双引号，转义反斜杠、双引号和换行
    private static func yaml(_ text: String) -> String {
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
        return "\"" + escaped + "\""
    }

    /// flomo 预设（v0.64.0）：一条笔记一段，原文、想法、出处，末尾带 #枕简 #书名 标签，段与段之间空一行。
    /// 通过系统分享面板交给 flomo（不接 flomo 的 API，不联网）
    static func flomo(_ groups: [(title: String, author: String, items: [Annotation])]) -> String {
        var blocks: [String] = []
        for group in groups where !group.items.isEmpty {
            let tag = "#" + group.title.filter { !$0.isWhitespace && $0 != "#" }
            for item in group.items.sorted(by: { ($0.chapterIndex, $0.offset) < ($1.chapterIndex, $1.offset) }) {
                var lines: [String] = []
                let text = item.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { lines.append(item.isBookmark ? "🔖 " + text : "「" + text + "」") }
                if item.hasNote { lines.append(item.note.trimmingCharacters(in: .whitespacesAndNewlines)) }
                var source = "——《\(group.title)》"
                if !item.chapterTitle.isEmpty { source += " · " + item.chapterTitle }
                lines.append(source)
                lines.append(tag.count > 1 ? "#枕简 " + tag : "#枕简")
                blocks.append(lines.joined(separator: "\n"))
            }
        }
        return blocks.joined(separator: "\n\n")
    }

    /// 写成临时文件（分享到「文件」、其他 App）
    static func file(_ text: String, name: String, format: Format) -> URL? {
        let safe = name.replacingOccurrences(of: "/", with: "／")
        let url = FileManager.default.temporaryDirectory.appending(path: safe + (format == .markdown ? ".md" : ".txt"))
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}

// MARK: - 筛选与排序（笔记页、阅读页目录里的「笔记」共用）

struct NoteFilter: Equatable {
    var color: Int? = nil
    var style: HighlightStyle? = nil
    /// 只看写了想法的
    var thoughtsOnly = false
    var tag: String? = nil

    var isActive: Bool { color != nil || style != nil || thoughtsOnly || tag != nil }

    func matches(_ item: Annotation) -> Bool {
        if (color != nil || style != nil) && item.isBookmark { return false }
        if let color, item.colorIndex != color { return false }
        if let style, !item.hasLine || item.style != style { return false }
        if thoughtsOnly, !item.hasNote { return false }
        if let tag, !item.tags.contains(tag) { return false }
        return true
    }
}

enum NoteSort: Int, CaseIterable, Identifiable {
    /// 按书中位置（章、章内位置）
    case position = 0
    /// 最新的在前
    case newest
    /// 最早的在前
    case oldest

    var id: Int { rawValue }
    var name: String {
        switch self {
        case .position: return "按书中位置"
        case .newest: return "最新的在前"
        case .oldest: return "最早的在前"
        }
    }
    static let key = "reader.notes.sort"

    func sorted(_ items: [Annotation]) -> [Annotation] {
        switch self {
        case .position: return items.sorted { ($0.chapterIndex, $0.offset, $0.createdAt) < ($1.chapterIndex, $1.offset, $1.createdAt) }
        case .newest: return items.sorted { $0.createdAt > $1.createdAt }
        case .oldest: return items.sorted { $0.createdAt < $1.createdAt }
        }
    }
}

/// 一行：排序 + 筛选两个小按钮，已选的筛选条件显示成可点掉的小胶囊
struct NoteFilterBar: View {
    @Binding var filter: NoteFilter
    @Binding var sortRaw: Int
    var tags: [String] = []
    /// 现在显示几条（筛选后）
    var count: Int? = nil

    private var sort: NoteSort { NoteSort(rawValue: sortRaw) ?? .position }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                PopoverMenu(items: NoteSort.allCases.map { option in
                    PopoverMenuItem(title: option.name, checked: option == sort) { sortRaw = option.rawValue }
                }) {
                    chip(sort == .position ? "位置" : (sort == .newest ? "最新" : "最早"), icon: "arrow.up.arrow.down", active: false)
                }
                .accessibilityLabel("排序：\(sort.name)")
                PopoverMenu(items: filterItems) {
                    chip(filter.isActive ? "筛选中" : "筛选", icon: "line.3.horizontal.decrease", active: filter.isActive)
                }
                .accessibilityLabel("筛选")
                if filter.thoughtsOnly {
                    removable("有想法") { filter.thoughtsOnly = false }
                }
                if let style = filter.style {
                    removable(style.name) { filter.style = nil }
                }
                if let color = filter.color {
                    removable(HighlightColors.name(color) + "色", dot: color) { filter.color = nil }
                }
                if let tag = filter.tag {
                    removable("#" + tag) { filter.tag = nil }
                }
                if let count {
                    Text("\(count) 条").font(.caption).foregroundStyle(.secondary).padding(.leading, 2)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var filterItems: [PopoverMenuItem] {
        var items = [PopoverMenuItem(title: "全部", checked: !filter.isActive) { filter = NoteFilter() },
                     PopoverMenuItem(title: "只看有想法的", icon: "text.bubble", checked: filter.thoughtsOnly) { filter.thoughtsOnly.toggle() }]
        for style in HighlightStyle.allCases {
            items.append(PopoverMenuItem(title: style.name, checked: filter.style == style) {
                filter.style = filter.style == style ? nil : style
            })
        }
        for index in HighlightColors.all.indices {
            items.append(PopoverMenuItem(title: HighlightColors.name(index) + "色", icon: "circle.fill", checked: filter.color == index) {
                filter.color = filter.color == index ? nil : index
            })
        }
        for tag in tags.prefix(20) {
            items.append(PopoverMenuItem(title: "#" + tag, checked: filter.tag == tag) {
                filter.tag = filter.tag == tag ? nil : tag
            })
        }
        return items
    }

    private func chip(_ title: String, icon: String, active: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.caption2.weight(.semibold))
            Text(title).font(.caption.weight(.medium))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .foregroundStyle(active ? Color.white : Color.primary)
        .background(active ? Color.accentColor : Color.primary.opacity(0.07), in: Capsule())
        .contentShape(Capsule())
    }

    private func removable(_ title: String, dot: Int? = nil, remove: @escaping () -> Void) -> some View {
        Button(action: remove) {
            HStack(spacing: 4) {
                if let dot {
                    Circle().fill(Color(uiColor: HighlightColors.color(dot))).frame(width: 9, height: 9)
                }
                Text(title).font(.caption)
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Color.accentColor.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("去掉筛选：\(title)")
    }
}

/// 所有标签，用得多的在前
func noteTagList(_ items: [Annotation]) -> [String] {
    var counts: [String: Int] = [:]
    for item in items where item.hasNote {
        for tag in item.tags { counts[tag, default: 0] += 1 }
    }
    return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
}
