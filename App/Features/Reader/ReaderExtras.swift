import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - 点击区域（九宫格）

enum TapZoneAction: Int, CaseIterable, Codable {
    case none, previous, next, menu, bookmark, readAloud

    var title: String {
        switch self {
        case .none: return "无动作"
        case .previous: return "上一页"
        case .next: return "下一页"
        case .menu: return "呼出菜单"
        case .bookmark: return "加 / 删书签"
        case .readAloud: return "朗读 / 暂停"
        }
    }

    var icon: String {
        switch self {
        case .none: return "circle.dashed"
        case .previous: return "chevron.left"
        case .next: return "chevron.right"
        case .menu: return "line.3.horizontal"
        case .bookmark: return "bookmark"
        case .readAloud: return "speaker.wave.2"
        }
    }
}

/// 阅读页九宫格点击动作（从左上到右下 9 格）
final class TapZoneStore: ObservableObject {
    static let shared = TapZoneStore()
    private static let key = "reader.tapZones.v1"
    static let defaults: [TapZoneAction] = [.previous, .menu, .next, .previous, .menu, .next, .previous, .menu, .next]

    @Published private(set) var actions: [TapZoneAction]

    private init() {
        if let raw = UserDefaults.standard.array(forKey: Self.key) as? [Int], raw.count == 9 {
            actions = raw.map { TapZoneAction(rawValue: $0) ?? .none }
        } else {
            actions = Self.defaults
        }
    }

    var isDefault: Bool { actions == Self.defaults }

    /// 设一格的动作；九格里至少留一格「呼出菜单」，否则打不开菜单
    @discardableResult
    func set(_ action: TapZoneAction, at index: Int) -> Bool {
        guard actions.indices.contains(index) else { return false }
        var next = actions
        next[index] = action
        guard next.contains(.menu) else { return false }
        actions = next
        save()
        return true
    }

    func reset() {
        actions = Self.defaults
        save()
    }

    /// 点在 (x, y) 处的动作；竖排从右往左读，左右两列对调
    func action(x: CGFloat, y: CGFloat, size: CGSize, vertical: Bool) -> TapZoneAction {
        let width = max(size.width, 1)
        let height = max(size.height, 1)
        var column = x < width * 0.3 ? 0 : (x > width * 0.7 ? 2 : 1)
        let row = y < height / 3 ? 0 : (y > height * 2 / 3 ? 2 : 1)
        if vertical { column = 2 - column }
        return actions[row * 3 + column]
    }

    private func save() {
        UserDefaults.standard.set(actions.map(\.rawValue), forKey: Self.key)
    }
}

struct TapZoneSettingsPage: View {
    @ObservedObject private var store = TapZoneStore.shared
    @State private var warning = false

    var body: some View {
        MinePage(title: "点击区域") {
            MinePageSection(title: "九宫格", footer: "点一格选择它的动作。至少要留一格「呼出菜单」。竖排阅读时左右两列自动对调。") {
                VStack(spacing: 8) {
                    ForEach(0..<3, id: \.self) { row in
                        HStack(spacing: 8) {
                            ForEach(0..<3, id: \.self) { column in
                                cell(row * 3 + column)
                            }
                        }
                    }
                }
                .padding(.vertical, 6)
            }
            MinePageSection(title: nil) {
                Button("恢复默认") { store.reset() }
                    .disabled(store.isDefault)
            }
        }
        .alert("至少保留一格「呼出菜单」", isPresented: $warning) {
            Button("好", role: .cancel) {}
        } message: {
            Text("否则阅读时没法打开菜单。")
        }
    }

