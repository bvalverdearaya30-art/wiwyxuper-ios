import Foundation
import CommonCrypto
import Security

final class NotyitanResolver {
    struct SessionState {
        var sn = ""
        var snToken = ""
        var userId = ""
        var userToken = ""
        var ready = false
    }

    struct StreamResult {
        var url = ""
        var headers: [String: String] = [:]
    }

    private let keyHex = "e7af1ed7de1ffddd7bd3fe37ebdffde9ef3fe1ae39edfeb8"
    private let hosts = ["osuhk.m3x8o50te.com", "oogoy.f30c96w8.com"]
    private let portalCode = "masnew"
    private let appId = "com.android.msandroid"
    private let apkVersion = "49902"
    private let spkgVer = "2025-08-07 05:40:11_36_16_"
    private let apkVerHeader = "43404"
    private let userAgent = "okhttp/3.12.12"
    private let snSalt = "ntFT65w6itH!lHCPw7D=@qnsFC5adD28"
    private let cdnUserAgent = "Ranger/4.9.4-17294ac0"
    private let signSalt: [UInt8] = [
        115, 97, 108, 116, 51, 51, 51, 51, 61, 52, 152, 13, 10, 21, 50, 201, 195, 130, 23, 8, 192
    ]
    private let liveK: [UInt32] = [
        3614090360, 3905402710, 606105819, 3250441966, 4118548399, 1200080426, 2821735955, 4249261313,
        1770035416, 2336552879, 4294925233, 2304563134, 1804603682, 4254626195, 2792965006, 1236535329,
        4129170786, 3225465664, 643717713, 3921069994, 3593408605, 38016083, 3634488961, 3889429448,
        568446438, 3275163606, 4107603335, 1163531501, 2850285829, 4243563512, 1735328473, 2368359562,
        4294588738, 2272392833, 1839030562, 4259657740, 2763975236, 1272893353, 4139469664, 3200236656,
        681279174, 3936430074, 3564056709, 76029189, 3654602809, 3871185381, 530742520, 3299628645,
        4096336452, 1126891415, 2878612391, 4237533241, 1700485571, 2399980690, 4293706877, 2240044497,
        1873313359, 4264355552, 2734768916, 1309151649, 4149444226, 3174756917, 765973179, 3951481745
    ]
    private let liveS: [Int] = [
        7,12,17,22, 7,12,17,22, 7,12,17,22, 7,12,17,22,
        5,9,14,20, 5,9,14,20, 5,9,14,20, 5,9,14,20,
        4,11,16,23, 4,11,16,23, 4,11,16,23, 4,11,16,23,
        6,10,15,21, 6,10,15,21, 6,10,15,21, 6,10,15,21
    ]
    private let liveG: [Int]

    private let lock = NSLock()
    private let session: URLSession
    private var state: SessionState?
    private var lastCall = Date.distantPast

    init() {
        let round1 = [10, 11, 12, 13, 14, 15, 6, 7, 8, 9, 0, 1, 2, 3, 4, 5]
        var g = [Int](repeating: 0, count: 64)
        for i in 0..<64 {
            if i < 16 { g[i] = round1[i] }
            else if i < 32 { g[i] = (5 * i + 1) % 16 }
            else if i < 48 { g[i] = (3 * i + 5) % 16 }
            else { g[i] = (7 * i) % 16 }
        }
        liveG = g
        session = URLSession(configuration: .ephemeral, delegate: TrustAllSessionDelegate(), delegateQueue: nil)
    }

    // MARK: - sesion

