import SwiftUI
import UIKit

enum ReaderTheme: String, CaseIterable, Identifiable, Hashable {
    case paper, white, green, blue, night

    var id: String { rawValue }

    var name: String {
        switch self {
        case .paper: return "羊皮纸"
        case .white: return "纯白"
        case .green: return "护眼绿"
        case .blue: return "淡蓝"
        case .night: return "夜间"
        }
    }

    var background: UIColor {
        switch self {
        case .paper: return UIColor(red: 0.961, green: 0.925, blue: 0.851, alpha: 1)
        case .white: return UIColor(white: 0.99, alpha: 1)
        case .green: return UIColor(red: 0.808, green: 0.906, blue: 0.812, alpha: 1)
        case .blue: return UIColor(red: 0.851, green: 0.902, blue: 0.949, alpha: 1)
        case .night: return UIColor(red: 0.071, green: 0.075, blue: 0.082, alpha: 1)
        }
    }

    var text: UIColor {
        switch self {
        case .paper: return UIColor(red: 0.231, green: 0.188, blue: 0.137, alpha: 1)
        case .white: return UIColor(white: 0.13, alpha: 1)
        case .green: return UIColor(red: 0.141, green: 0.212, blue: 0.145, alpha: 1)
        case .blue: return UIColor(red: 0.133, green: 0.180, blue: 0.239, alpha: 1)
        case .night: return UIColor(red: 0.588, green: 0.584, blue: 0.565, alpha: 1)
        }
    }

    var secondary: UIColor { text.withAlphaComponent(0.5) }
    var isDark: Bool { self == .night }
}

enum PageTurnStyle: String, CaseIterable, Identifiable, Hashable {
    case curl, slide

    var id: String { rawValue }
    var name: String {
        switch self {
        case .curl: return "仿真"
        case .slide: return "平移"
        }
    }
}

enum ReaderFontDesign: String, CaseIterable, Identifiable, Hashable {
    case system, serif, rounded

    var id: String { rawValue }
    var name: String {
        switch self {
        case .system: return "系统"
        case .serif: return "衬线"
        case .rounded: return "圆体"
        }
    }

    var uiDesign: UIFontDescriptor.SystemDesign {
        switch self {
        case .system: return .default
        case .serif: return .serif
        case .rounded: return .rounded
        }
    }
}

/// 影响排版的全部参数；任一变化都会触发重新分页
struct LayoutStyle: Hashable {
    var fontSize: Double
    var lineSpacing: Double
    var paragraphSpacing: Double
    var fontDesign: ReaderFontDesign
    var theme: ReaderTheme

    static let `default` = LayoutStyle(fontSize: 19, lineSpacing: 9, paragraphSpacing: 10, fontDesign: .system, theme: .paper)

    func font(size: Double, weight: UIFont.Weight) -> UIFont {
        let base = UIFont.systemFont(ofSize: CGFloat(size), weight: weight)
        guard let descriptor = base.fontDescriptor.withDesign(fontDesign.uiDesign) else { return base }
        return UIFont(descriptor: descriptor, size: CGFloat(size))
    }
}

final class ReaderSettings: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var fontSize: Double { didSet { defaults.set(fontSize, forKey: Keys.fontSize) } }
    @Published var lineSpacing: Double { didSet { defaults.set(lineSpacing, forKey: Keys.lineSpacing) } }
    @Published var paragraphSpacing: Double { didSet { defaults.set(paragraphSpacing, forKey: Keys.paragraphSpacing) } }
    @Published var margin: Double { didSet { defaults.set(margin, forKey: Keys.margin) } }
    @Published var fontDesign: ReaderFontDesign { didSet { defaults.set(fontDesign.rawValue, forKey: Keys.fontDesign) } }
    @Published var theme: ReaderTheme { didSet { defaults.set(theme.rawValue, forKey: Keys.theme) } }
    @Published var dayTheme: ReaderTheme { didSet { defaults.set(dayTheme.rawValue, forKey: Keys.dayTheme) } }
    @Published var pageTurn: PageTurnStyle { didSet { defaults.set(pageTurn.rawValue, forKey: Keys.pageTurn) } }

    private enum Keys {
        static let fontSize = "reader.fontSize"
        static let lineSpacing = "reader.lineSpacing"
        static let paragraphSpacing = "reader.paragraphSpacing"
        static let margin = "reader.margin"
        static let fontDesign = "reader.fontDesign"
        static let theme = "reader.theme"
        static let dayTheme = "reader.dayTheme"
        static let pageTurn = "reader.pageTurn"
    }

    init() {
        let d = UserDefaults.standard
        _fontSize = Published(initialValue: d.object(forKey: Keys.fontSize) as? Double ?? 19)
        _lineSpacing = Published(initialValue: d.object(forKey: Keys.lineSpacing) as? Double ?? 9)
        _paragraphSpacing = Published(initialValue: d.object(forKey: Keys.paragraphSpacing) as? Double ?? 10)
        _margin = Published(initialValue: d.object(forKey: Keys.margin) as? Double ?? 24)
        _fontDesign = Published(initialValue: ReaderFontDesign(rawValue: d.string(forKey: Keys.fontDesign) ?? "") ?? .system)
        _theme = Published(initialValue: ReaderTheme(rawValue: d.string(forKey: Keys.theme) ?? "") ?? .paper)
        _dayTheme = Published(initialValue: ReaderTheme(rawValue: d.string(forKey: Keys.dayTheme) ?? "") ?? .paper)
        _pageTurn = Published(initialValue: PageTurnStyle(rawValue: d.string(forKey: Keys.pageTurn) ?? "") ?? .curl)
    }

    var layoutStyle: LayoutStyle {
        LayoutStyle(fontSize: fontSize, lineSpacing: lineSpacing, paragraphSpacing: paragraphSpacing,
                    fontDesign: fontDesign, theme: theme)
    }

    func toggleNight() {
        if theme == .night {
            theme = dayTheme == .night ? .paper : dayTheme
        } else {
            dayTheme = theme
            theme = .night
        }
    }
}
