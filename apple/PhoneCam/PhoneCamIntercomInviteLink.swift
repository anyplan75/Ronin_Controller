import Foundation

/// 스마트인터컴 QR·문자 초대와 같은 규칙. 주소는 화면에 안 넣고 페이로드에서만 읽습니다.
enum PhoneCamIntercomInviteLink {
    static func parse(_ raw: String) -> (secret: String?, signalingURL: String?) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return (nil, nil) }
        if let url = URL(string: text), let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            let items = comps.queryItems ?? []
            let secret = items.first(where: { $0.name == "k" || $0.name == "invite" })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            var signaling: String?
            if let scheme = comps.scheme, scheme == "http" || scheme == "https", let host = comps.host {
                let port = comps.port.map { ":\($0)" } ?? ""
                signaling = "\(scheme)://\(host)\(port)"
            }
            if signaling != nil {
                return (secret, signaling)
            }
            if let secret, secret.count >= 4 {
                return (secret, signaling)
            }
        }
        if text.count >= 4, text.range(of: "^[A-Za-z0-9]+$", options: .regularExpression) != nil {
            return (text, nil)
        }
        return (nil, nil)
    }
}