    func ensureSession() throws -> SessionState {
        lock.lock()
        defer { lock.unlock() }
        if let s = state, s.ready { return s }

        var snBody = fingerprintFields()
        var deviceForSn = deviceFields()
        deviceForSn["sn"] = ""
        merge(&snBody, deviceForSn, skipExisting: false)

        throttle()
        let snResp = try portalPost("v3/snToken", snBody)
        let snToken = Self.stringValue(snResp["snToken"])
        guard !snToken.isEmpty else {
            throw NSError(domain: "Notyitan", code: 2, userInfo: [NSLocalizedDescriptionKey: "El portal no devolvió snToken"])
        }
        var sn = Self.stringValue(snResp["sn"])
        if sn.isEmpty { sn = md5Hex(snToken + snSalt) }

        let activeFields: [String: Any] = [
            "snToken": snToken,
            "authVersion": "",
            "authCode": "",
            "preCode": "",
            "macAddr": "02:00:00:00:00:00",
            "reserve1": "",
            "openNum": 4,
            "channel": "default",
            "matadata": "",
            "signdata": ""
        ]
        var provisional = SessionState()
        provisional.sn = sn.lowercased()
        provisional.snToken = snToken
        let activeResp = try call("v8/active", fields: activeFields, baseFields: false, sessionState: provisional)
        let userId = Self.stringValue(activeResp["userId"])
        let userToken = Self.stringValue(activeResp["userToken"])
        guard !userId.isEmpty, !userToken.isEmpty else {
            throw NSError(domain: "Notyitan", code: 3, userInfo: [NSLocalizedDescriptionKey: "El portal no activó el dispositivo"])
        }

        let final = SessionState(sn: provisional.sn, snToken: snToken, userId: userId, userToken: userToken, ready: true)
        state = final
        return final
    }

    func warmup() {
        DispatchQueue.global(qos: .utility).async {
            _ = try? self.ensureSession()
        }
    }

    // MARK: - resolucion de vivo

    func resolve(channelCode: String) throws -> StreamResult {
        let sess = try ensureSession()
        let playFields: [String: Any] = [
            "channelCode": channelCode,
            "columnId": 0,
            "type": "1"
        ]
        let play = try call("v4/startPlayLive", fields: playFields, baseFields: true, sessionState: sess)

        var playCode = ""
        var license = ""
        if let addresses = play["liveAddressList"] as? [[String: Any]] {
            for address in addresses {
                let pc = Self.stringValue(address["playCode"])
                let lic = Self.stringValue(address["license"])
                if !pc.isEmpty && !lic.isEmpty {
                    playCode = pc
                    license = lic
                    break
                }
            }
        }
        guard !playCode.isEmpty && !license.isEmpty else {
            throw NSError(domain: "Notyitan", code: 4, userInfo: [NSLocalizedDescriptionKey: "El portal no devolvió licencia para el canal"])
        }

        let slb = try call("v14/getSlbInfo", fields: slbBean(channelCode), baseFields: true, sessionState: sess)
        var authBase = ""
        var cflHost = ""
        if let cdns = slb["cdn_list"] as? [[String: Any]] {
            for cdn in cdns {
                let tag = Self.stringValue(cdn["tag"])
                if tag.lowercased() != "live" { continue }
                if let urls = cdn["url_list"] as? [[String: Any]] {
                    for entry in urls {
                        let url = Self.stringValue(entry["url"])
                        if url.isEmpty { continue }
                        let signType = Self.stringValue(entry["sign_type"])
                        if signType.lowercased() != "cfl" && url.lowercased().contains("sign_type=cfl") == false { continue }
                        authBase = url
                        cflHost = bareHost(Self.stringValue(cdn["main_addr"]))
                        break
                    }
                }
                if !authBase.isEmpty { break }
            }
        }
        guard !authBase.isEmpty && !cflHost.isEmpty else {
            throw NSError(domain: "Notyitan", code: 5, userInfo: [NSLocalizedDescriptionKey: "El portal no expuso CDN de vivo"])
        }

        let token = Self.token(from: authBase)
        let start = Int64(Date().timeIntervalSince1970 * 1000)
        let sign = signO3(token: token, startMoment: start)

        var result = StreamResult()
        result.url = "http://\(cflHost)/live/\(playCode).m3u8"
        result.headers = [
            "Content-Auth": "\(authBase)&sign2_method=sign_o3&instance=0&start_moment=\(start)&sign2=\(sign)",
            "Content-License": license,
            "User-Agent": cdnUserAgent,
            "App": appId,
            "App-Version": apkVersion,
            "X-Buffer": "0"
        ]
        return result
    }

