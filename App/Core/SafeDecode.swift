import Foundation

// MARK: - 读不出来的数据不覆盖（v0.61.1）
//
// 以前替换规则、目录规则、正则高亮、朗读源等读取存档时，只要有一条解不出来（字段改名、手动导入了不完整的规则、
// 写到一半被结束……），整份就当作没有：替换规则会立刻写回内置默认，其余的在下次改动时被默认值覆盖，
// 用户自己的规则全部丢失。现在：
// · 先整份解码；失败时先把原始数据另存到 Documents/规则备份/（文件 App 里能看到），每份每次启动只存一次；
// · 再逐条解码，能读出来的规则留下，读不出来的那几条跳过（原文在备份里）；
// · 调用处不再因为读失败就马上写回默认值。

/// 解不出来的那一项当作 nil，不让整个数组解码失败
struct LenientItem<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

enum SafeDecode {
    private static let lock = NSLock()
    private static var backedUp: Set<String> = []

    /// 整份解码失败时：备份原始数据，再逐条解码（顶层不是数组时返回 nil）
    static func array<T: Decodable>(_ type: T.Type, from data: Data, name: String) -> [T]? {
        if let all = try? JSONDecoder().decode([T].self, from: data) { return all }
        backUp(data, name: name)
        guard let items = try? JSONDecoder().decode([LenientItem<T>].self, from: data) else { return nil }
        return items.compactMap(\.value)
    }

    /// 把读不出来的原始数据存一份（同一份数据每次启动只存一次）
    static func backUp(_ data: Data, name: String) {
        lock.lock()
        let first = backedUp.insert(name).inserted
        lock.unlock()
        guard first, !data.isEmpty else { return }
        let folder = URL.documentsDirectory.appending(path: "规则备份")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let url = folder.appending(path: "\(name)-\(formatter.string(from: Date())).json")
        try? data.write(to: url, options: .atomic)
    }
}
