import SwiftUI
import UIKit

// 摘抄卡片：选中一段文字生成图片，可保存到相册或分享

struct ExcerptCardRequest: Identifiable {
    let id = UUID()
    let text: String
    let bookTitle: String
    let author: String
    let chapter: String
}

enum ExcerptCardStyle: Int, CaseIterable, Identifiable {
    case paper, plain, night, ink

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .paper: return "暖纸"
        case .plain: return "素白"
        case .night: return "夜读"
        case .ink: return "青墨"
        }
    }

    var background: Color {
        switch self {
        case .paper: return Color(red: 0.96, green: 0.93, blue: 0.86)
        case .plain: return .white
        case .night: return Color(red: 0.11, green: 0.12, blue: 0.14)
        case .ink: return Color(red: 0.86, green: 0.91, blue: 0.89)
        }
    }

    var text: Color {
        switch self {
        case .paper: return Color(red: 0.24, green: 0.2, blue: 0.16)
        case .plain: return Color(red: 0.15, green: 0.15, blue: 0.17)
        case .night: return Color(red: 0.86, green: 0.84, blue: 0.8)
        case .ink: return Color(red: 0.16, green: 0.25, blue: 0.23)
        }
    }

    var accent: Color {
        switch self {
        case .paper: return Color(red: 0.69, green: 0.32, blue: 0.22)
        case .plain: return Color(red: 0.35, green: 0.35, blue: 0.4)
        case .night: return Color(red: 0.85, green: 0.7, blue: 0.45)
        case .ink: return Color(red: 0.24, green: 0.45, blue: 0.4)
        }
    }
}

/// 卡片本身（预览和导出图片用同一个视图）
struct ExcerptCardView: View {
    let request: ExcerptCardRequest
    let style: ExcerptCardStyle
    var serif = true

    private var dateText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy 年 M 月 d 日"
        return formatter.string(from: Date())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("“")
                .font(.system(size: 54, weight: .bold, design: .serif))
                .foregroundStyle(style.accent.opacity(0.5))
                .frame(height: 30, alignment: .top)
            Text(request.text)
                .font(.system(size: 18, weight: .regular, design: serif ? .serif : .default))
                .lineSpacing(9)
                .foregroundStyle(style.text)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Rectangle().fill(style.accent.opacity(0.6)).frame(width: 18, height: 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text("《\(request.bookTitle)》" + (request.author.isEmpty ? "" : "  \(request.author)"))
                        .font(.system(size: 13, weight: .semibold, design: .serif))
                        .foregroundStyle(style.text.opacity(0.85))
                    if !request.chapter.isEmpty {
                        Text(request.chapter).font(.system(size: 11)).foregroundStyle(style.text.opacity(0.5))
                    }
                }
            }
            HStack {
                Text(dateText)
                Spacer()
                Text("摘自 枕简")
            }
            .font(.system(size: 10))
            .foregroundStyle(style.text.opacity(0.4))
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 30)
        .frame(width: 340, alignment: .leading)
        .background(style.background)
    }
}

struct ExcerptCardSheet: View {
    let request: ExcerptCardRequest
    @Environment(\.dismiss) private var dismiss
    @AppStorage("reader.excerptCard.style") private var styleRaw = 0
    @AppStorage("reader.excerptCard.serif") private var serif = true
    @State private var shared: ExportedFile?
    @State private var message: String?

    private var style: ExcerptCardStyle { ExcerptCardStyle(rawValue: styleRaw) ?? .paper }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    ExcerptCardView(request: request, style: style, serif: serif)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
                        .padding(.top, 8)
                    GlassSegmented(options: ExcerptCardStyle.allCases.map { (value: $0.rawValue, title: $0.title) },
                                   selection: $styleRaw)
                    Toggle("宋体", isOn: $serif)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .glassPanel(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .padding(16)
            }
            .navigationTitle("摘抄卡片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { saveToPhotos() } label: { Label("保存到相册", systemImage: "photo.on.rectangle") }
                        Button { share() } label: { Label("分享", systemImage: "square.and.arrow.up") }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
            }
            .sheet(item: $shared) { file in
                ActivitySheet(items: [file.url]).presentationDetents([.medium, .large])
            }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("好", role: .cancel) {}
            }
        }
    }

    @MainActor
    private func renderImage() -> UIImage? {
        let renderer = ImageRenderer(content: ExcerptCardView(request: request, style: style, serif: serif))
        renderer.scale = 3
        return renderer.uiImage
    }

    private func saveToPhotos() {
        guard let image = renderImage() else { return }
        UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
        message = "已保存到相册"
    }

    private func share() {
        guard let image = renderImage(), let data = image.pngData() else { return }
        let url = FileManager.default.temporaryDirectory.appending(path: "摘抄卡片.png")
        try? data.write(to: url, options: .atomic)
        shared = ExportedFile(url: url)
    }
}