    // MARK: - portal

    private func call(_ method: String, fields: [String: Any], baseFields: Bool, sessionState: SessionState) throws -> [String: Any] {
        throttle()
        var body: [String: Any] = [:]
        if baseFields {
            body["portalCode"] = portalCode
            body["userId"] = sessionState.userId
            body["userToken"] = sessionState.userToken
        }
        merge(&body, fields, skipExisting: false)
        var device = deviceFields()
        device["sn"] = sessionState.sn
        merge(&body, device, skipExisting: true)
        return try portalPost(method, body)
    }

    private func portalPost(_ method: String, _ body: [String: Any]) throws -> [String: Any] {
        let jsonData = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        let json = String(data: jsonData, encoding: .utf8) ?? ""
        let encrypted = try encryptBody(json)
        var lastError: Error?

        for host in hosts {
            do {
                guard let url = URL(string: "https://\(host)/api/portalCore/\(method)") else { continue }
                var request = URLRequest(url: url, timeoutInterval: 25)
                request.httpMethod = "POST"
                request.setValue(appId, forHTTPHeaderField: "apk")
                request.setValue(apkVerHeader, forHTTPHeaderField: "apkVer")
                request.setValue(spkgVer, forHTTPHeaderField: "spkgVer")
                request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
                request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
                request.httpBody = Data(encrypted.utf8)

                let (data, response) = try syncData(request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard status >= 200 && status < 300 else {
                    throw NSError(domain: "Notyitan", code: status, userInfo: [NSLocalizedDescriptionKey: "HTTP \(status)"])
                }
                let outer = try JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] ?? [:]
                let code = Self.stringValue(outer["returnCode"])
                if !code.isEmpty && code != "0" {
                    let message = Self.stringValue(outer["errorMessage"])
                    throw NSError(domain: "Notyitan", code: 6, userInfo: [NSLocalizedDescriptionKey: "\(method) -> \(code) \(message)"])
                }
                if let encryptedData = outer["data"] as? String {
                    let plain = try decryptData(encryptedData)
                    let inner = try JSONSerialization.jsonObject(with: Data(plain.utf8), options: []) as? [String: Any] ?? [:]
                    return inner
                }
                if let object = outer["data"] as? [String: Any] { return object }
                return outer
            } catch {
                lastError = error
            }
        }
        throw lastError ?? NSError(domain: "Notyitan", code: 7, userInfo: [NSLocalizedDescriptionKey: "No se pudo consultar \(method)"])
    }

    private func syncData(_ request: URLRequest) throws -> (Data, URLResponse) {
        let semaphore = DispatchSemaphore(value: 0)
        var responseData: Data?
        var response: URLResponse?
        var responseError: Error?
        let task = session.dataTask(with: request) { data, resp, error in
            responseData = data
            response = resp
            responseError = error
            semaphore.signal()
        }
        task.resume()
        semaphore.wait()
        if let error = responseError { throw error }
        guard let data = responseData, let resp = response else {
            throw NSError(domain: "Notyitan", code: 8, userInfo: [NSLocalizedDescriptionKey: "Respuesta vacía"])
        }
        return (data, resp)
    }

    private func throttle() {
        let wait = 0.45 - Date().timeIntervalSince(lastCall)
        if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        lastCall = Date()
    }

    private func slbBean(_ code: String) -> [String: Any] {
        return [
            "hasPay": "0",
            "userIdentity": "1",
            "type": "merge",
            "appVer": apkVersion,
            "lang": "es",
            "encMediaSupported": 1,
            "liveCodeList": [code],
            "appParams": "",
            "reserve1": "02:00:00:00:00:00",
            "pipFlag": "0"
        ]
    }

