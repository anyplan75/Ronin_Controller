import CryptoKit
import Darwin
import Foundation
import Security

/// PTZ ONVIF 미디어: 프로필·RTSP·스냅샷 URI. 비밀번호는 열쇠고리에만 둠.
enum OnvifStream {
    struct Found: Identifiable, Equatable, Hashable {
        var host: String
        var endpoint: String
        var id: String { host }
    }

    struct MediaURLs {
        /// GetStreamUri 결과(rtsp://…). 재생기·안드 ExoPlayer용.
        var rtsp: URL?
        /// GetSnapshotUri 결과(http JPEG). iOS 미리보기·Vision 추적에 우선.
        var snapshot: URL?
        var profileToken: String
        var deviceEndpoint: String
    }

    private struct Door {
        var device: URL
        var media: URL
    }

    private struct Reply {
        var ok: Bool
        var text: String
        var wwwAuthenticate: String
    }

    // MARK: - 열쇠고리 (값 비기재)

    private static let secretService = "PTZMobileControl.ptz"

    static func saveCredentials(host: String, user: String, password: String) {
        let account = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !account.isEmpty else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: secretService,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        guard !password.isEmpty || !user.isEmpty else { return }
        let payload = "\(user)\n\(password)"
        var add = query
        add[kSecValueData as String] = Data(payload.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }

    static func loadCredentials(host: String) -> (user: String, password: String) {
        let account = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !account.isEmpty else { return ("", "") }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: secretService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let text = String(data: data, encoding: .utf8) else { return ("", "") }
        let parts = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let user = parts.first.map(String.init) ?? ""
        let password = parts.count > 1 ? String(parts[1]) : ""
        return (user, password)
    }

    // MARK: - 찾기

    static func discover(includeDefault: String = "192.168.10.203") async -> [Found] {
        var hosts = Set(await multicast())
        hosts.formUnion(await sweep())
        if !includeDefault.isEmpty { hosts.insert(includeDefault) }
        var found: [Found] = []
        for host in hosts.sorted() {
            let door = await open(host: host, endpoint: "")
            found.append(Found(host: host, endpoint: door?.device.absoluteString ?? ""))
        }
        return found
    }

    /// ONVIF로 RTSP·스냅샷 주소를 고른다. 실패해도 흔한 RTSP 후보를 붙인다.
    static func resolveMedia(
        host: String,
        endpoint: String = "",
        user: String = "",
        password: String = ""
    ) async -> MediaURLs? {
        let clean = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        var credUser = user
        var credPass = password
        if credUser.isEmpty && credPass.isEmpty {
            let saved = loadCredentials(host: clean)
            credUser = saved.user
            credPass = saved.password
        }
        guard let door = await open(host: clean, endpoint: endpoint, user: credUser, password: credPass) else {
            return MediaURLs(
                rtsp: URL(string: "rtsp://\(clean):554/stream1"),
                snapshot: nil,
                profileToken: "",
                deviceEndpoint: endpoint
            )
        }
        let profilesBody = "<trt:GetProfiles xmlns:trt=\"http://www.onvif.org/ver10/media/wsdl\"/>"
        let profiles = await post(url: door.media, user: credUser, password: credPass, body: profilesBody)
        let token = firstToken(profiles.text) ?? "Profile_1"
        var rtsp: URL?
        var snap: URL?
        if profiles.ok || !credUser.isEmpty {
            let streamBody = """
            <trt:GetStreamUri xmlns:trt="http://www.onvif.org/ver10/media/wsdl"><trt:StreamSetup><tt:Stream xmlns:tt="http://www.onvif.org/ver10/schema">RTP-Unicast</tt:Stream><tt:Transport xmlns:tt="http://www.onvif.org/ver10/schema"><tt:Protocol>RTSP</tt:Protocol></tt:Transport></trt:StreamSetup><trt:ProfileToken>\(xml(token))</trt:ProfileToken></trt:GetStreamUri>
            """
            let stream = await post(url: door.media, user: credUser, password: credPass, body: streamBody)
            rtsp = firstURL(in: stream.text, scheme: "rtsp")
            let snapBody = """
            <trt:GetSnapshotUri xmlns:trt="http://www.onvif.org/ver10/media/wsdl"><trt:ProfileToken>\(xml(token))</trt:ProfileToken></trt:GetSnapshotUri>
            """
            let snapReply = await post(url: door.media, user: credUser, password: credPass, body: snapBody)
            snap = firstURL(in: snapReply.text, scheme: "http") ?? firstURL(in: snapReply.text, scheme: "https")
        }
        if rtsp == nil {
            rtsp = URL(string: "rtsp://\(clean):554/stream1")
        }
        if let raw = rtsp, !credUser.isEmpty, raw.user == nil {
            rtsp = injectCredentials(into: raw, user: credUser, password: credPass)
        }
        return MediaURLs(
            rtsp: rtsp,
            snapshot: snap,
            profileToken: token,
            deviceEndpoint: door.device.absoluteString
        )
    }

    // MARK: - HTTP

    private static func open(host: String, endpoint: String, user: String = "", password: String = "") async -> Door? {
        var candidates: [URL] = []
        if let saved = URL(string: endpoint), !endpoint.isEmpty { candidates.append(saved) }
        candidates.append(contentsOf: [
            URL(string: "http://\(host):2000/onvif/device_service"),
            URL(string: "http://\(host)/onvif/device_service"),
            URL(string: "http://\(host):8080/onvif/device_service"),
        ].compactMap { $0 })
        let body = "<tds:GetCapabilities xmlns:tds=\"http://www.onvif.org/ver10/device/wsdl\"><tds:Category>All</tds:Category></tds:GetCapabilities>"
        var seen = Set<String>()
        for url in candidates {
            let key = url.absoluteString
            if seen.contains(key) { continue }
            seen.insert(key)
            var reply = await post(url: url, user: "", password: "", body: body)
            if !reply.ok, !user.isEmpty {
                reply = await post(url: url, user: user, password: password, body: body)
            }
            guard reply.ok else { continue }
            let media = firstURL(in: reply.text, keys: ["Media"])
                ?? URL(string: "http://\(host):2000/onvif/Media")
            guard let media else { continue }
            return Door(device: url, media: media)
        }
        return nil
    }

    private static func post(url: URL, user: String, password: String, body: String) async -> Reply {
        await send(url: url, user: user, password: password, body: body, authorization: nil, attempt: 0)
    }

    private static func send(
        url: URL,
        user: String,
        password: String,
        body: String,
        authorization: String?,
        attempt: Int
    ) async -> Reply {
        var request = URLRequest(url: url, timeoutInterval: 4)
        request.httpMethod = "POST"
        request.setValue("application/soap+xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        if let authorization { request.setValue(authorization, forHTTPHeaderField: "Authorization") }
        let soapUser = attempt >= 3 ? user : ""
        request.httpBody = Data(envelope(user: soapUser, password: attempt >= 3 ? password : "", body: body).utf8)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let http = response as? HTTPURLResponse
            let code = http?.statusCode ?? 0
            let text = String(data: data, encoding: .utf8) ?? ""
            let challenge = authenticateHeader(http)
            if code == 401, attempt < 3, !user.isEmpty {
                if attempt == 0, let digest = digestHeader(url: url, user: user, password: password, challenge: challenge) {
                    return await send(url: url, user: user, password: password, body: body, authorization: digest, attempt: 1)
                }
                if attempt < 2 {
                    let token = Data("\(user):\(password)".utf8).base64EncodedString()
                    return await send(url: url, user: user, password: password, body: body, authorization: "Basic \(token)", attempt: 2)
                }
                return await send(url: url, user: user, password: password, body: body, authorization: nil, attempt: 3)
            }
            let fault = text.localizedCaseInsensitiveContains("Fault") && code != 200
            let ok = (200..<300).contains(code) && !text.localizedCaseInsensitiveContains("NotAuthorized")
            return Reply(ok: ok && !fault, text: text, wwwAuthenticate: challenge)
        } catch {
            return Reply(ok: false, text: "", wwwAuthenticate: "")
        }
    }

    /// 스냅샷 JPEG 한 장(미리보기·추적). Digest/Basic 재시도.
    static func fetchSnapshotJPEG(url: URL, user: String, password: String) async -> Data? {
        await fetchAuthed(url: url, user: user, password: password, method: "GET", body: nil)
    }

    private static func fetchAuthed(
        url: URL,
        user: String,
        password: String,
        method: String,
        body: Data?,
        authorization: String? = nil,
        attempt: Int = 0
    ) async -> Data? {
        var request = URLRequest(url: url, timeoutInterval: 4)
        request.httpMethod = method
        if let authorization { request.setValue(authorization, forHTTPHeaderField: "Authorization") }
        request.httpBody = body
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let http = response as? HTTPURLResponse
            let code = http?.statusCode ?? 0
            if code == 401, attempt < 2, !user.isEmpty {
                let challenge = authenticateHeader(http)
                if attempt == 0, let digest = digestHeader(
                    url: url, user: user, password: password, challenge: challenge, method: method
                ) {
                    return await fetchAuthed(
                        url: url, user: user, password: password, method: method, body: body,
                        authorization: digest, attempt: 1
                    )
                }
                let token = Data("\(user):\(password)".utf8).base64EncodedString()
                return await fetchAuthed(
                    url: url, user: user, password: password, method: method, body: body,
                    authorization: "Basic \(token)", attempt: 2
                )
            }
            guard (200..<300).contains(code), !data.isEmpty else { return nil }
            return data
        } catch {
            return nil
        }
    }