    private func cell(_ index: Int) -> some View {
        let current = store.actions[index]
        let items = TapZoneAction.allCases.map { action in
            PopoverMenuItem(title: action.title, icon: action.icon, checked: action == current) {
                if !store.set(action, at: index) { warning = true }
            }
        }
        return PopoverMenu(items: items) {
            VStack(spacing: 6) {
                Image(systemName: current.icon).font(.system(size: 18, weight: .medium))
                Text(current.title).font(.caption).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(current == .none ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
            .frame(maxWidth: .infinity, minHeight: 84)
            .background(Color.accentColor.opacity(current == .none ? 0.04 : 0.1),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}

// MARK: - 屏幕方向

enum ReaderOrientation: Int, CaseIterable {
    case portrait, landscape, auto

    static let key = "reader.orientation"

    var title: String {
        switch self {
        case .portrait: return "竖屏"
        case .landscape: return "横屏"
        case .auto: return "跟随系统旋转"
        }
    }

    var mask: UIInterfaceOrientationMask {
        switch self {
        case .portrait: return .portrait
        case .landscape: return .landscape
        case .auto: return .allButUpsideDown
        }
    }

    static var current: ReaderOrientation {
        ReaderOrientation(rawValue: UserDefaults.standard.integer(forKey: key)) ?? .portrait
    }
}

/// 只有阅读页可以横屏；其他页面保持竖屏（iPad 不限制）
@MainActor
enum OrientationLock {
    static var mask: UIInterfaceOrientationMask = .portrait

    static func apply(_ newMask: UIInterfaceOrientationMask) {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        mask = newMask
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: newMask)) { _ in }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .pad { return .all }
        return MainActor.assumeIsolated { OrientationLock.mask }
    }
}

// MARK: - 查词（系统词典）

struct DictionaryLookup: Identifiable {
    let id = UUID()
    let term: String
}

struct DictionaryView: UIViewControllerRepresentable {
    let term: String

    func makeUIViewController(context: Context) -> UIReferenceLibraryViewController {
        UIReferenceLibraryViewController(term: term)
    }

    func updateUIViewController(_ controller: UIReferenceLibraryViewController, context: Context) {}
}

// MARK: - 导出为 TXT

struct ExportedFile: Identifiable {
    let id = UUID()
    let url: URL
}

enum BookTextExporter {
    /// 整本书导出为纯文本：每章「标题 + 正文」，替换净化和繁简转换按当前设置处理
    @MainActor
    static func export(bookID: UUID, title: String, conversion: ChineseConversion) async -> URL? {
        let processor = ReplaceRuleStore.shared.processor(bookTitle: title, conversion: conversion)
        return await Task.detached(priority: .userInitiated) { () -> URL? in
            let chapters = BookStorage.loadChapters(for: bookID)
            guard !chapters.isEmpty else { return nil }
            let rich = chapters.contains { $0.href != nil }
            let source = (rich ? "" : BookStorage.loadText(for: bookID)) as NSString
            let root = BookStorage.contentDirectory(for: bookID)
            let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}\u{00A0}"))
            var output = ""
            for chapter in chapters {
                let plain = ReaderViewModel.plainText(of: chapter, source: source, root: root, isEPUB: rich)
                var lines = plain.components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: trim) }
                    .filter { !$0.isEmpty }
                let chapterTitle = chapter.title.trimmingCharacters(in: trim)
                if let first = lines.first, first == chapterTitle { lines.removeFirst() }
                var body = lines.map { "\u{3000}\u{3000}" + $0 }.joined(separator: "\n")
                var heading = chapterTitle
                if !processor.isIdentity {
                    body = processor.content(body)
                    heading = processor.title(heading)
                }
                if !heading.isEmpty { output += heading + "\n\n" }
                output += body + "\n\n"
            }
            let safeName = title.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: trim)
            let folder = FileManager.default.temporaryDirectory.appending(path: "export", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appending(path: (safeName.isEmpty ? "书籍" : safeName) + ".txt")
            try? FileManager.default.removeItem(at: url)
            do {
                try output.write(to: url, atomically: true, encoding: .utf8)
                return url
            } catch {
                return nil
            }
        }.value
    }
}

// MARK: - 导入整个文件夹

enum FolderImport {
    static let extensions: Set<String> = ["txt", "epub", "md", "markdown", "cbz", "zip", "mobi", "azw3", "azw", "prc", "pdf"]

    /// 把文件夹里（含子文件夹）的书复制到临时目录，返回副本地址
    static func collectBooks(in folder: URL) -> [URL] {
        let accessing = folder.startAccessingSecurityScopedResource()
        defer { if accessing { folder.stopAccessingSecurityScopedResource() } }
        let staging = FileManager.default.temporaryDirectory.appending(path: "folder-import-\(UUID().uuidString)",
                                                                       directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                                              options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            return []
        }
        var result: [URL] = []
        for case let url as URL in enumerator {
            guard extensions.contains(url.pathExtension.lowercased()),
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let target = staging.appending(path: "\(result.count)-" + url.lastPathComponent)
            if (try? FileManager.default.copyItem(at: url, to: target)) != nil { result.append(target) }
            if result.count >= 300 { break }
        }
        return result
    }
}