    private func deviceFields() -> [String: Any] {
        return [
            "loginType": "2",
            "appLanguage": "en",
            "hardwareInfo": "ranchu",
            "model": "sdk_gphone64_arm64",
            "product": "sdk_gphone64_arm64",
            "cpu": "arm64-v8a",
            "B29": "",
            "reserve1": "",
            "deviceToken": "",
            "drmId": "",
            "sdkVer": 36,
            "apkVersion": apkVersion,
            "sysVersion": spkgVer,
            "appId": appId
        ]
    }

    private func fingerprintFields() -> [String: Any] {
        return [
            "board": "goldfish_arm64",
            "brand": "google",
            "cpuAbi": "arm64-v8a",
            "device": "emu64a",
            "diskInfo": "8GB",
            "display": "sdk_gphone64_arm64",
            "fingerprint": "google/sdk_gphone64_arm64/emu64a:14/UE1A.230829.036/11228894:user/release-keys",
            "hardware": "ranchu",
            "host": "abfarm",
            "manufacturer": "Google",
            "ramSize": "4GB",
            "romSize": "8GB",
            "tags": "release-keys",
            "verId": "",
            "androidId": randomHex(8),
            "cpuId": randomHex(8),
            "serialNumber": randomHex(8),
            "etheMac": mac(from: randomHex(6)),
            "gatewayMac": mac(from: randomHex(6)),
            "wifiMac": mac(from: randomHex(6))
        ]
    }

    private func merge(_ target: inout [String: Any], _ source: [String: Any], skipExisting: Bool) {
        for (key, value) in source {
            if skipExisting && target[key] != nil { continue }
            target[key] = value
        }
    }

    // MARK: - crypto

    private func encryptBody(_ json: String) throws -> String {
        let cipher = try crypt(CCOperation(kCCEncrypt), Data(json.utf8))
        return Self.bytesToHex(Array(cipher.base64EncodedString().utf8))
    }

    private func decryptData(_ hex: String) throws -> String {
        let ascii = Self.hexToBytes(hex)
        guard let base64 = String(bytes: ascii, encoding: .ascii),
              let cipher = Data(base64Encoded: base64) else {
            throw NSError(domain: "Notyitan", code: 9, userInfo: [NSLocalizedDescriptionKey: "Datos cifrados inválidos"])
        }
        let plain = try crypt(CCOperation(kCCDecrypt), cipher)
        return String(data: plain, encoding: .utf8) ?? ""
    }

    private func crypt(_ operation: CCOperation, _ input: Data) throws -> Data {
        let key = Self.hexToBytes(keyHex)
        var output = [UInt8](repeating: 0, count: input.count + 16)
        let outputCount = output.count
        var outputLength = 0
        let status = key.withUnsafeBytes { keyPtr in
            input.withUnsafeBytes { inputPtr in
                output.withUnsafeMutableBytes { outputPtr in
                    CCCrypt(operation,
                            CCAlgorithm(kCCAlgorithm3DES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyPtr.baseAddress, key.count,
                            nil,
                            inputPtr.baseAddress, input.count,
                            outputPtr.baseAddress, outputCount,
                            &outputLength)
                }
            }
        }
        guard status == kCCSuccess else {
            throw NSError(domain: "Notyitan", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "3DES falló"])
        }
        return Data(output.prefix(outputLength))
    }

    private func md5Hex(_ text: String) -> String {
        let data = Data(text.utf8)
        var digest = [UInt8](repeating: 0, count: Int(CC_MD5_DIGEST_LENGTH))
        data.withUnsafeBytes { CC_MD5($0.baseAddress, CC_LONG(data.count), &digest) }
        return Self.bytesToHex(digest)
    }

    private func signO3(token: String, startMoment: Int64) -> String {
        let message = "token=\(token)&sign2_method=sign_o3&instance=0&start_moment=\(startMoment)"
        var bytes = Array(message.utf8)
        bytes.append(contentsOf: signSalt)
        return liveDigestHex(Data(bytes))
    }

