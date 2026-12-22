import Foundation

/// 인터컴 로그인 값. 비밀번호는 저장하지 않고, 로그인 티켓만 기기에 둡니다.
struct PhoneCamIntercomSettings: Equatable {
    var enabled: Bool
    /// 로그인 이름. 방에서는 이 이름으로 보입니다.
    var nickname: String
    var phone: String
    /// 화면에서만 받습니다. 기기에는 저장하지 않습니다.
    var password: String
    /// 로그인 뒤 서버가 준 티켓. 다시 켤 때 재입장에 씁니다.
    var loginToken: String
    var loginExp: Int
    var role: String
    var channel: String
    /// 열린 방이 여러 개일 때 고른 방. 화면에는 번호를 안 보여 주고 목록만 씁니다.
    var roomId: String
    /// 컨트롤만 / 카메라에도. 고른 쪽에만 플로팅.
    var display: String
    /// 초대 링크에서 읽은 주소. 화면에는 안 보여 줍니다.
    var signalingUrl: String

    var resolvedPhone: String {
        PhoneCamIntercomStore.digitsPhone(phone)
    }

    var hasFreshLoginToken: Bool {
        let token = loginToken.trimmingCharacters(in: .whitespacesAndNewlines)
        return !token.isEmpty && loginExp > Int(Date().timeIntervalSince1970) + 30
    }

    var canJoin: Bool {
        enabled
            && nickname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            && resolvedPhone.isEmpty == false
            && (password.trimmingCharacters(in: .whitespacesAndNewlines).count >= 4 || hasFreshLoginToken)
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
    private static let loginTokenKey = "ndi.intercom.loginToken"
    private static let loginExpKey = "ndi.intercom.loginExp"
    private static let roleKey = "ndi.intercom.role"
    private static let channelKey = "ndi.intercom.channel"
    private static let roomKey = "ndi.intercom.roomId"
    private static let displayKey = "ndi.intercom.display"
    private static let urlKey = "ndi.intercom.signalingURL"
    private static let peerKey = "ndi.intercom.peerId"
    /// 예전 게스트 입장 값. 로그인으로 바꾼 뒤 지웁니다.
    private static let legacySecretKey = "ndi.intercom.inviteSecret"
    private static let legacyPasswordKey = "ndi.intercom.password"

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
        d.removeObject(forKey: legacySecretKey)
        d.removeObject(forKey: legacyPasswordKey)
        return PhoneCamIntercomSettings(
            enabled: d.bool(forKey: enabledKey),
            nickname: d.string(forKey: nicknameKey) ?? "",
            phone: d.string(forKey: phoneKey) ?? "",
            password: "",
            loginToken: d.string(forKey: loginTokenKey) ?? "",
            loginExp: d.integer(forKey: loginExpKey),
            role: d.string(forKey: roleKey) ?? "crew",
            channel: d.string(forKey: channelKey) ?? "VIDEO",
            roomId: d.string(forKey: roomKey) ?? "",
            display: d.string(forKey: displayKey) ?? displayAlsoCamera,
            signalingUrl: d.string(forKey: urlKey) ?? ""
        )
    }

    static func save(_ s: PhoneCamIntercomSettings) {
        let d = UserDefaults.standard
        d.set(s.enabled, forKey: enabledKey)
        d.set(s.nickname, forKey: nicknameKey)
        d.set(s.phone, forKey: phoneKey)
        d.set(s.loginToken, forKey: loginTokenKey)
        d.set(s.loginExp, forKey: loginExpKey)
        d.set(s.role, forKey: roleKey)
        d.set(s.channel, forKey: channelKey)
        d.set(s.roomId, forKey: roomKey)
        d.set(s.display, forKey: displayKey)
        d.set(s.signalingUrl, forKey: urlKey)
        d.removeObject(forKey: legacySecretKey)
        d.removeObject(forKey: legacyPasswordKey)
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
