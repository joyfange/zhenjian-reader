import UIKit
import Vision

/// 想法里的图片：存在 Documents/NoteImages/<划线 id>/ 下（不进数据库，旧数据不受影响；整个 Documents 会进备份）
enum NoteAttachments {
    /// 每条想法最多几张图
    static let limit = 9

    private static var root: URL { URL.documentsDirectory.appending(path: "NoteImages", directoryHint: .isDirectory) }

    static func directory(for id: UUID) -> URL {
        root.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    /// 这条想法的图片，按加入的先后
    static func images(for id: UUID) -> [URL] {
        let folder = directory(for: id)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
        return names.filter { $0.hasSuffix(".jpg") || $0.hasSuffix(".png") }.sorted().map { folder.appending(path: $0) }
    }

    static func count(for id: UUID) -> Int { images(for: id).count }

    /// 加一张图：长边缩到 1600 像素，存成 JPEG。返回存好的文件
    @discardableResult
    static func add(_ data: Data, to id: UUID) -> URL? {
        guard images(for: id).count < limit, let image = UIImage(data: data) else { return nil }
        let maxSide: CGFloat = 1600
        let pixelWidth = image.size.width * image.scale
        let pixelHeight = image.size.height * image.scale
        let scale = min(1, maxSide / max(pixelWidth, pixelHeight, 1))
        let target = CGSize(width: max(1, (pixelWidth * scale).rounded()), height: max(1, (pixelHeight * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            UIColor.white.setFill()
            UIRectFill(CGRect(origin: .zero, size: target))
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        guard let jpeg = resized.jpegData(compressionQuality: 0.82) else { return nil }
        let folder = directory(for: id)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // 文件名按时间排序，列表顺序就是加入顺序
            let name = String(format: "%013.0f", Date().timeIntervalSince1970 * 1000) + "-" + String(UUID().uuidString.prefix(4)) + ".jpg"
            let url = folder.appending(path: name)
            try jpeg.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    static func removeAll(for id: UUID) {
        try? FileManager.default.removeItem(at: directory(for: id))
    }

    /// 合并划线时把图片带到留下的那条
    static func move(from source: UUID, to target: UUID) {
        guard source != target else { return }
        let files = images(for: source)
        guard !files.isEmpty else { return }
        let folder = directory(for: target)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in files {
            var destination = folder.appending(path: file.lastPathComponent)
            if FileManager.default.fileExists(atPath: destination.path) {
                destination = folder.appending(path: String(UUID().uuidString.prefix(6)) + "-" + file.lastPathComponent)
            }
            try? FileManager.default.moveItem(at: file, to: destination)
        }
        removeAll(for: source)
    }

    /// 缩略图（列表、气泡用），按文件缓存
    private static let thumbnails: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 60
        return cache
    }()

    static func thumbnail(_ url: URL, side: CGFloat = 160) -> UIImage? {
        let key = (url.path + "|\(side)") as NSString
        if let cached = thumbnails.object(forKey: key) { return cached }
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        let scale = min(1, side * 2 / max(image.size.width, image.size.height, 1))
        let size = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
        let thumb = UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        thumbnails.setObject(thumb, forKey: key)
        return thumb
    }
}

/// 图片笔记识别文字（v0.64.0）：用系统的 Vision 在手机上识别（不联网），简体、繁体中文和英文。
/// 笔记图片存的时候已经按方向画正了（见 NoteAttachments.add），所以按 .up 识别
enum NoteOCR {
    static func recognize(_ urls: [URL]) async -> String {
        await Task.detached(priority: .userInitiated) {
            var parts: [String] = []
            for url in urls {
                guard let image = UIImage(contentsOfFile: url.path), let cgImage = image.cgImage else { continue }
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
                let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
                do {
                    try handler.perform([request])
                } catch {
                    continue
                }
                let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                if !lines.isEmpty { parts.append(lines.joined(separator: "\n")) }
            }
            return parts.joined(separator: "\n\n")
        }.value
    }
}
