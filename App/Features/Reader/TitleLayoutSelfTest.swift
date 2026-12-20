import UIKit
import CoreText

/// 自检：用各个标题预设排一段正文，打印每一行，检查正文段落是否正常（只在带 -zjSelfTest 启动参数时运行）
enum TitleLayoutSelfTest {
    static func run() {
        let settings = ReaderSettings()
        let raw = "分卷阅读2\n分卷阅读2\n动裤，解开松紧带后往下一褪，就露出了纯白色的内裤。他正要往下脱，黄子峰却阻止了他这个动作。\n男人的手沿着内裤的边缘慢慢往下探。"
        var cases: [(String, ReaderTitleStyleConfig?)] = [("off", nil)]
        for preset in ReaderTitlePresets.all {
            var config = ReaderTitleStyleConfig()
            config.advanced = true
            config.presetID = preset.id
            config.light = preset.template
            config.dark = preset.template
            cases.append((preset.id, config))
        }
        for (name, config) in cases {
            let style = settings.layoutStyle(systemDark: false, titleStyle: config)
            let text = ChapterTypesetter.make(title: "第2章 分卷阅读", raw: raw, style: style)
            print("== \(name) length=\(text.length)")
            print("STR:", text.string.replacingOccurrences(of: "\n", with: "⏎").replacingOccurrences(of: "\u{3000}", with: "□"))
            var location = 0
            while location < text.length {
                var range = NSRange()
                let attrs = text.attributes(at: location, effectiveRange: &range)
                let p = attrs[.paragraphStyle] as? NSParagraphStyle
                let sub = (text.string as NSString).substring(with: range).replacingOccurrences(of: "\n", with: "⏎")
                print("  run \(range.location)+\(range.length) align=\(p?.alignment.rawValue ?? -1) after=\(p?.paragraphSpacing ?? -1) keys=\(attrs.keys.map(\.rawValue).sorted().joined(separator: ",")) «\(sub.prefix(12))»")
                location = NSMaxRange(range)
            }
            let framesetter = CTFramesetterCreateWithAttributedString(text as CFAttributedString)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0),
                                                 CGPath(rect: CGRect(x: 0, y: 0, width: 340, height: 3000), transform: nil), nil)
            let lines = CTFrameGetLines(frame) as? [CTLine] ?? []
            var origins = [CGPoint](repeating: .zero, count: lines.count)
            CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
            for (index, line) in lines.enumerated() {
                let r = CTLineGetStringRange(line)
                let s = (text.string as NSString).substring(with: NSRange(location: r.location, length: r.length))
                    .replacingOccurrences(of: "\n", with: "⏎").replacingOccurrences(of: "\u{3000}", with: "□")
                let width = CTLineGetTypographicBounds(line, nil, nil, nil)
                print(String(format: "  y=%.1f x=%.1f w=%.1f ", origins[index].y, origins[index].x, width) + s)
            }
        }
        fflush(stdout)
    }
}
