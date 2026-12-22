import SwiftUI
import UIKit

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
            context.draw(Text("文").font(.system(size: size * 0.62, weight: .medium)).foregroundColor(.primary),
                         at: CGPoint(x: canvas.width / 2, y: canvas.height * 0.47))
            var path = Path()
            switch style {
            case .marker:
                return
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
            context.stroke(path, with: .color(tint), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size)
        .accessibilityLabel(style.name)
    }
}

/// 样式选择：四个小样排一行，选中的加底色
struct HighlightStylePicker: View {
    let selected: HighlightStyle?
    var color: UIColor = HighlightColors.color(0)
    let onPick: (HighlightStyle) -> Void

    var body: some View {
        HStack(spacing: 6) {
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

/// 颜色选择：一排色点，选中的带勾
struct HighlightColorPicker: View {
    let selected: Int?
    var dotSize: CGFloat = 26
    let onPick: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(HighlightColors.all.indices, id: \.self) { index in
                Button {
                    onPick(index)
                } label: {
                    Circle()
                        .fill(Color(uiColor: HighlightColors.color(index)))
                        .frame(width: dotSize, height: dotSize)
                        .overlay {
                            if selected == index {
                                Image(systemName: "checkmark").font(.system(size: dotSize * 0.45, weight: .bold)).foregroundStyle(.white)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(HighlightColors.name(index) + "色")
                .accessibilityAddTraits(selected == index ? .isSelected : [])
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
                Text(annotation.text.isEmpty ? annotation.chapterTitle : annotation.text)
                    .font(.themed(.subheadline))
                    .lineLimit(lineLimit)
                if annotation.hasNote {
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: "text.bubble").font(.caption2).foregroundStyle(.tint).padding(.top, 2)
                        Text(annotation.note).font(.themed(.footnote)).foregroundStyle(.secondary).lineLimit(lineLimit)
                    }
                }
                HStack(spacing: 6) {
                    if !annotation.isBookmark {
                        HighlightStyleGlyph(style: annotation.style, color: HighlightColors.color(annotation.colorIndex), size: 16)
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
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(annotation.text.isEmpty ? annotation.chapterTitle : annotation.text)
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
            .navigationTitle(annotation.isBookmark ? "书签备注" : "想法")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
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
                color = min(max(annotation.colorIndex, 0), HighlightColors.all.count - 1)
                style = annotation.style
                if annotation.note.isEmpty { focused = true }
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
                let text = item.text.replacingOccurrences(of: "\n", with: " ")
                switch format {
                case .markdown:
                    lines.append(item.isBookmark ? "- 🔖 \(text)" : "> \(text)")
                    if item.hasNote {
                        lines.append("")
                        lines.append(item.note)
                    }
                    lines.append("")
                case .plain:
                    lines.append(item.isBookmark ? "🔖 \(text)" : "◼︎ \(text)")
                    if item.hasNote { lines.append("    想法：\(item.note.replacingOccurrences(of: "\n", with: "\n    "))") }
                    lines.append("")
                }
            }
            if format == .plain { lines.append("") }
        }
        return lines.joined(separator: "\n")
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
        if let style, item.style != style { return false }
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