    // MARK: - 파서·인증

    private static func injectCredentials(into url: URL, user: String, password: String) -> URL? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        parts.user = user
        parts.password = password
        return parts.url
    }

    private static func authenticateHeader(_ http: HTTPURLResponse?) -> String {
        guard let http else { return "" }
        if let multi = http.value(forHTTPHeaderField: "WWW-Authenticate"), !multi.isEmpty {
            return multi
        }
        for (key, value) in http.allHeaderFields {
            if String(describing: key).lowercased() == "www-authenticate" {
                return String(describing: value)
            }
        }
        return ""
    }

    private static func digestHeader(
        url: URL,
        user: String,
        password: String,
        challenge: String,
        method: String = "POST"
    ) -> String? {
        let lower = challenge.lowercased()
        guard lower.contains("digest") else { return nil }
        func field(_ name: String) -> String {
            let pattern = "\(name)=\"?([^\",]+)\"?"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return "" }
            let range = NSRange(challenge.startIndex..<challenge.endIndex, in: challenge)
            guard let match = regex.firstMatch(in: challenge, range: range),
                  let slice = Range(match.range(at: 1), in: challenge) else { return "" }
            return String(challenge[slice])
        }
        let realm = field("realm")
        let nonce = field("nonce")
        guard !realm.isEmpty, !nonce.isEmpty else { return nil }
        let qop = field("qop")
        let opaque = field("opaque")
        let uri = url.path.isEmpty ? "/" : url.path
        let ha1 = md5("\(user):\(realm):\(password)")
        let ha2 = md5("\(method):\(uri)")
        let cnonce = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16))
        let nc = "00000001"
        let response: String
        if qop.isEmpty {
            response = md5("\(ha1):\(nonce):\(ha2)")
        } else {
            response = md5("\(ha1):\(nonce):\(nc):\(cnonce):auth:\(ha2)")
        }
        var header = "Digest username=\"\(user)\", realm=\"\(realm)\", nonce=\"\(nonce)\", uri=\"\(uri)\", algorithm=MD5, response=\"\(response)\""
        if !qop.isEmpty { header += ", qop=auth, nc=\(nc), cnonce=\"\(cnonce)\"" }
        if !opaque.isEmpty { header += ", opaque=\"\(opaque)\"" }
        return header
    }

    private static func md5(_ text: String) -> String {
        Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func envelope(user: String, password: String, body: String) -> String {
        let header = security(user: user, password: password)
        return "<?xml version=\"1.0\" encoding=\"UTF-8\"?><s:Envelope xmlns:s=\"http://www.w3.org/2003/05/soap-envelope\">\(header)<s:Body>\(body)</s:Body></s:Envelope>"
    }

    private static func security(user: String, password: String) -> String {
        guard !user.isEmpty else { return "" }
        var nonce = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, nonce.count, &nonce)
        let created = ISO8601DateFormatter().string(from: Date())
        var material = nonce
        material.append(contentsOf: created.utf8)
        material.append(contentsOf: password.utf8)
        let digest = Data(Insecure.SHA1.hash(data: material)).base64EncodedString()
        let nonceText = Data(nonce).base64EncodedString()
        let digestType = "http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-username-token-profile-1.0#PasswordDigest"
        let nonceType = "http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-soap-message-security-1.0#Base64Binary"
        return "<s:Header><wsse:Security s:mustUnderstand=\"1\" xmlns:wsse=\"http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-wssecurity-secext-1.0.xsd\" xmlns:wsu=\"http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-wssecurity-utility-1.0.xsd\"><wsse:UsernameToken><wsse:Username>\(xml(user))</wsse:Username><wsse:Password Type=\"\(digestType)\">\(digest)</wsse:Password><wsse:Nonce EncodingType=\"\(nonceType)\">\(nonceText)</wsse:Nonce><wsu:Created>\(created)</wsu:Created></wsse:UsernameToken></wsse:Security></s:Header>"
    }

    private static func xml(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func firstToken(_ text: String) -> String? {
        let patterns = [#"token="([^"]+)""#, #"<tt:ProfileToken>([^<]+)</tt:ProfileToken>"#]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            if let match = regex.firstMatch(in: text, range: range),
               let slice = Range(match.range(at: 1), in: text) {
                return String(text[slice])
            }
        }
        return nil
    }

    private static func firstURL(in text: String, scheme: String) -> URL? {
        let pattern = "\(scheme)://[^<\\s\"']+"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let slice = Range(match.range, in: text) else { return nil }
        return URL(string: String(text[slice]))
    }

    private static func firstURL(in text: String, keys: [String]) -> URL? {
        for key in keys {
            let pattern = "\(key)[\\s\\S]{0,180}?(http://[^<\\s]+)"
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            guard let match = regex.firstMatch(in: text, range: range),
                  let slice = Range(match.range(at: 1), in: text) else { continue }
            if let url = URL(string: String(text[slice])) { return url }
        }
        return nil
    }

    private static func multicast() async -> Set<String> {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: multicastProbe())
            }
        }
    }

    private static func sweep() async -> Set<String> {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var hosts = Set<String>()
                for last in 200...230 {
                    let host = "192.168.10.\(last)"
                    if probeDevice(host) { hosts.insert(host) }
                }
                continuation.resume(returning: hosts)
            }
        }
    }

    private static func probeDevice(_ host: String) -> Bool {
        guard let url = URL(string: "http://\(host):2000/onvif/device_service") else { return false }
        var request = URLRequest(url: url, timeoutInterval: 0.4)
        request.httpMethod = "POST"
        request.setValue("application/soap+xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("<s:Envelope xmlns:s=\"http://www.w3.org/2003/05/soap-envelope\"><s:Body><tds:GetSystemDateAndTime xmlns:tds=\"http://www.onvif.org/ver10/device/wsdl\"/></s:Body></s:Envelope>".utf8)
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        URLSession.shared.dataTask(with: request) { _, response, _ in
            if let http = response as? HTTPURLResponse, (200..<500).contains(http.statusCode) {
                ok = true
            }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 0.5)
        return ok
    }

    private static func multicastProbe() -> Set<String> {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        if fd < 0 { return [] }
        defer { close(fd) }
        var local = sockaddr_in()
        local.sin_family = sa_family_t(AF_INET)
        local.sin_port = 0
        local.sin_addr.s_addr = in_addr_t(0)
        let bound = withUnsafePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if bound != 0 { return [] }
        var wait = timeval(tv_sec: 1, tv_usec: 500_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        let probe = """
        <e:Envelope xmlns:e="http://www.w3.org/2003/05/soap-envelope" xmlns:w="http://schemas.xmlsoap.org/ws/2004/08/addressing" xmlns:d="http://schemas.xmlsoap.org/ws/2005/04/discovery" xmlns:dn="http://www.onvif.org/ver10/network/wsdl"><e:Header><w:MessageID>uuid:\(UUID().uuidString)</w:MessageID><w:To>urn:schemas-xmlsoap-org:ws:2005:04:discovery</w:To><w:Action>http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe</w:Action></e:Header><e:Body><d:Probe><d:Types>dn:NetworkVideoTransmitter</d:Types></d:Probe></e:Body></e:Envelope>
        """
        let message = Data(probe.utf8)
        var dest = sockaddr_in()
        dest.sin_family = sa_family_t(AF_INET)
        dest.sin_port = UInt16(3702).bigEndian
        dest.sin_addr.s_addr = inet_addr("239.255.255.250")
        _ = message.withUnsafeBytes { buffer in
            withUnsafePointer(to: &dest) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { pointer in
                    sendto(fd, buffer.baseAddress, buffer.count, 0, pointer, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        var hosts = Set<String>()
        var storage = [UInt8](repeating: 0, count: 4096)
        for _ in 0..<6 {
            let count = recv(fd, &storage, storage.count, 0)
            if count <= 0 { break }
            let text = String(decoding: storage.prefix(count), as: UTF8.self)
            let pattern = #"http://(\d{1,3}(?:\.\d{1,3}){3})"#
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(text.startIndex..<text.endIndex, in: text)
                for match in regex.matches(in: text, range: range) {
                    if let slice = Range(match.range(at: 1), in: text) {
                        hosts.insert(String(text[slice]))
                    }
                }
            }
        }
        return hosts
    }
}
