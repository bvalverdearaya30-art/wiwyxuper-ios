import Foundation
import Network

final class HLSProxy: NSObject, URLSessionDelegate {
    struct Stream {
        let url: String
        let headers: [String: String]
        let live: Bool
    }

    private var listener: NWListener?
    private var port: UInt16 = 0
    private var counter = 0
    private var streams: [String: Stream] = [:]
    private var manifestCache: [String: (text: String, at: Date)] = [:]
    private var segmentCache: [String: (encoded: String, data: Data, type: String, at: Date)] = [:]
    private var taskHeaders: [Int: [String: String]] = [:]
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "com.wiwyxuper.proxy", attributes: .concurrent)
    private var session: URLSession!
    private var startCompletion: (() -> Void)?
    private var startDone = false

    override init() {
        super.init()
        session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
    }

    func start(_ completion: @escaping () -> Void) {
        lock.lock()
        if listener != nil {
            lock.unlock()
            completion()
            return
        }
        startCompletion = completion
        startDone = false
        lock.unlock()

        do {
            let newListener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: 0)!)
            newListener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection)
            }
            newListener.stateUpdateHandler = { [weak self] state in
                guard let self = self else { return }
                switch state {
                case .ready:
                    self.lock.lock()
                    self.port = newListener.port?.rawValue ?? 0
                    let cb = self.startCompletion
                    let done = self.startDone
                    self.startDone = true
                    self.lock.unlock()
                    if !done { cb?() }
                case .failed, .cancelled:
                    self.lock.lock()
                    self.port = 0
                    let cb = self.startCompletion
                    let done = self.startDone
                    self.startDone = true
                    self.lock.unlock()
                    if !done { cb?() }
                default:
                    break
                }
            }
            lock.lock()
            listener = newListener
            lock.unlock()
            newListener.start(queue: queue)
        } catch {
            lock.lock()
            let cb = startCompletion
            let done = startDone
            startDone = true
            lock.unlock()
            if !done { cb?() }
        }
    }

    func startSync() {
        let semaphore = DispatchSemaphore(value: 0)
        start { semaphore.signal() }
        semaphore.wait()
    }

    func portNumber() -> UInt16 {
        lock.lock()
        let p = port
        lock.unlock()
        return p
    }

    func baseURL() -> String {
        let p = portNumber()
        return p > 0 ? "http://127.0.0.1:\(p)" : ""
    }

    func add(_ url: String, headers: [String: String], live: Bool) -> String {
        lock.lock()
        counter += 1
        let token = "s\(counter)-\(Int(Date().timeIntervalSince1970 * 1000).description)"
        streams[token] = Stream(url: url, headers: headers, live: live)
        lock.unlock()
        return token
    }

    func prefetch(_ token: String) {
        lock.lock()
        let item = streams[token]
        lock.unlock()
        guard let item = item else { return }

        fetch(item.url, headers: item.headers) { [weak self] data, _, error in
            guard let self = self, error == nil, let data = data,
                  let text = String(data: data, encoding: .utf8) else { return }
            let rewritten = self.rewrite(text, base: item.url, token: token)
            self.lock.lock()
            self.manifestCache[token] = (rewritten, Date())
            self.lock.unlock()

            let prefix = "/hls/\(token)/"
            guard let line = rewritten.components(separatedBy: "\n").first(where: { $0.hasPrefix(prefix) }) else { return }
            let encoded = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let target = Self.decode(encoded), target.lowercased().hasPrefix("http") else { return }
            self.fetch(target, headers: item.headers) { data2, response2, _ in
                guard let data2 = data2 else { return }
                let type = (response2?.allHeaderFields as? [String: String])?["Content-Type"] ?? "video/mp2t"
                self.lock.lock()
                self.segmentCache[token] = (encoded, data2, type, Date())
                self.lock.unlock()
            }
        }
    }

    // MARK: - HTTP local

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        var buffer = Data()

        func receiveMore() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
                guard let self = self else { connection.cancel(); return }
                if let chunk = data { buffer.append(chunk) }
                if let end = Self.headerEnd(in: buffer) {
                    let header = buffer.subdata(in: 0..<end)
                    self.process(header, connection: connection)
                    return
                }
                if isComplete || error != nil { connection.cancel(); return }
                receiveMore()
            }
        }
        receiveMore()
    }

    private func process(_ header: Data, connection: NWConnection) {
        let text = String(data: header, encoding: .utf8) ?? ""
        let lines = text.components(separatedBy: "\r\n")
        guard let request = lines.first else {
            respond(connection, status: 400, type: "text/plain", data: Data("bad request".utf8))
            return
        }
        let parts = request.split(separator: " ")
        guard parts.count >= 2 else {
            respond(connection, status: 400, type: "text/plain", data: Data("bad request".utf8))
            return
        }
        let path = String(parts[1])
        let components = path.components(separatedBy: "/")

        if components.count >= 4 && components[1] == "media" {
            serveManifest(connection, token: components[2])
        } else if components.count >= 4 && components[1] == "hls" {
            let encoded = components.dropFirst(3).joined(separator: "/")
            serveSegment(connection, token: components[2], encoded: encoded)
        } else if path == "/ping" {
            respond(connection, status: 200, type: "text/plain", data: Data("ok".utf8))
        } else {
            respond(connection, status: 404, type: "text/plain", data: Data("not found".utf8))
        }
    }

    private func serveManifest(_ connection: NWConnection, token: String) {
        lock.lock()
        let item = streams[token]
        let cached = manifestCache[token]
        lock.unlock()
        guard item != nil else {
            respond(connection, status: 404, type: "text/plain", data: Data("stream no encontrado".utf8))
            return
        }
        if let cached = cached, Date().timeIntervalSince(cached.at) < 15 {
            lock.lock()
            manifestCache.removeValue(forKey: token)
            lock.unlock()
            respond(connection, status: 200, type: "application/vnd.apple.mpegurl; charset=utf-8", data: Data(cached.text.utf8))
            return
        }
        fetch(item!.url, headers: item!.headers) { [weak self] data, _, error in
            guard let self = self else { return }
            if error != nil || data == nil {
                self.respond(connection, status: 502, type: "text/plain", data: Data("upstream no disponible".utf8))
                return
            }
            let text = String(data: data!, encoding: .utf8) ?? ""
            let rewritten = self.rewrite(text, base: item!.url, token: token)
            self.lock.lock()
            self.manifestCache[token] = (rewritten, Date())
            self.lock.unlock()
            self.respond(connection, status: 200, type: "application/vnd.apple.mpegurl; charset=utf-8", data: Data(rewritten.utf8))
        }
    }

    private func serveSegment(_ connection: NWConnection, token: String, encoded: String) {
        lock.lock()
        let item = streams[token]
        let cached = segmentCache[token]
        lock.unlock()
        guard item != nil else {
            respond(connection, status: 404, type: "text/plain", data: Data("stream no encontrado".utf8))
            return
        }
        guard let target = Self.decode(encoded), target.lowercased().hasPrefix("http") else {
            respond(connection, status: 400, type: "text/plain", data: Data("segmento inválido".utf8))
            return
        }
        if let cached = cached, cached.encoded == encoded, Date().timeIntervalSince(cached.at) < 30 {
            lock.lock()
            segmentCache.removeValue(forKey: token)
            lock.unlock()
            respond(connection, status: 200, type: cached.type, data: cached.data)
            return
        }
        fetch(target, headers: item!.headers) { [weak self] data, response, error in
            guard let self = self else { return }
            if error != nil || data == nil {
                self.respond(connection, status: 502, type: "text/plain", data: Data("segmento no disponible".utf8))
                return
            }
            let type = (response?.allHeaderFields as? [String: String])?["Content-Type"] ?? "video/mp2t"
            self.respond(connection, status: response?.statusCode ?? 200, type: type, data: data!)
        }
    }

    private func respond(_ connection: NWConnection, status: Int, type: String, data: Data) {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 400: reason = "Bad Request"
        case 404: reason = "Not Found"
        case 502: reason = "Bad Gateway"
        default: reason = "OK"
        }
        let header = "HTTP/1.1 \(status) \(reason)\r\n" +
            "Content-Type: \(type)\r\n" +
            "Content-Length: \(data.count)\r\n" +
            "Access-Control-Allow-Origin: *\r\n" +
            "Cache-Control: no-store\r\n" +
            "Connection: close\r\n\r\n"
        var output = Data(header.utf8)
        output.append(data)
        connection.send(content: output, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    // MARK: - red y manifiesto

    private func fetch(_ urlString: String,
                       headers: [String: String],
                       completion: @escaping (Data?, HTTPURLResponse?, Error?) -> Void) {
        guard let url = URL(string: urlString) else {
            completion(nil, nil, NSError(domain: "WiwyProxy", code: 1, userInfo: nil))
            return
        }
        var request = URLRequest(url: url, timeoutInterval: 30)
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        if request.value(forHTTPHeaderField: "User-Agent") == nil {
            request.setValue("WiwyXuper/2.0.7 iOS HLS proxy", forHTTPHeaderField: "User-Agent")
        }
        let task = session.dataTask(with: request) { data, response, error in
            completion(data, response as? HTTPURLResponse, error)
        }
        lock.lock()
        taskHeaders[task.taskIdentifier] = headers
        lock.unlock()
        task.resume()
    }

    func urlSession(_ session: URLSession,
                    didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        var redirected = request
        lock.lock()
        let headers = taskHeaders[task.taskIdentifier]
        lock.unlock()
        if let headers = headers {
            for (key, value) in headers { redirected.setValue(value, forHTTPHeaderField: key) }
        }
        completionHandler(redirected)
    }

    private func rewrite(_ text: String, base: String, token: String) -> String {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var out: [String] = []
        for raw in lines {
            var line = raw
            if line.range(of: "#EXT-X-KEY:") != nil || line.range(of: "#EXT-X-MAP:") != nil {
                line = replaceURI(in: line, base: base, token: token)
                out.append(line)
            } else if line.hasPrefix("#") || line.trimmingCharacters(in: .whitespaces).isEmpty {
                out.append(line)
            } else {
                out.append(localURI(base: base, token: token, uri: line))
            }
        }
        return out.joined(separator: "\n") + "\n"
    }

    private func replaceURI(in line: String, base: String, token: String) -> String {
        let pattern = "URI=\"([^\"]+)\""
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, options: [], range: NSRange(location: 0, length: (line as NSString).length)) else {
            return line
        }
        let ns = line as NSString
        let uri = ns.substring(with: match.range(at: 1))
        let local = localURI(base: base, token: token, uri: uri)
        return ns.replacingCharacters(in: match.range(at: 0), with: "URI=\"\(local)\"")
    }

    private func localURI(base: String, token: String, uri: String) -> String {
        let trimmed = uri.trimmingCharacters(in: .whitespacesAndNewlines)
        let absolute = URL(string: trimmed, relativeTo: URL(string: base))?.absoluteString ?? trimmed
        return "/hls/\(token)/\(Self.encode(absolute))"
    }

    static func encode(_ text: String) -> String {
        return Data(text.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decode(_ text: String) -> String? {
        var s = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        guard let data = Data(base64Encoded: s) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func headerEnd(in data: Data) -> Int? {
        let needle = Array("\r\n\r\n".utf8)
        let bytes = Array(data)
        guard bytes.count >= needle.count else { return nil }
        var i = 0
        while i <= bytes.count - needle.count {
            var matched = true
            for j in 0..<needle.count {
                if bytes[i + j] != needle[j] { matched = false; break }
            }
            if matched { return i + needle.count }
            i += 1
        }
        return nil
    }
}
