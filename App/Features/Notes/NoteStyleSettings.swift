import SwiftUI
import UIKit
import CoreText

// MARK: - 笔记颜色与划线设置（阅读页选中条里的「调色」按钮、笔记页右上角菜单打开）

struct NoteStyleSettingsView: View {
    /// 预览用阅读页的字体、字号、行距、配色
    var layout: LayoutStyle = .default
    /// 关掉时通知阅读页重画
    var onChange: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var revision = 0
    @State private var gap = HighlightLineSettings.gap
    @State private var weight = HighlightLineSettings.weight
    @State private var names: [String] = (0..<HighlightColors.themeIndex).map { HighlightColors.isCustomized($0) ? HighlightColors.name($0) : "" }

    private var previewHeight: CGFloat {
        let size = CGFloat(min(max(layout.fontSize, 14), 24))
        return CGFloat(HighlightSamplePreview.entries.count) * (size * 1.45 + CGFloat(min(max(layout.lineSpacing, 2), 18))) + 20
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HighlightSamplePreview(layout: layout, revision: revision)
                        .frame(height: previewHeight)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                    LabeledContent("线离字") {
                        Picker("线离字", selection: $gap) {
                            ForEach(HighlightLineSettings.gapOptions, id: \.value) { option in
                                Text(option.name).tag(option.value)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 210)
                    }
                    LabeledContent("粗细") {
                        Picker("粗细", selection: $weight) {
                            ForEach(HighlightLineSettings.weightOptions, id: \.value) { option in
                                Text(option.name).tag(option.value)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 210)
                    }
                } header: {
                    Text("划线")
                } footer: {
                    Text("直线、波浪线、虚线画在字形下面，按字号的比例空开，再紧的行距也不会碰到下一行；竖排时画在字的右侧。删除线压在字身正中，不受这里影响。预览用的是你现在的阅读字体、字号和行距。")
                }

                Section {
                    ForEach(0..<HighlightColors.count, id: \.self) { index in
                        colorRow(index)
                    }
                } header: {
                    Text("笔记颜色")
                } footer: {
                    Text("点色块改颜色，点名字改名（筛选、导出里用这个名字）。改了以后，用这个颜色划过的线一起变；「已修改」的颜色可以一键恢复。主题色跟着阅读主题走（浅色纸是朱砂，深色是暖金）。")
                }
            }
            .navigationTitle("笔记颜色与划线")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }.fontWeight(.semibold)
                }
            }
            .onChange(of: gap) { _, value in
                HighlightLineSettings.gap = value
                revision += 1
            }
            .onChange(of: weight) { _, value in
                HighlightLineSettings.weight = value
                revision += 1
            }
            .onDisappear { onChange() }
        }
    }

    @ViewBuilder
    private func colorRow(_ index: Int) -> some View {
        let _ = revision
        if index == HighlightColors.themeIndex {
            HStack(spacing: 12) {
                Circle()
                    .fill(Color(uiColor: HighlightColors.color(index)))
                    .frame(width: 28, height: 28)
                    .overlay(Image(systemName: "sparkles").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white))
                Text("主题色")
                Spacer()
                Text("跟随阅读主题").font(.footnote).foregroundStyle(.secondary)
            }
        } else {
            HStack(spacing: 12) {
                ColorPicker("", selection: colorBinding(index), supportsOpacity: false)
                    .labelsHidden()
                    .frame(width: 34)
                VStack(alignment: .leading, spacing: 2) {
                    TextField(HighlightColors.defaultNames[index], text: nameBinding(index))
                    HStack(spacing: 6) {
                        Text(RGBAColor(HighlightColors.color(index)).hexString)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                        if HighlightColors.isCustomized(index) {
                            Text("已修改").font(.caption2).foregroundStyle(.orange)
                        }
                    }
                }
                Spacer()
                if HighlightColors.isCustomized(index) {
                    Button {
                        HighlightColors.reset(index)
                        names[index] = ""
                        revision += 1
                    } label: {
                        Image(systemName: "arrow.uturn.backward.circle").font(.title3)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("恢复默认颜色和名字")
                }
            }
        }
    }

    private func colorBinding(_ index: Int) -> Binding<Color> {
        Binding(get: { Color(uiColor: HighlightColors.color(index)) },
                set: { value in
                    HighlightColors.setColor(UIColor(value), at: index)
                    revision += 1
                })
    }

    private func nameBinding(_ index: Int) -> Binding<String> {
        Binding(get: { names.indices.contains(index) ? names[index] : "" },
                set: { value in
                    guard names.indices.contains(index) else { return }
                    names[index] = value
                    HighlightColors.setName(value, at: index)
                })
    }
}

