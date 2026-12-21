import SwiftUI

/// 添加书籍（和 主流阅读软件 的「从本地导入」一样）：导入文件 / 网址导入两页
struct AddBookSheet: View {
    /// 选文件：由书架收起这一页后再弹出文件选择器
    let onPickFiles: () -> Void
    /// 导入整个文件夹
    var onPickFolder: () -> Void = {}
    /// 网址导入下载好的文件交给书架导入
    let onImport: ([URL]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var tab = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("方式", selection: $tab) {
                    Text("导入文件").tag(0)
                    Text("网址导入").tag(1)
                }
                .pickerStyle(.segmented)
                .padding()
                if tab == 0 {
                    AddBookFileTab(onPickFiles: onPickFiles, onPickFolder: onPickFolder)
                } else {
                    AddBookURLTab(onImport: onImport)
                }
                Spacer(minLength: 0)
            }
            .navigationTitle("添加书籍")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("取消")
                }
            }
        }
    }
}

private struct AddBookHintCard: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(.tint)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.themed(.subheadline).weight(.semibold))
                Text(detail).font(.themed(.caption)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .glassPanel(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct AddBookFileTab: View {
    let onPickFiles: () -> Void
    let onPickFolder: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                AddBookHintCard(icon: "doc.text",
                                title: "支持格式：TXT / Markdown / EPUB / MOBI / AZW3 / PDF / CBZ",
                                detail: "支持纯文本（.txt / .md）、电子书（.epub）、没有 DRM 的 Kindle 电子书（.mobi / .azw3 / .azw / .prc）、PDF 与本地漫画（.cbz / .zip）。可以一次选多本。")
                Button(action: onPickFiles) {
                    VStack(spacing: 10) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 44))
                            .foregroundStyle(.tint)
                        Text("点击选择书籍文件")
                            .font(.themed(.headline))
                            .foregroundStyle(.tint)
                        Text("从「文件」App、iCloud 云盘、本机储存等选择")
                            .font(.themed(.caption))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(28)
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.4), style: StrokeStyle(lineWidth: 1.5, dash: [6]))
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                Button(action: onPickFolder) {
                    Label("导入整个文件夹", systemImage: "folder")
                        .font(.themed(.subheadline).weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .glassPanel(in: RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: true)
                Text("会导入文件夹和子文件夹里所有支持的书，一次最多 300 本。")
                    .font(.themed(.caption)).foregroundStyle(.secondary)
            }
            .padding()
        }
    }
}

private struct AddBookURLTab: View {
    let onImport: ([URL]) -> Void

