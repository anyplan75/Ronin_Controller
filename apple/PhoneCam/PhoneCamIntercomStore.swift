import Foundation

/// 인터컴 입장 값. 비밀번호는 기기 UserDefaults에만 둡니다.
struct PhoneCamIntercomSettings: Equatable {
    var enabled: Bool
    var nickname: String
    var phone: String
    var password: String
    var inviteSecret: String
    var role: String
    var channel: String
    /// 컨트롤만 / 카메라에도. 고른 쪽에만 플로팅.
    var display: String
    /// 초대 링크에서 읽은 주소. 화면에는 안 보여 줍니다.
    var signalingUrl: String

    var resolvedPhone: String {
        PhoneCamIntercomStore.digitsPhone(phone)
    }

    var canJoin: Bool {
        enabled
            && nickname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            && resolvedPhone.isEmpty == false
            && password.trimmingCharacters(in: .whitespacesAndNewlines).count >= 4
            && inviteSecret.trimmingCharacters(in: .whitespacesAndNewlines).count >= 4
            && resolvedSignalingUrl().isEmpty == false
    }

    func resolvedSignalingUrl() -> String {
        let saved = signalingUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !saved.isEmpty { return saved }
        return PhoneCamIntercomStore.defaultSignalingUrl()
    }
}

enum PhoneCamIntercomStore {
    private static let enabledKey = "ndi.intercom.enabled"
    private static let nicknameKey = "ndi.intercom.nickname"
    private static let phoneKey = "ndi.intercom.phone"
    private static let passwordKey = "ndi.intercom.password"
    private static let secretKey = "ndi.intercom.inviteSecret"
    private static let roleKey = "ndi.intercom.role"
    private static let channelKey = "ndi.intercom.channel"
    private static let displayKey = "ndi.intercom.display"
    private static let urlKey = "ndi.intercom.signalingURL"
    private static let peerKey = "ndi.intercom.peerId"

    static let displayControlOnly = "controlOnly"
    static let displayAlsoCamera = "alsoCamera"

    static let displayChoices: [(id: String, label: String)] = [
        (displayControlOnly, "컨트롤만"),
        (displayAlsoCamera, "카메라에도"),
    ]

    /// 인터컴 방·참가자에는 표시 위치 칸이 없습니다. 같은 방에 알릴 때만 이 표시를 씁니다.
    static let displayMarkerPrefix = "NDI표시:"

    static func displayMarker(_ display: String) -> String {
        let value = display == displayControlOnly ? displayControlOnly : displayAlsoCamera
        return displayMarkerPrefix + value
    }

    static func displayFromMarker(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(displayMarkerPrefix) else { return nil }
        let value = String(trimmed.dropFirst(displayMarkerPrefix.count))
        if value == displayControlOnly || value == displayAlsoCamera { return value }
        return nil
    }

    static let roleChoices: [(id: String, label: String)] = [
        ("mid", "부서감독"),
        ("crew", "팀원"),
    ]

    static let channelChoices: [(id: String, label: String)] = [
        ("ALL", "전체"),
        ("VIDEO", "영상"),
        ("AUDIO", "음향"),
        ("LIGHT", "조명"),
        ("FLOOR", "무대"),
    ]

    static func load() -> PhoneCamIntercomSettings {
        let d = UserDefaults.standard
        return PhoneCamIntercomSettings(
            enabled: d.bool(forKey: enabledKey),
            nickname: d.string(forKey: nicknameKey) ?? "",
            phone: d.string(forKey: phoneKey) ?? "",
            password: d.string(forKey: passwordKey) ?? "",
            inviteSecret: d.string(forKey: secretKey) ?? "",
            role: d.string(forKey: roleKey) ?? "crew",
            channel: d.string(forKey: channelKey) ?? "VIDEO",
            display: d.string(forKey: displayKey) ?? displayAlsoCamera,
            signalingUrl: d.string(forKey: urlKey) ?? ""
        )
    }

    static func save(_ s: PhoneCamIntercomSettings) {
        let d = UserDefaults.standard
        d.set(s.enabled, forKey: enabledKey)
        d.set(s.nickname, forKey: nicknameKey)
        d.set(s.phone, forKey: phoneKey)
        d.set(s.password, forKey: passwordKey)
        d.set(s.inviteSecret, forKey: secretKey)
        d.set(s.role, forKey: roleKey)
        d.set(s.channel, forKey: channelKey)
        d.set(s.display, forKey: displayKey)
        d.set(s.signalingUrl, forKey: urlKey)
    }

    /// 스마트인터컴과 같이 빌드 설정·로컬 저장만 씁니다. Debug는 로컬 서버.
    static func defaultSignalingUrl() -> String {
        if let saved = UserDefaults.standard.string(forKey: urlKey) {
            let trimmed = saved.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !trimmed.isEmpty { return trimmed }
        }
        if let fromPlist = Bundle.main.object(forInfoDictionaryKey: "INTERCOM_SIGNALING_URL") as? String {
            let trimmed = fromPlist.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !trimmed.isEmpty,
               !trimmed.hasPrefix("$("),
               trimmed != "http:",
               trimmed != "https:" {
                return trimmed
            }
        }
        #if DEBUG
        return "http://127.0.0.1:3100"
        #else
        return ""
        #endif
    }

    static func persistSignalingURL(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: urlKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: urlKey)
        }
    }

    /// 전화번호에서 숫자만 남김. 10~11자리가 아니면 빈 문자열.
    static func digitsPhone(_ raw: String) -> String {
        let digits = raw.filter(\.isNumber)
        if digits.count < 10 || digits.count > 11 { return "" }
        return digits
    }

    static func peerId() -> String {
        if let saved = UserDefaults.standard.string(forKey: peerKey), !saved.isEmpty {
            return saved
        }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: peerKey)
        return id
    }
}