    private func liveDigestHex(_ input: Data) -> String {
        var bytes = Array(input)
        let length = bytes.count
        let pad = (56 - (length + 1) % 64 + 64) % 64
        bytes.append(0x80)
        bytes.append(contentsOf: [UInt8](repeating: 0, count: pad))
        let bits = UInt64(length) * 8
        for i in 0..<8 { bytes.append(UInt8((bits >> UInt64(8 * i)) & 0xff)) }

        var state: [UInt32] = [0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476]
        var offset = 0
        while offset < bytes.count {
            liveCompress(&state, bytes, offset)
            offset += 64
        }
        var out = ""
        for word in state {
            for j in 0..<4 { out += String(format: "%02x", (word >> UInt32(8 * j)) & 0xff) }
        }
        return out
    }

    private func liveCompress(_ state: inout [UInt32], _ block: [UInt8], _ offset: Int) {
        var m = [UInt32](repeating: 0, count: 16)
        for i in 0..<16 {
            let at = offset + 4 * i
            m[i] = UInt32(block[at]) | (UInt32(block[at + 1]) << 8) | (UInt32(block[at + 2]) << 16) | (UInt32(block[at + 3]) << 24)
        }
        var a = state[0], b = state[1], c = state[2], d = state[3]
        for i in 0..<64 {
            let f: UInt32
            if i < 16 { f = (b & c) | (~b & d) }
            else if i < 32 { f = (d & b) | (~d & c) }
            else if i < 48 { f = b ^ c ^ d }
            else { f = c ^ (b | ~d) }
            let sum = f &+ a &+ liveK[i] &+ m[liveG[i]]
            a = d
            d = c
            c = b
            b = b &+ rotateLeft(sum, liveS[i])
        }
        state[0] = state[0] &+ a
        state[1] = state[1] &+ b
        state[2] = state[2] &+ c
        state[3] = state[3] &+ d
    }

    private func rotateLeft(_ value: UInt32, _ count: Int) -> UInt32 {
        return (value << UInt32(count)) | (value >> UInt32(32 - count))
    }

    private func randomHex(_ count: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return Self.bytesToHex(bytes)
    }

    private func mac(from hex: String) -> String {
        var parts: [String] = []
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let end = hex.index(idx, offsetBy: 2, limitedBy: hex.endIndex) ?? hex.endIndex
            parts.append(String(hex[idx..<end]))
            idx = end
        }
        return parts.joined(separator: ":")
    }

    private func bareHost(_ value: String) -> String {
        var s = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased().hasPrefix("https://") { s = String(s.dropFirst(8)) }
        else if s.lowercased().hasPrefix("http://") { s = String(s.dropFirst(7)) }
        if let slash = s.firstIndex(of: "/") { s = String(s[..<slash]) }
        return s
    }

    static func token(from text: String) -> String {
        let regex = try? NSRegularExpression(pattern: "token=([0-9a-fA-F]{32})")
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        if let match = regex?.firstMatch(in: text, options: [], range: range) {
            return ns.substring(with: match.range(at: 1))
        }
        return ""
    }

    static func stringValue(_ value: Any?) -> String {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return ""
    }

    static func hexToBytes(_ hex: String) -> [UInt8] {
        var bytes: [UInt8] = []
        var i = hex.startIndex
        while i < hex.endIndex {
            let end = hex.index(i, offsetBy: 2, limitedBy: hex.endIndex) ?? hex.endIndex
            let piece = String(hex[i..<end])
            bytes.append(UInt8(piece, radix: 16) ?? 0)
            i = end
        }
        return bytes
    }

    static func bytesToHex(_ bytes: [UInt8]) -> String {
        var out = ""
        for b in bytes { out += String(format: "%02x", b) }
        return out
    }
}

final class TrustAllSessionDelegate: NSObject, URLSessionDelegate {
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
}
