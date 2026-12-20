import Foundation
import CoreText
import AppKit

final class M { let w: CGFloat; let h: CGFloat; init(_ w: CGFloat, _ h: CGFloat) { self.w = w; self.h = h } }
func delegate(_ w: CGFloat, _ h: CGFloat) -> CTRunDelegate? {
    var cb = CTRunDelegateCallbacks(version: CFIndex(kCTRunDelegateVersion1),
        dealloc: { Unmanaged<M>.fromOpaque($0).release() },
        getAscent: { Unmanaged<M>.fromOpaque($0).takeUnretainedValue().h },
        getDescent: { _ in 0 },
        getWidth: { Unmanaged<M>.fromOpaque($0).takeUnretainedValue().w })
    return CTRunDelegateCreate(&cb, Unmanaged.passRetained(M(w, h)).toOpaque())
}
func para(_ a: NSTextAlignment, before: CGFloat = 0, after: CGFloat = 0) -> NSMutableParagraphStyle {
    let p = NSMutableParagraphStyle(); p.alignment = a; p.paragraphSpacingBefore = before; p.paragraphSpacing = after; p.lineBreakMode = .byWordWrapping; return p
}
func build(variant: String) -> NSAttributedString {
    let out = NSMutableAttributedString()
    let font = NSFont.systemFont(ofSize: 19)
    if variant != "plain" {
        let p = para(.center, before: 16, after: 8)
        var attrs: [NSAttributedString.Key: Any] = [.paragraphStyle: p, .font: NSFont.systemFont(ofSize: 2)]
        if variant != "nodelegate" { attrs[NSAttributedString.Key(kCTRunDelegateAttributeName as String)] = delegate(110, 1) }
        out.append(NSAttributedString(string: "\u{FFFC}", attributes: attrs))
        out.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: p, .font: NSFont.systemFont(ofSize: 2)]))
    }
    let tp = para(.center, after: 24)
    out.append(NSAttributedString(string: "分卷阅读\n", attributes: [.font: NSFont.systemFont(ofSize: 25), .paragraphStyle: tp]))
    let bp = para(.justified, after: 10); bp.lineSpacing = 9
    let body = ["分卷阅读2", "分卷阅读2", "动裤，解开松紧带后往下一褪，就露出了纯白色的内裤。他正要往下脱，黄子峰却阻止了他这个动作。"].map { "\u{3000}\u{3000}" + $0 }.joined(separator: "\n")
    out.append(NSAttributedString(string: body, attributes: [.font: font, .paragraphStyle: bp, .kern: 0.0]))
    return out
}
for v in ["plain", "nodelegate", "delegate"] {
    let s = build(variant: v)
    let fs = CTFramesetterCreateWithAttributedString(s as CFAttributedString)
    let frame = CTFramesetterCreateFrame(fs, CFRange(location: 0, length: 0), CGPath(rect: CGRect(x: 0, y: 0, width: 340, height: 2000), transform: nil), nil)
    let lines = CTFrameGetLines(frame) as! [CTLine]
    var origins = [CGPoint](repeating: .zero, count: lines.count)
    CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
    print("== \(v)")
    for (i, l) in lines.enumerated() {
        let r = CTLineGetStringRange(l)
        let text = (s.string as NSString).substring(with: NSRange(location: r.location, length: r.length)).replacingOccurrences(of: "\n", with: "⏎")
        let w = CTLineGetTypographicBounds(l, nil, nil, nil)
        let off = CTLineGetOffsetForStringIndex(l, r.location + min(2, r.length - 1), nil)
        print(String(format: "y=%.1f x=%.1f w=%.1f off2=%.1f", origins[i].y, origins[i].x, w, off), text)
    }
}