    @State private var urlText = ""
    @State private var titleText = ""
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var task: Task<Void, Never>?

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                AddBookHintCard(icon: "globe", title: "网址导入",
                                detail: "输入小说网页或电子书文件的网址。是电子书文件（TXT、EPUB、PDF 等）时直接下载导入；是网页时抓取页面上的文字，存成一本 TXT。建议选用正文是纯文字的网页。")
                VStack(alignment: .leading, spacing: 8) {
                    Label("网址", systemImage: "link").font(.themed(.caption)).foregroundStyle(.secondary)
                    HStack {
                        TextField("https://…", text: $urlText)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if !urlText.isEmpty {
                            Button {
                                urlText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 46)
                    .glassPanel(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 8) {
                    Label("书名（可不填，默认用网页标题）", systemImage: "book").font(.themed(.caption)).foregroundStyle(.secondary)
                    TextField("书名", text: $titleText)
                        .padding(.horizontal, 14)
                        .frame(height: 46)
                        .glassPanel(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                Button {
                    start()
                } label: {
                    HStack(spacing: 8) {
                        if isLoading { ProgressView().tint(.white) }
                        Text(isLoading ? "正在抓取…" : "抓取并导入")
                    }
                    .font(.themed(.headline))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(Capsule().fill(Color.accentColor.opacity(canStart ? 1 : 0.4)))
                }
                .buttonStyle(.plain)
                .disabled(!canStart)
                if let errorText {
                    Text(errorText)
                        .font(.themed(.caption))
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding()
        }
        .interactiveDismissDisabled(isLoading)
        .onDisappear { task?.cancel() }
    }

    private var canStart: Bool {
        !isLoading && !urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func start() {
        var text = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.lowercased().hasPrefix("http://"), !text.lowercased().hasPrefix("https://") { text = "https://" + text }
        guard let url = URL(string: text), url.host != nil else {
            errorText = "网址格式不对"
            return
        }
        errorText = nil
        isLoading = true
        let title = titleText.trimmingCharacters(in: .whitespacesAndNewlines)
        task = Task { @MainActor in
            defer { isLoading = false }
            do {
                let file = try await URLBookFetcher.fetch(url, title: title)
                guard !Task.isCancelled else { return }
                onImport([file])
            } catch is CancellationError {
            } catch {
                errorText = "导入失败：" + error.localizedDescription
            }
        }
    }
}

/// 网址导入：电子书文件直接下载；网页抓文字存成 TXT
enum URLBookFetcher {
    struct FetchError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static let bookExtensions: Set<String> = ["txt", "epub", "pdf", "mobi", "azw3", "azw", "prc", "md", "markdown", "cbz", "zip"]

    static func fetch(_ url: URL, title: String) async throws -> URL {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
                         forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw FetchError(message: "网页返回错误（\(http.statusCode)）")
        }
        guard !data.isEmpty else { throw FetchError(message: "网页没有内容") }
        let mime = (response.mimeType ?? "").lowercased()
        let suggested = response.suggestedFilename ?? url.lastPathComponent
        let ext = (suggested as NSString).pathExtension.lowercased()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        // 电子书文件：原样保存（txt 也走这里，导入时会自动识别编码）
        let isBookFile = (bookExtensions.contains(ext) && !mime.contains("html"))
            || mime.contains("epub") || mime.contains("pdf") || mime.contains("zip") || mime == "text/plain"
        if isBookFile {
            var name = title.isEmpty ? suggested : title + (ext.isEmpty ? ".txt" : "." + ext)
            if (name as NSString).pathExtension.isEmpty { name += ".txt" }
            let file = directory.appendingPathComponent(sanitized(name))
            try data.write(to: file)
            return file
        }

        // 网页：取标题和正文文字
        let html = decode(data, encodingName: response.textEncodingName)
        let pageTitle = firstMatch(#"<title[^>]*>([\s\S]*?)</title>"#, in: html).map(decodeEntities)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let text = plainText(from: html)
        guard text.count >= 30 else { throw FetchError(message: "没有抓到正文文字，这个网页可能需要登录或用脚本加载内容") }
        var name = title.isEmpty ? (pageTitle.isEmpty ? (url.host ?? "网页") : pageTitle) : title
        name = String(name.prefix(60))
        let file = directory.appendingPathComponent(sanitized(name) + ".txt")
        try text.data(using: .utf8)?.write(to: file)
        return file
    }

    private static func sanitized(_ name: String) -> String {
        let cleaned = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>\n\r")).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "网页" : cleaned
    }

    private static func decode(_ data: Data, encodingName: String?) -> String {
        let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let head = String(decoding: data.prefix(4096), as: UTF8.self).lowercased()
        let declared = (encodingName ?? "").lowercased()
        let wantsGB = declared.hasPrefix("gb") || head.contains("charset=gb") || head.contains("charset=\"gb")
        if wantsGB, let text = String(data: data, encoding: gb) { return text }
        if let text = String(data: data, encoding: .utf8) { return text }
        if let text = String(data: data, encoding: gb) { return text }
        return String(decoding: data, as: UTF8.self)
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
              match.numberOfRanges > 1 else { return nil }
        return (text as NSString).substring(with: match.range(at: 1))
    }

    private static func replacing(_ pattern: String, in text: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length),
                                              withTemplate: template)
    }

    static func plainText(from html: String) -> String {
        var text = html
        text = replacing(#"<(script|style|noscript|head|nav|footer|iframe|svg)[^>]*>[\s\S]*?</\1>"#, in: text, with: "")
        text = replacing(#"<!--[\s\S]*?-->"#, in: text, with: "")
        text = replacing(#"<br\s*/?>"#, in: text, with: "\n")
        text = replacing(#"</(p|div|li|h[1-6]|tr|section|article)>"#, in: text, with: "\n")
        text = replacing(#"<[^>]+>"#, in: text, with: "")
        text = decodeEntities(text)
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\u{3000}\u{00A0}"))) }
            .filter { !$0.isEmpty }
        return lines.map { "\u{3000}\u{3000}" + $0 }.joined(separator: "\n")
    }

    static func decodeEntities(_ text: String) -> String {
        var result = text
        for (entity, value) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"),
                                ("&apos;", "'"), ("&hellip;", "…"), ("&mdash;", "—"), ("&ldquo;", "“"), ("&rdquo;", "”"),
                                ("&lsquo;", "‘"), ("&rsquo;", "’"), ("&middot;", "·")] {
            result = result.replacingOccurrences(of: entity, with: value)
        }
        // 数字实体 &#12345; / &#x4e2d;
        if let regex = try? NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]+);") {
            let ns = result as NSString
            var output = ""
            var last = 0
            for match in regex.matches(in: result, range: NSRange(location: 0, length: ns.length)) {
                output += ns.substring(with: NSRange(location: last, length: match.range.location - last))
                let hex = ns.substring(with: match.range(at: 1)) == "x"
                let digits = ns.substring(with: match.range(at: 2))
                if let code = UInt32(digits, radix: hex ? 16 : 10), let scalar = Unicode.Scalar(code) {
                    output.unicodeScalars.append(scalar)
                } else {
                    output += ns.substring(with: match.range)
                }
                last = match.range.location + match.range.length
            }
            output += ns.substring(from: last)
            result = output
        }
        return result.replacingOccurrences(of: "&amp;", with: "&")
    }
}
