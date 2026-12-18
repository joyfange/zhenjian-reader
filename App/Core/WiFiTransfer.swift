import Foundation
import Network
import SwiftData

/// 局域网传书：手机开一个小网页服务，电脑浏览器打开地址把书拖进来即可导入
@MainActor
final class WiFiTransferServer: ObservableObject {
    static let shared = WiFiTransferServer()
    static let port: UInt16 = 8848

    @Published private(set) var isRunning = false
    @Published private(set) var address: String?
    @Published private(set) var received: [String] = []
    @Published private(set) var failures: [String] = []

    private var listener: NWListener?
    private var context: ModelContext?
    nonisolated private let queue = DispatchQueue(label: "zhenjian.wifi")

    private init() {}

    func start(context: ModelContext) {
        self.context = context
        guard listener == nil else { return }
        received = []
        failures = []
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            let listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: Self.port)!)
            let queue = self.queue
            let onFile: @Sendable (String, URL) -> Void = { name, file in
                Task { @MainActor in await WiFiTransferServer.shared.importFile(name: name, file: file) }
            }
            listener.newConnectionHandler = { connection in
                HTTPUploadConnection(connection: connection, queue: queue, onFile: onFile).start()
            }
            listener.stateUpdateHandler = { state in
                let running: Bool?
                switch state {
                case .ready: running = true
                case .failed, .cancelled: running = false
                default: running = nil
                }
                guard let running else { return }
                Task { @MainActor in WiFiTransferServer.shared.isRunning = running }
            }
            listener.start(queue: queue)
            self.listener = listener
            address = Self.localIPAddress().map { "http://\($0):\(Self.port)" }
        } catch {
            failures.append("无法启动服务：\(error.localizedDescription)")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
    }

    private func importFile(name: String, file: URL) async {
        guard let context else { return }
        // 保留原文件名（导入时用它识别格式和书名）
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let target = folder.appending(path: name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: file, to: target)
            let prepared = try await BookImporter.prepare(target)
            _ = BookImporter.insert(prepared, into: context)
            try? context.save()
            received.append(name)
        } catch {
            failures.append("\(name)：\(error.localizedDescription)")
        }
        try? FileManager.default.removeItem(at: folder)
    }

    /// Wi-Fi（en0）的 IPv4 地址
    nonisolated static func localIPAddress() -> String? {
        var address: String?
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return nil }
        defer { freeifaddrs(pointer) }
        for item in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = item.pointee
            guard let addr = interface.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: interface.ifa_name)
            guard name == "en0" || (address == nil && name.hasPrefix("en")) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            address = String(cString: host)
            if name == "en0" { break }
        }
        return address
    }
}

/// 一个连接：GET / 返回上传页面；POST /upload?name=文件名 的请求体就是文件内容
private final class HTTPUploadConnection: @unchecked Sendable {
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let onFile: @Sendable (String, URL) -> Void
    private var buffer = Data()
    private var expected = 0
    private var written = 0
    private var fileName = ""
    private var fileURL: URL?
    private var handle: FileHandle?
    private var headerDone = false
    private var retained: HTTPUploadConnection?

    init(connection: NWConnection, queue: DispatchQueue, onFile: @escaping @Sendable (String, URL) -> Void) {
        self.connection = connection
        self.queue = queue
        self.onFile = onFile
    }