/// 划线预览：用阅读页同一套绘制（CoreTextPageView + 划线画法）画几行示例，每行一支笔
struct HighlightSamplePreview: UIViewRepresentable {
    var layout: LayoutStyle
    var revision: Int

    static let entries: [(style: HighlightStyle, label: String, body: String, color: Int)] = [
        (.marker, "荧光笔  ", "把一句话涂上底色", 0),
        (.underline, "直线  ", "画在字的下面，留一点空", 2),
        (.wavy, "波浪线  ", "起伏也不碰到下一行", 3),
        (.dashed, "虚线  ", "轻一点的标记", 4),
        (.strike, "删除线  ", "压在字身正中", 6),
        (.textColor, "字色  ", "直接把字换成这种颜色", 5),
    ]

    func makeUIView(context: Context) -> CoreTextPageView {
        let view = CoreTextPageView(frame: .zero)
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: CoreTextPageView, context: Context) {
        let built = Self.sample(layout: layout)
        view.backgroundColor = layout.palette.backgroundColor
        view.framesetter = CTFramesetterCreateWithAttributedString(built.text as CFAttributedString)
        view.range = NSRange(location: 0, length: built.text.length)
        view.highlights = built.highlights
        view.vertical = false
        view.setNeedsDisplay()
    }

    static func sample(layout: LayoutStyle) -> (text: NSAttributedString, highlights: [PageHighlight]) {
        let size = min(max(layout.fontSize, 14), 24)
        let font = layout.font(size: size, weight: layout.bodyWeight)
        let labelFont = UIFont.systemFont(ofSize: CGFloat(size) * 0.62, weight: .medium)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = CGFloat(min(max(layout.lineSpacing, 2), 18))
        paragraph.firstLineHeadIndent = 10
        paragraph.headIndent = 10
        let textColor = layout.palette.textColor
        let text = NSMutableAttributedString()
        var highlights: [PageHighlight] = []
        let colorKey = NSAttributedString.Key(kCTForegroundColorAttributeName as String)
        for (index, entry) in entries.enumerated() {
            let label = NSAttributedString(string: entry.label, attributes: [
                .font: labelFont, .paragraphStyle: paragraph, .foregroundColor: textColor.withAlphaComponent(0.5),
                colorKey: textColor.withAlphaComponent(0.5).cgColor,
            ])
            text.append(label)
            let start = text.length
            let color = HighlightColors.color(entry.color)
            let ink = entry.style == .textColor ? color : textColor
            text.append(NSAttributedString(string: entry.body, attributes: [
                .font: font, .paragraphStyle: paragraph, .foregroundColor: ink, colorKey: ink.cgColor,
            ]))
            let range = NSRange(location: start, length: text.length - start)
            highlights.append(PageHighlight(range: range,
                                            color: color.withAlphaComponent(entry.style == .marker ? 0.35 : (entry.style == .textColor ? 1 : 0.9)),
                                            underline: entry.style == .underline, style: entry.style))
            if index < entries.count - 1 {
                text.append(NSAttributedString(string: "\n", attributes: [.font: font, .paragraphStyle: paragraph]))
            }
        }
        return (text, highlights)
    }
}
