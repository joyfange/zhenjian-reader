import UIKit
import UniformTypeIdentifiers
import CoreText

/// 系统文件选择器（UIKit）：拷贝模式打开，选中的文件由系统复制到本 App 的临时目录，
/// 不受 iCloud 未下载、安全作用域、SwiftUI 多个弹窗冲突的影响
@MainActor
final class DocumentPicker: NSObject, UIDocumentPickerDelegate {
    static let shared = DocumentPicker()

    private var completion: (([URL]) -> Void)?

    func present(types: [UTType], allowsMultiple: Bool, completion: @escaping ([URL]) -> Void) {
        guard let presenter = Self.topViewController() else { return }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = allowsMultiple
        picker.shouldShowFileExtensions = true
        picker.delegate = self
        self.completion = completion
        presenter.present(picker, animated: true)
    }

    /// 选一个文件夹（不复制，返回带访问权限的地址）
    func presentFolder(completion: @escaping (URL) -> Void) {
        guard let presenter = Self.topViewController() else { return }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = self
        self.completion = { urls in if let first = urls.first { completion(first) } }
        presenter.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let handler = completion
        completion = nil
        handler?(urls)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        completion = nil
    }

    static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        let window = scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }
}

/// 导入的字体：保存在 Documents/Fonts，启动时注册
struct ImportedFont: Identifiable, Hashable {
    let postScriptName: String
    let displayName: String
    let fileName: String
    var id: String { postScriptName }
}

enum FontStore {
    static var directory: URL {
        let url = URL.documentsDirectory.appending(path: "Fonts", directoryHint: .isDirectory)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    static let fontTypes: [UTType] = {
        var types: [UTType] = [.font]
        for ext in ["ttf", "otf", "ttc"] {
            if let type = UTType(filenameExtension: ext), !types.contains(type) { types.append(type) }
        }
        return types
    }()

    /// 启动时注册全部已导入字体
    static func registerAll() {
        for url in fontFiles() { register(url) }
    }

    static func fontFiles() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { ["ttf", "otf", "ttc"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func list() -> [ImportedFont] {
        fontFiles().flatMap { url -> [ImportedFont] in
            descriptors(at: url).compactMap { descriptor in
                guard let name = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String else { return nil }
                let display = (CTFontDescriptorCopyAttribute(descriptor, kCTFontDisplayNameAttribute) as? String) ?? name
                return ImportedFont(postScriptName: name, displayName: display, fileName: url.lastPathComponent)
            }
        }
    }

    /// 导入字体文件，返回其中第一款字体
    static func importFont(from source: URL) throws -> ImportedFont? {
        let target = directory.appending(path: source.lastPathComponent)
        if FileManager.default.fileExists(atPath: target.path) {
            unregister(target)
            try FileManager.default.removeItem(at: target)
        }
        try FileManager.default.copyItem(at: source, to: target)
        guard !descriptors(at: target).isEmpty else {
            try? FileManager.default.removeItem(at: target)
            return nil
        }
        register(target)
        return list().first { $0.fileName == target.lastPathComponent }
    }

    static func delete(_ font: ImportedFont) {
        let url = directory.appending(path: font.fileName)
        unregister(url)
        try? FileManager.default.removeItem(at: url)
    }

    private static func descriptors(at url: URL) -> [CTFontDescriptor] {
        (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor]) ?? []
    }

    private static func register(_ url: URL) {
        var error: Unmanaged<CFError>?
        _ = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
    }

    private static func unregister(_ url: URL) {
        var error: Unmanaged<CFError>?
        _ = CTFontManagerUnregisterFontsForURL(url as CFURL, .process, &error)
    }
}
