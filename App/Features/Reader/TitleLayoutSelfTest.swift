import UIKit
import CoreText

/// 自检（只在带 -zjSelfTest 启动参数时运行）：EPUB 标题替换后的排版
enum TitleLayoutSelfTest {
    static var log = ""
    static func print(_ items: Any...) {
        log += items.map { "\($0)" }.joined(separator: " ") + "\n"
    }

    static func dump(_ text: NSAttributedString, label: String) {
        print("== \(label) len=\(text.length)")
        let framesetter = CTFramesetterCreateWithAttributedString(text as CFAttributedString)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0),
                                             CGPath(rect: CGRect(x: 0, y: 0, width: 345, height: 3000), transform: nil), nil)
        let lines = CTFrameGetLines(frame) as? [CTLine] ?? []
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        for (index, line) in lines.enumerated().prefix(8) {
            let r = CTLineGetStringRange(line)
            let s = (text.string as NSString).substring(with: NSRange(location: r.location, length: min(r.length, 14)))
                .replacingOccurrences(of: "\n", with: "⏎").replacingOccurrences(of: "\u{3000}", with: "□")
            let p = text.attribute(.paragraphStyle, at: r.location, effectiveRange: nil) as? NSParagraphStyle
            let lastP = text.attribute(.paragraphStyle, at: r.location + max(0, r.length - 1), effectiveRange: nil) as? NSParagraphStyle
            print(String(format: "  y=%.1f x=%.1f before=%.0f after=%.0f lastAfter=%.0f lh=%.0f/%.0f ", origins[index].y, origins[index].x,
                         p?.paragraphSpacingBefore ?? -1, p?.paragraphSpacing ?? -1, lastP?.paragraphSpacing ?? -1,
                         p?.minimumLineHeight ?? -1, p?.maximumLineHeight ?? -1) + s)
        }
    }

    static func run() {
        let settings = ReaderSettings()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("selftest", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let pages = [
            "<html><head><style>h2{text-align:center;} p{text-indent:2em;margin:0;}</style></head><body><h2>第二章</h2><p>夜色已深，凉风萧萧。</p><p>刚一出门，只穿着一件T恤的孟宇就被一阵冷风吹得打颤。</p></body></html>",
            "<html><head><style>.title{font-size:1.4em;margin-bottom:2em;} p{margin:0.5em 0;}</style></head><body><div><h3 class=\"title\">第2章 分卷阅读</h3><p>夜色已深，凉风萧萧。</p><p>刚一出门。</p></div></body></html>",
        ]
        for (pageIndex, html) in pages.enumerated() {
            let url = folder.appendingPathComponent("c\(pageIndex).xhtml")
            try? html.data(using: .utf8)?.write(to: url)
            for preset in [ReaderTitlePresets.ink, ReaderTitlePresets.divider, ReaderTitlePresets.diamond] {
                for bottom in [0.0, 60.0] {
                    var config = ReaderTitleStyleConfig()
                    config.advanced = true
                    var template = preset.template
                    template.bottomSpacing = bottom
                    config.light = template
                    config.dark = template
                    let style = settings.layoutStyle(systemDark: false, titleStyle: config)
                    let converted = HTMLAttributedConverter.convert(fileURL: url, style: style, maxImageSize: CGSize(width: 345, height: 600))
                    print("#### page\(pageIndex) \(preset.id) bottom=\(bottom) titleRange=\(String(describing: converted.titleRange)) STR=\(converted.text.string.replacingOccurrences(of: "\n", with: "⏎").prefix(40))")
                    guard let range = converted.titleRange,
                          let result = ReaderTitleRenderer.replaceHeading(in: converted.text, range: range, chapterTitle: "第二章", style: style) else {
                        print("  no replace"); continue
                    }
                    dump(result.text, label: "\(preset.id)-\(bottom)")
                }
            }
        }
        try? log.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("selftest.log"), atomically: true, encoding: .utf8)
    }
}
