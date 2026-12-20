import UIKit
import CoreText

final class M { let w: CGFloat; let h: CGFloat; init(_ w: CGFloat, _ h: CGFloat) { self.w = w; self.h = h } }
func delegate(_ w: CGFloat, _ h: CGFloat) -> CTRunDelegate? {
    var cb = CTRunDelegateCallbacks(version: CFIndex(kCTRunDelegateVersion1),
        dealloc: { Unmanaged<M>.fromOpaque($0).release() },
        getAscent: { Unmanaged<M>.fromOpaque($0).takeUnretainedValue().h },
        getDescent: { _ in 0 },
        getWidth: { Unmanaged<M>.fromOpaque($0).takeUnretainedValue().w })
    return CTRunDelegateCreate(&cb, Unmanaged.passRetained(M(w, h)).toOpaque())
}
let ct = NSAttributedString.Key(kCTForegroundColorAttributeName as String)
let ink = UIColor.darkGray
func para(_ a: NSTextAlignment, before: CGFloat = 0, after: CGFloat = 0) -> NSMutableParagraphStyle {
    let p = NSMutableParagraphStyle(); p.alignment = a; p.paragraphSpacingBefore = before; p.paragraphSpacing = after; p.lineBreakMode = .byWordWrapping; return p
}
func build(_ v: String) -> NSAttributedString {
    let out = NSMutableAttributedString()
    if v.contains("img") {
        let p = para(.center, before: 20, after: 10)
        var a: [NSAttributedString.Key: Any] = [NSAttributedString.Key("ZJReaderImagePath"): "/tmp/x.png", .paragraphStyle: p, .font: UIFont.systemFont(ofSize: 2)]
        a[NSAttributedString.Key(kCTRunDelegateAttributeName as String)] = delegate(110, 9)
        out.append(NSAttributedString(string: "\u{FFFC}", attributes: a))
        out.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: p, .font: UIFont.systemFont(ofSize: 2)]))
    }
    for (t, s, last) in [("分卷阅读", 25.0, false), ("第2章", 14.0, true)] {
        let p = para(.center, after: last ? 26 : 6)
        let a: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: s), .foregroundColor: ink, ct: ink.cgColor, .paragraphStyle: p, .kern: CGFloat(1)]
        out.append(NSAttributedString(string: t, attributes: a)); out.append(NSAttributedString(string: "\n", attributes: a))
    }
    let bp = para(.justified, after: 10); bp.lineSpacing = 9
    let body = ["分卷阅读2", "分卷阅读2", "动裤，解开松紧带后往下一褪，就露出了纯白色的内裤。他正要往下脱，黄子峰却阻止了他这个动作。"].map { "\u{3000}\u{3000}" + $0 }.joined(separator: "\n")
    out.append(NSAttributedString(string: body, attributes: [.font: UIFont.systemFont(ofSize: 19), .paragraphStyle: bp, .foregroundColor: ink, ct: ink.cgColor, .kern: CGFloat(0)]))
    return out
}
for v in ["plain", "img"] {
    let s = build(v)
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
        print(String(format: "y=%.1f x=%.1f w=%.1f", origins[i].y, origins[i].x, w), text)
    }
}