    func start() {
        retained = self
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.cleanup()
            default: break
            }
        }
        connection.start(queue: queue)
        receive()
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, complete, error in
            guard let self else { return }
            if let data, !data.isEmpty { self.consume(data) }
            if error != nil || (complete && !self.finished) {
                self.connection.cancel()
            } else if !self.finished {
                self.receive()
            }
        }
    }

    private var finished = false

    private func consume(_ data: Data) {
        if headerDone {
            writeBody(data)
            return
        }
        buffer.append(data)
        guard let range = buffer.range(of: Data("\r\n\r\n".utf8)) else {
            if buffer.count > 64 * 1024 { respond(status: "400 Bad Request", body: "bad request") }
            return
        }
        let header = String(decoding: buffer[..<range.lowerBound], as: UTF8.self)
        let rest = buffer[range.upperBound...]
        buffer = Data()
        headerDone = true
        let lines = header.components(separatedBy: "\r\n")
        let parts = (lines.first ?? "").split(separator: " ")
        let method = parts.first.map(String.init) ?? ""
        let target = parts.count > 1 ? String(parts[1]) : "/"
        var length = 0
        for line in lines.dropFirst() {
            let pair = line.split(separator: ":", maxSplits: 1)
            if pair.count == 2, pair[0].lowercased() == "content-length" {
                length = Int(pair[1].trimmingCharacters(in: .whitespaces)) ?? 0
            }
        }
        if method == "GET" {
            respond(status: "200 OK", body: Self.page, type: "text/html; charset=utf-8")
            return
        }
        guard method == "POST", target.hasPrefix("/upload"), length > 0 else {
            respond(status: "404 Not Found", body: "not found")
            return
        }
        let components = URLComponents(string: "http://localhost" + target)
        let raw = components?.queryItems?.first(where: { $0.name == "name" })?.value ?? "book.txt"
        fileName = Self.sanitize(raw)
        expected = length
        let url = FileManager.default.temporaryDirectory.appending(path: "wifi-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        fileURL = url
        handle = try? FileHandle(forWritingTo: url)
        if handle == nil {
            respond(status: "500 Internal Server Error", body: "cannot write")
            return
        }
        if !rest.isEmpty { writeBody(Data(rest)) }
    }

    private func writeBody(_ data: Data) {
        guard let handle, !finished else { return }
        let needed = expected - written
        let chunk = data.count > needed ? data.prefix(needed) : data
        try? handle.write(contentsOf: chunk)
        written += chunk.count
        if written >= expected {
            try? handle.close()
            self.handle = nil
            if let fileURL { onFile(fileName, fileURL) }
            self.fileURL = nil
            respond(status: "200 OK", body: "{\"ok\":true}", type: "application/json")
        }
    }

    private func respond(status: String, body: String, type: String = "text/plain; charset=utf-8") {
        finished = true
        let bytes = Data(body.utf8)
        var response = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(bytes.count)\r\nConnection: close\r\n\r\n"
        response += ""
        var data = Data(response.utf8)
        data.append(bytes)
        connection.send(content: data, completion: .contentProcessed { [weak self] _ in
            self?.connection.cancel()
        })
    }

    private func cleanup() {
        try? handle?.close()
        handle = nil
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
        fileURL = nil
        retained = nil
    }

    private static func sanitize(_ name: String) -> String {
        let cleaned = (name as NSString).lastPathComponent
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "book.txt" : cleaned
    }

    private static let page = """
    <!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
    <title>枕间阅读 · 传书</title>
    <style>
    body{margin:0;font-family:-apple-system,"PingFang SC","Microsoft YaHei",sans-serif;background:linear-gradient(135deg,#eef2f7,#f7f1ea);min-height:100vh;display:flex;align-items:center;justify-content:center;color:#222}
    .card{width:min(560px,92vw);background:rgba(255,255,255,.72);backdrop-filter:blur(20px);border-radius:28px;padding:36px;box-shadow:0 20px 60px rgba(0,0,0,.08)}
    h1{margin:0 0 6px;font-size:26px}p{color:#666;margin:0 0 24px}
    #drop{border:2px dashed #b8c2cf;border-radius:20px;padding:48px 20px;text-align:center;cursor:pointer;transition:.2s}
    #drop.over{border-color:#3b82f6;background:rgba(59,130,246,.06)}
    ul{list-style:none;padding:0;margin:20px 0 0}li{display:flex;justify-content:space-between;padding:10px 0;border-bottom:1px solid #eee;font-size:14px}
    .ok{color:#16a34a}.err{color:#dc2626}.wait{color:#999}
    </style></head><body><div class="card">
    <h1>枕间阅读 · 传书</h1><p>把书拖到下面，或点击选择文件。支持 TXT、EPUB、MOBI、AZW3、PDF、Markdown、CBZ。传书时请保持手机上的传书页面打开。</p>
    <div id="drop">拖到这里，或点击选择文件<input id="file" type="file" multiple hidden></div><ul id="list"></ul></div>
    <script>
    const drop=document.getElementById('drop'),input=document.getElementById('file'),list=document.getElementById('list');
    drop.onclick=()=>input.click();input.onchange=()=>send([...input.files]);
    drop.ondragover=e=>{e.preventDefault();drop.classList.add('over')};drop.ondragleave=()=>drop.classList.remove('over');
    drop.ondrop=e=>{e.preventDefault();drop.classList.remove('over');send([...e.dataTransfer.files])};
    async function send(files){for(const f of files){const li=document.createElement('li');li.innerHTML='<span></span><span class="wait">等待</span>';li.firstChild.textContent=f.name;list.prepend(li);
    const s=li.lastChild;s.textContent='上传中…';try{const r=await fetch('/upload?name='+encodeURIComponent(f.name),{method:'POST',body:f});
    if(r.ok){s.textContent='已传到手机';s.className='ok'}else{s.textContent='失败';s.className='err'}}catch(e){s.textContent='失败';s.className='err'}}}
    </script></body></html>
    """
}
