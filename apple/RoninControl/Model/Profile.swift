import Foundation

// 장치에 저장하는 프로필입니다. 주소는 여기 들어 있고, 비밀번호는 넣지 않습니다.
// 저장 열쇠 앞에 [로닌컨트롤]_ 을 붙여 다른 프로젝트와 섞이지 않게 합니다.

/// 로닌 기판의 고정 주소입니다. 카메라는 이 주소로 붙지 않습니다.
enum RoninBoard {
    static let host = "192.168.100.100"
}

enum DeviceKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case ronin
    case gopro
    /// 오즈모 액션 5 프로. 앱은 이미 둔 C3 중계 기판으로만 붙습니다. 고프로가 아닙니다.
    case goproAction5
    /// 고프로와 액션 5 프로가 붙는 ESP32-C3 입니다. 앱은 기판 맥 주소로 바로 연결합니다.
    case goproBridge
    case osmoAction
    case osmoNoAPI

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ronin: return "로닌 · C3 블루투스"
        case .gopro: return "고프로 · 와이파이"
        case .goproAction5: return "오즈모 액션 5 프로 · 블루투스"
        case .goproBridge: return "C3 중계 · 고프로 · 액션 5 프로"
        case .osmoAction: return "오즈모 액션 · 블루투스"
        case .osmoNoAPI: return "제어 API 없음"
        }
    }

    var usesHTTP: Bool { self == .ronin || self == .goproBridge || isGoProFamily }

    /// 고프로 HERO는 카메라 와이파이입니다. 오즈모 액션 5 프로는 여기 넣지 않습니다.
    var isDirectGoPro: Bool { self == .gopro }

    /// 둘 다 Open GoPro HTTP 경로를 쓰지만, 붙는 장치가 다릅니다.
    var isGoProFamily: Bool { self == .gopro || self == .goproAction5 }

    /// 고프로 HERO 와이파이만 미리보기 스트림이 있습니다.
    /// 오즈모 액션 5 프로의 C3 중계, 다른 오즈모, 로닌 기판은 그림 미리보기를 주지 않습니다.
    var supportsLiveView: Bool { self == .gopro }

    var defaultPort: Int {
        switch self {
        case .ronin, .goproAction5, .goproBridge: return 80
        case .gopro: return 8080
        default: return 0
        }
    }
}

enum OsmoModel: String, Codable, CaseIterable, Identifiable, Sendable {
    case action4
    case action5Pro
    case action6
    case osmo360
    case pocket
    case mobile
    case nano
    case unknown

    var id: String { rawValue }

    var title: String {
        switch self {
        case .action4: return "오즈모 액션 4"
        case .action5Pro: return "오즈모 액션 5 프로"
        case .action6: return "오즈모 액션 6"
        case .osmo360: return "오즈모 360"
        case .pocket: return "오즈모 포켓"
        case .mobile: return "오즈모 모바일"
        case .nano: return "오즈모 나노"
        case .unknown: return "아직 모름"
        }
    }

    var supportsRSDK: Bool {
        switch self {
        case .action4, .action5Pro, .action6, .osmo360: return true
        default: return false
        }
    }

    /// 공식 모드 전환 예시와 같은 바이트 순서입니다.
    /// 액션 4 예시는 0xFF330000 (바이트 00 00 33 FF) 입니다.
    /// 녹화 예제 코드만 0x33FF0000 으로 적혀 있어, 그 값은 쓰지 않습니다.
    var commandDeviceId: UInt32? {
        switch self {
        case .action4: return 0xFF330000
        case .action5Pro: return 0xFF440000
        case .action6: return 0xFF550000
        case .osmo360: return 0xFF660000
        default: return nil
        }
    }

    /// 폰 블루투스의 오즈모 액션입니다. 액션 5 프로는 C3 중계 줄이라 여기 넣지 않습니다.
    static let actionModels: [OsmoModel] = [.action4, .action6]

    /// 오른쪽 위에 둘 기종 사진입니다. 고프로는 세대, 오즈모 액션은 5 프로·6·그 외를 나눕니다.
    var face: ProductFace {
        switch self {
        case .action4: return .action4
        case .action5Pro: return .action5Pro
        case .action6: return .action6
        case .osmo360: return .osmo360
        case .pocket: return .osmoPocket
        case .mobile: return .osmoMobile
        case .nano: return .osmoNano
        case .unknown: return .osmoUnknown
        }
    }

    static func choices(for kind: DeviceKind, model: OsmoModel) -> [OsmoModel] {
        switch kind {
        case .osmoAction:
            if model == .osmo360 { return [.osmo360] }
            if model == .action5Pro { return [.action5Pro] + actionModels }
            return actionModels
        case .osmoNoAPI:
            return [.pocket, .mobile, .nano, .unknown]
        default:
            return []
        }
    }
}

/// 고른 장치의 제품 사진입니다. 로닌, 고프로 세대, 오즈모 액션, 인스타360을 나눕니다.
enum ProductFace: String, Codable, CaseIterable, Identifiable, Sendable {
    case ronin
    case hero13
    case hero12
    case hero11
    case hero10
    case hero9
    case goproUnknown
    case action5Pro
    case action6
    case action4
    case osmo360
    case osmoPocket
    case osmoMobile
    case osmoNano
    case osmoUnknown
    case instaX4
    case instaAce

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ronin: return "로닌"
        case .hero13: return "고프로 HERO 13"
        case .hero12: return "고프로 HERO 12"
        case .hero11: return "고프로 HERO 11"
        case .hero10: return "고프로 HERO 10"
        case .hero9: return "고프로 HERO 9"
        case .goproUnknown: return "고프로"
        case .action5Pro: return "오즈모 액션 5 프로"
        case .action6: return "오즈모 액션 6"
        case .action4: return "오즈모 액션 4"
        case .osmo360: return "오즈모 360"
        case .osmoPocket: return "오즈모 포켓"
        case .osmoMobile: return "오즈모 모바일"
        case .osmoNano: return "오즈모 나노"
        case .osmoUnknown: return "오즈모"
        case .instaX4: return "인스타360 X4"
        case .instaAce: return "인스타360 에이스 프로"
        }
    }

    /// 자산 카탈로그 이름입니다. 사진이 없는 기종은 비웁니다.
    var assetName: String? {
        switch self {
        case .ronin: return "gear-ronin"
        case .hero13: return "gear-gopro-13"
        case .hero12: return "gear-gopro-12"
        case .hero11: return "gear-gopro-11"
        case .hero10: return "gear-gopro-10"
        case .hero9: return "gear-gopro-9"
        case .action5Pro: return "gear-osmo-action-5-pro"
        case .action6: return "gear-osmo-action-6"
        case .action4: return "gear-osmo-action-4"
        case .osmo360: return "gear-osmo-360"
        case .osmoPocket: return "gear-osmo-pocket"
        case .instaX4: return "gear-insta360-x4"
        case .instaAce: return "gear-insta360-ace-pro"
        case .goproUnknown, .osmoMobile, .osmoNano, .osmoUnknown: return nil
        }
    }

    /// 아이폰에서 고르는 액션 카메라입니다. 맥과 아이패드 목록은 바꾸지 않습니다.
    static let phoneCameras: [ProductFace] = [.hero11, .hero12, .action5Pro]

    /// 카메라 칸과 고프로에서 고를 수 있는 겉모습입니다.
    static let cameraChoices: [ProductFace] = [
        .hero13, .hero12, .hero11, .hero10, .hero9, .goproUnknown,
        .action5Pro, .action6, .action4, .osmo360, .osmoPocket,
        .instaX4, .instaAce,
    ]

    static func inferred(device: DeviceRecord, camera: BridgeCameraSlot?) -> ProductFace {
        if let camera {
            if let face = camera.face { return face }
            return camera.role == .action5 ? .action5Pro : .goproUnknown
        }
        if let face = device.productFace { return face }
        switch device.kind {
        case .ronin: return .ronin
        case .gopro: return .goproUnknown
        case .goproAction5: return .action5Pro
        case .goproBridge: return .goproUnknown
        case .osmoAction, .osmoNoAPI: return device.osmoModel.face
        }
    }

    /// 카메라가 알려 준 모델 이름입니다. 세대를 모르면 nil입니다.
    static func from(modelName: String) -> ProductFace? {
        let text = modelName.lowercased().replacingOccurrences(of: " ", with: "")
        if text.contains("hero13") { return .hero13 }
        if text.contains("hero12") { return .hero12 }
        if text.contains("hero11") { return .hero11 }
        if text.contains("hero10") { return .hero10 }
        if text.contains("hero9") { return .hero9 }
        return nil
    }
}

/// 장치 추가 메뉴에 나오는 항목입니다. 제어 API가 없는 기종은 넣지 않습니다.
enum DeviceProduct: String, CaseIterable, Identifiable, Sendable {
    case ronin
    case goproWifi
    case goproBridge
    case action5Bluetooth
    case osmoActionBluetooth
    case osmo360Bluetooth

    var id: String { rawValue }

    var label: String {
        switch self {
        case .ronin: return "로닌 · C3 블루투스"
        case .goproWifi: return "고프로 · 와이파이"
        case .goproBridge: return "C3 중계 · 고프로 · 액션 5 프로"
        case .action5Bluetooth: return "오즈모 액션 5 프로 · 블루투스"
        case .osmoActionBluetooth: return "오즈모 액션 · 블루투스"
        case .osmo360Bluetooth: return "오즈모 360 · 블루투스"
        }
    }

    var kind: DeviceKind {
        switch self {
        case .ronin: return .ronin
        case .goproWifi: return .gopro
        case .goproBridge: return .goproBridge
        case .action5Bluetooth: return .goproAction5
        case .osmoActionBluetooth, .osmo360Bluetooth: return .osmoAction
        }
    }

    var osmoModel: OsmoModel {
        switch self {
        case .osmo360Bluetooth: return .osmo360
        case .osmoActionBluetooth: return .action4
        default: return .unknown
        }
    }

    /// 새로 넣는 장치만 여기 있습니다. 로닌 기판, 고프로 와이파이, 단독 액션 5 프로는 만들지 않습니다.
    /// RoninControl 등록 메뉴: 고프로 브리지만. Osmo Mobile은 NDI Mobile Control.
    static let addMenu: [DeviceProduct] = [.goproBridge]

    static func matching(_ device: DeviceRecord) -> DeviceProduct? {
        switch device.kind {
        case .ronin: return .ronin
        case .gopro: return .goproWifi
        case .goproBridge: return .goproBridge
        case .goproAction5: return .action5Bluetooth
        case .osmoAction: return device.osmoModel == .osmo360 ? .osmo360Bluetooth : .osmoActionBluetooth
        case .osmoNoAPI: return nil
        }
    }
}

/// 한 기판에 붙는 카메라입니다. 고프로 또는 액션 5 프로이고, 최대 4칸입니다.
enum BridgeCameraRole: String, Codable, CaseIterable, Identifiable, Sendable {
    case gopro
    case action5

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gopro: return "고프로"
        case .action5: return "액션 5 프로"
        }
    }
}

struct BridgeCameraSlot: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var role: BridgeCameraRole
    var mac: String
    /// 카메라가 블루투스 광고에 적은 이름입니다. 아이폰 목록은 이 글만 보여 줍니다.
    var advertisedName: String
    /// 이 칸의 제품 사진입니다. 비어 있으면 종류로 고릅니다.
    var face: ProductFace?

    init(id: UUID = UUID(), role: BridgeCameraRole = .gopro, mac: String = "", advertisedName: String = "", face: ProductFace? = nil) {
        self.id = id
        self.role = role
        self.mac = mac
        self.advertisedName = advertisedName
        self.face = face
    }

    /// 한 기판은 4대를 넘기지 않습니다. 비어 있는 칸을 다시 만들지 않습니다.
    static func capped(_ slots: [BridgeCameraSlot]) -> [BridgeCameraSlot] {
        Array(slots.prefix(4))
    }

    enum CodingKeys: String, CodingKey {
        case id, slot, role, mac, face, advertisedName
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        id = try box.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        role = try box.decodeIfPresent(BridgeCameraRole.self, forKey: .role) ?? .gopro
        mac = try box.decodeIfPresent(String.self, forKey: .mac) ?? ""
        advertisedName = try box.decodeIfPresent(String.self, forKey: .advertisedName) ?? ""
        face = try box.decodeIfPresent(ProductFace.self, forKey: .face)
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: CodingKeys.self)
        try box.encode(id, forKey: .id)
        try box.encode(role, forKey: .role)
        try box.encode(mac, forKey: .mac)
        try box.encode(advertisedName, forKey: .advertisedName)
        try box.encodeIfPresent(face, forKey: .face)
    }
}

struct DeviceRecord: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var name: String
    var kind: DeviceKind
    var osmoModel: OsmoModel
    var host: String
    var port: Int
    var bleIdentifier: String
    var enabled: Bool
    var pairedOnce: Bool
    /// C3 기판의 와이파이 맥 주소입니다. 다른 장치는 비워 둡니다.
    var boardMac: String
    /// 이 기판에 블루투스로 붙는 카메라입니다.
    var cameras: [BridgeCameraSlot]
    /// 오른쪽 위에 둘 제품 사진입니다. 비어 있으면 종류로 고릅니다.
    var productFace: ProductFace?

    init(
        id: UUID,
        name: String,
        kind: DeviceKind,
        osmoModel: OsmoModel,
        host: String,
        port: Int,
        bleIdentifier: String,
        enabled: Bool,
        pairedOnce: Bool,
        boardMac: String = "",
        cameras: [BridgeCameraSlot] = [],
        productFace: ProductFace? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.osmoModel = osmoModel
        self.host = host
        self.port = port
        self.bleIdentifier = bleIdentifier
        self.enabled = enabled
        self.pairedOnce = pairedOnce
        self.boardMac = boardMac
        self.cameras = kind == .goproBridge ? BridgeCameraSlot.capped(cameras) : cameras
        self.productFace = productFace
    }

    /// 목록과 메뉴에 쓰는 이름입니다. 제품과 연결을 같이 적습니다.
    var linkLabel: String {
        switch kind {
        case .ronin: return "로닌 · C3 블루투스"
        case .gopro: return "고프로 · 와이파이"
        case .goproAction5: return "오즈모 액션 5 프로 · 블루투스"
        case .goproBridge: return "C3 중계 · 고프로 · 액션 5 프로"
        case .osmoAction:
            return osmoModel == .osmo360 ? "오즈모 360 · 블루투스" : "오즈모 액션 · 블루투스"
        case .osmoNoAPI:
            return "제어 API 없음"
        }
    }

    var baseURLText: String {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, port > 0 else { return "" }
        return "http://\(trimmed):\(port)"
    }

    enum CodingKeys: String, CodingKey {
        case id, name, kind, osmoModel, host, port, bleIdentifier, enabled, pairedOnce, boardMac, cameras, productFace
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        id = try box.decode(UUID.self, forKey: .id)
        name = try box.decode(String.self, forKey: .name)
        kind = try box.decode(DeviceKind.self, forKey: .kind)
        osmoModel = try box.decode(OsmoModel.self, forKey: .osmoModel)
        host = try box.decode(String.self, forKey: .host)
        port = try box.decode(Int.self, forKey: .port)
        bleIdentifier = try box.decode(String.self, forKey: .bleIdentifier)
        enabled = try box.decode(Bool.self, forKey: .enabled)
        pairedOnce = try box.decode(Bool.self, forKey: .pairedOnce)
        boardMac = try box.decodeIfPresent(String.self, forKey: .boardMac) ?? ""
        let stored = try box.decodeIfPresent([BridgeCameraSlot].self, forKey: .cameras) ?? []
        cameras = kind == .goproBridge ? BridgeCameraSlot.capped(stored) : stored
        productFace = try box.decodeIfPresent(ProductFace.self, forKey: .productFace)
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: CodingKeys.self)
        try box.encode(id, forKey: .id)
        try box.encode(name, forKey: .name)
        try box.encode(kind, forKey: .kind)
        try box.encode(osmoModel, forKey: .osmoModel)
        try box.encode(host, forKey: .host)
        try box.encode(port, forKey: .port)
        try box.encode(bleIdentifier, forKey: .bleIdentifier)
        try box.encode(enabled, forKey: .enabled)
        try box.encode(pairedOnce, forKey: .pairedOnce)
        try box.encode(boardMac, forKey: .boardMac)
        try box.encode(cameras, forKey: .cameras)
        try box.encodeIfPresent(productFace, forKey: .productFace)
    }
}

struct GoProSettingChoice: Codable, Equatable, Identifiable, Sendable {
    var settingId: Int
    var option: Int
    var enabled: Bool
    var id: Int { settingId }
}

struct RoninLook: Codable, Equatable, Sendable {
    var shot: String
    var timeScale: Double
    var sendMove: Bool
    var yaw: Double
    var roll: Double
    var pitch: Double
    var seconds: Double
    var absolute: Bool
}

struct GoProLook: Codable, Equatable, Sendable {
    var settings: [GoProSettingChoice]
    var loadPresetId: Int?
    var digitalZoomPercent: Int?
}

struct OsmoLook: Codable, Equatable, Sendable {
    var mode: Int?
}

enum PresetKind: String, Codable, Sendable {
    case ronin
    case action
    case shared
}

struct ShootPreset: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var name: String
    var note: String
    var deviceIds: [UUID]
    var ronin: RoninLook
    var gopro: GoProLook
    var osmo: OsmoLook
    /// 저장 당시의 직접 연결 주소입니다. 중계 컴퓨터 없이 다시 붙을 때 씁니다.
    var connections: [DeviceRecord]
    /// 없으면 예전 함께 프리셋입니다. 로닌 기판 동작과는 따로 둡니다.
    var kind: PresetKind?
    /// 중계 기판의 카메라 칸입니다. 로닌 프리셋에는 없습니다.
    var cameraId: UUID?

    init(
        id: UUID,
        name: String,
        note: String,
        deviceIds: [UUID],
        ronin: RoninLook,
        gopro: GoProLook,
        osmo: OsmoLook,
        connections: [DeviceRecord],
        kind: PresetKind? = nil,
        cameraId: UUID? = nil
    ) {
        self.id = id
        self.name = name
        self.note = note
        self.deviceIds = deviceIds
        self.ronin = ronin
        self.gopro = gopro
        self.osmo = osmo
        self.connections = connections
        self.kind = kind
        self.cameraId = cameraId
    }
}

/// 무대 위 한 장치의 자리입니다. 단위는 미터, 방향은 도입니다.
/// 예전 프로필에는 이 목록이 없어도 읽힙니다.
struct StageSpot: Codable, Equatable, Sendable, Identifiable {
    var id: UUID { deviceId }
    var deviceId: UUID
    var x: Double
    var y: Double
    var z: Double
    /// 방에 둔 제자리 방향입니다. 도는 기준은 이 각도입니다.
    var aimYaw: Double
    /// 짐벌에 보내는 제자리 요·피치입니다. 없으면 0입니다.
    var homeYaw: Double
    var homePitch: Double
    /// PTZ 등 줌 있는 장치의 제자리 줌(0…1). 없으면 0.
    var homeZoom: Double

    init(deviceId: UUID, x: Double, y: Double, z: Double, aimYaw: Double, homeYaw: Double = 0, homePitch: Double = 0, homeZoom: Double = 0) {
        self.deviceId = deviceId
        self.x = x
        self.y = y
        self.z = z
        self.aimYaw = aimYaw
        self.homeYaw = homeYaw
        self.homePitch = homePitch
        self.homeZoom = homeZoom
    }

    enum CodingKeys: String, CodingKey {
        case deviceId, x, y, z, aimYaw, homeYaw, homePitch, homeZoom
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        deviceId = try box.decode(UUID.self, forKey: .deviceId)
        x = try box.decode(Double.self, forKey: .x)
        y = try box.decode(Double.self, forKey: .y)
        z = try box.decode(Double.self, forKey: .z)
        aimYaw = try box.decode(Double.self, forKey: .aimYaw)
        homeYaw = try box.decodeIfPresent(Double.self, forKey: .homeYaw) ?? 0
        homePitch = try box.decodeIfPresent(Double.self, forKey: .homePitch) ?? 0
        homeZoom = try box.decodeIfPresent(Double.self, forKey: .homeZoom) ?? 0
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: CodingKeys.self)
        try box.encode(deviceId, forKey: .deviceId)
        try box.encode(x, forKey: .x)
        try box.encode(y, forKey: .y)
        try box.encode(z, forKey: .z)
        try box.encode(aimYaw, forKey: .aimYaw)
        try box.encode(homeYaw, forKey: .homeYaw)
        try box.encode(homePitch, forKey: .homePitch)
        try box.encode(homeZoom, forKey: .homeZoom)
    }
}

/// C3·S3 한 대가 맡는 일입니다. 슬롯과 함께 씁니다.
enum C3Job: String, Codable, CaseIterable, Identifiable, Sendable {
    case ronin
    case light

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ronin: return "로닌"
        case .light: return "울란지 조명"
        }
    }
}

/// 보드 슬롯. 빌드·고정 IP·역할과 맞춥니다.
enum C3Slot: String, Codable, CaseIterable, Identifiable, Sendable {
    case oled
    case rmsid
    case s3

    var id: String { rawValue }

    var roleTitle: String {
        switch self {
        case .oled: return "로닌 RS2"
        case .rmsid: return "로닌 SC"
        case .s3: return "울란지 조명"
        }
    }

    /// SoftAP·BLE와 같은 보드 표시 이름(준 표기).
    var boardTitle: String {
        switch self {
        case .oled: return "C3OLED-RS2"
        case .rmsid: return "C3-SC"
        case .s3: return "S3-Ulanzi"
        }
    }

    /// SoftAP SSID와 동일. 예전 Ronin-OLED 등 통합명 대체.
    var softApSsid: String { boardTitle }

    var listTitle: String { "\(boardTitle) · \(roleTitle)" }

    var job: C3Job {
        self == .s3 ? .light : .ronin
    }

    var defaultHost: String {
        switch self {
        case .oled: return "192.168.10.152"
        case .rmsid: return "192.168.10.154"
        case .s3: return "192.168.10.153"
        }
    }

    var knownWifiMac: String {
        switch self {
        case .oled: return "14:63:93:90:49:E0"
        case .rmsid: return "9C:CC:01:7B:CC:A4"
        case .s3: return "44:BD:8D:75:E3:D8"
        }
    }

    static func from(text: String?) -> C3Slot? {
        guard let text else { return nil }
        return C3Slot(rawValue: text.lowercased())
    }

    static func from(mac: String) -> C3Slot? {
        let clean = BoardMac.normalize(mac)
        return allCases.first { BoardMac.same($0.knownWifiMac, clean) }
    }

    static func from(host: String) -> C3Slot? {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        return allCases.first { $0.defaultHost == h }
    }

    /// 블루투스 광고 이름(C3OLED-RS2 / C3-SC / S3-Ulanzi, 예전 Ronin-* 호환)으로 슬롯을 읽습니다.
    static func from(bleName: String) -> C3Slot? {
        let text = bleName.lowercased()
        if text.contains("c3oled") || text.contains("oled") || text.contains("rs2") { return .oled }
        if text.contains("rmsid") || text.contains("c3-sc") || text.hasSuffix("-sc") || text.contains("-sc") { return .rmsid }
        if text.contains("s3-ulanzi") || text.contains("ulanzi") || text.contains("ronin-s3") ||
            (text.contains("s3") && !text.contains("sc")) { return .s3 }
        return nil
    }
}

/// 등록한 C3·S3 입니다. 액션 카메라 기판이 아닙니다.
struct C3BoardRecord: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var name: String
    var job: String
    /// oled / rmsid / s3. 비어 있으면 job·MAC·주소로 추정합니다.
    var slot: String
    /// lan, ap, usb. PoE는 이 기판에 없습니다.
    var linkMode: String

    var duty: C3Job {
        C3Job(rawValue: job) ?? .ronin
    }

    var boardSlot: C3Slot? {
        if let fromSlot = C3Slot.from(text: slot) { return fromSlot }
        if let fromMac = C3Slot.from(mac: wifiMac) { return fromMac }
        if let fromHost = C3Slot.from(host: lanHost) { return fromHost }
        return duty == .light ? .s3 : nil
    }

    var roleTitle: String {
        boardSlot?.roleTitle ?? duty.title
    }

    var listTitle: String {
        boardSlot?.listTitle ?? name
    }

    var link: BoardLane {
        let lane = BoardLane(stored: linkMode)
        return lane == .poe ? .lan : lane
    }

    /// 블루투스로 받은 집 망 주소입니다. 비어 있으면 슬롯 기본 주소를 씁니다.
    var lanHost: String
    /// 공유기에서 고정 주소를 예약할 때 쓰는 와이파이 MAC 입니다.
    var wifiMac: String
    var apMac: String
    /// C3 가 블루투스로 붙인 로닌 광고 이름입니다. CAN 이 아닙니다.
    var gimbalName: String

    var socketHost: String {
        switch link {
        case .ap:
            return "192.168.4.1"
        case .lan:
            let saved = lanHost.trimmingCharacters(in: .whitespacesAndNewlines)
            if saved.isEmpty || saved == "192.168.10.205" {
                return boardSlot?.defaultHost ?? "192.168.10.152"
            }
            return saved.hasPrefix("192.168.10.") ? saved : (boardSlot?.defaultHost ?? "192.168.10.152")
        case .poe, .usb:
            return ""
        }
    }

    init(id: UUID, name: String, job: String, slot: String = "", linkMode: String = BoardLane.lan.rawValue, lanHost: String = "", wifiMac: String = "", apMac: String = "", gimbalName: String = "") {
        self.id = id
        self.name = name
        self.job = job
        self.slot = slot
        self.linkMode = linkMode
        self.lanHost = lanHost
        self.wifiMac = wifiMac
        self.apMac = apMac
        self.gimbalName = gimbalName
    }

    enum CodingKeys: String, CodingKey { case id, name, job, slot, linkMode, lanHost, wifiMac, apMac, gimbalName }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        id = try box.decode(UUID.self, forKey: .id)
        name = try box.decode(String.self, forKey: .name)
        job = try box.decode(String.self, forKey: .job)
        slot = try box.decodeIfPresent(String.self, forKey: .slot) ?? ""
        linkMode = try box.decodeIfPresent(String.self, forKey: .linkMode) ?? BoardLane.lan.rawValue
        lanHost = try box.decodeIfPresent(String.self, forKey: .lanHost) ?? ""
        wifiMac = try box.decodeIfPresent(String.self, forKey: .wifiMac) ?? ""
        apMac = try box.decodeIfPresent(String.self, forKey: .apMac) ?? ""
        gimbalName = try box.decodeIfPresent(String.self, forKey: .gimbalName) ?? ""
        if slot.isEmpty, let inferred = boardSlot {
            slot = inferred.rawValue
            if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || name.hasPrefix("C3 ")
                || name == "C3 로닌"
                || name == "C3 울란지 조명" {
                name = inferred.listTitle
            }
            job = inferred.job.rawValue
        }
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: CodingKeys.self)
        try box.encode(id, forKey: .id)
        try box.encode(name, forKey: .name)
        try box.encode(job, forKey: .job)
        try box.encode(slot, forKey: .slot)
        try box.encode(linkMode, forKey: .linkMode)
        try box.encode(lanHost, forKey: .lanHost)
        try box.encode(wifiMac, forKey: .wifiMac)
        try box.encode(apMac, forKey: .apMac)
        try box.encode(gimbalName, forKey: .gimbalName)
    }
}

/// 평면도에서 손가락으로 그린 사각형입니다. x,y는 왼쪽 아래, w는 가로, d는 깊이 미터입니다.
struct FloorMark: Codable, Equatable, Sendable {
    var x: Double
    var y: Double
    var w: Double
    var d: Double
}

/// 장면 번호는 1부터 10까지 고정입니다. 이름을 바꿔도 `ptz-scene-3` 같은 아이디는 그대로입니다.
struct PtzScene: Codable, Equatable, Sendable, Identifiable {
    var number: Int
    var name: String
    var pan: Double
    var tilt: Double
    var zoom: Double
    var saved: Bool

    var id: Int { number }
    var stableId: String { "ptz-scene-\(number)" }

    struct Aim: Equatable {
        var pan = 0.0
        var tilt = 0.0
        var zoom = 0.0
    }

    static func empty(_ number: Int) -> PtzScene {
        PtzScene(number: number, name: "장면 \(number)", pan: 0, tilt: 0, zoom: 0, saved: false)
    }

    static func ten(_ raw: [PtzScene] = []) -> [PtzScene] {
        var rows = (1...10).map(empty)
        for scene in raw where (1...10).contains(scene.number) {
            var copy = scene
            if copy.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                copy.name = "장면 \(copy.number)"
            }
            rows[copy.number - 1] = copy
        }
        return rows
    }
}

/// 이동형 프리셋 한 칸입니다. 정지 장면 번호를 순서대로 부릅니다(뮤비·생방 경로).
struct PtzMoveStep: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var sceneNumber: Int
    /// 그 장면에 머무는 초.
    var dwellSeconds: Double

    init(id: UUID = UUID(), sceneNumber: Int, dwellSeconds: Double = 2) {
        self.id = id
        self.sceneNumber = sceneNumber
        self.dwellSeconds = dwellSeconds
    }
}

struct PtzMovePath: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var name: String
    var steps: [PtzMoveStep]

    init(id: UUID = UUID(), name: String, steps: [PtzMoveStep] = []) {
        self.id = id
        self.name = name
        self.steps = steps
    }
}

/// 같은 망의 ONVIF PTZ 입니다. 비밀번호는 프로필에 넣지 않습니다.
struct PtzRecord: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var name: String
    var host: String
    var username: String
    /// 카메라가 알려 준 ONVIF 주소입니다. 비어 있으면 호스트와 ONVIF 포트로 만듭니다.
    var endpoint: String
    /// 공유기에서 보는 카메라 MAC 입니다. 비워도 등록됩니다.
    var mac: String
    var onvifPort: Int
    var viscaPort: Int
    /// 장면 1–10 입니다. 번호는 바뀌지 않습니다.
    var scenes: [PtzScene]
    /// 이동형 프리셋(경로). 정지 장면을 순서대로 부릅니다.
    var movePaths: [PtzMovePath]

    init(id: UUID, name: String, host: String, username: String, endpoint: String = "", mac: String = "", onvifPort: Int = 2000, viscaPort: Int = 1259, scenes: [PtzScene] = [], movePaths: [PtzMovePath] = []) {
        self.id = id
        self.name = name
        self.host = host
        self.username = username
        self.endpoint = endpoint
        self.mac = mac
        self.onvifPort = onvifPort
        self.viscaPort = viscaPort
        self.scenes = PtzScene.ten(scenes)
        self.movePaths = movePaths
    }

    enum CodingKeys: String, CodingKey { case id, name, host, username, endpoint, mac, onvifPort, viscaPort, scenes, movePaths }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        id = try box.decode(UUID.self, forKey: .id)
        name = try box.decode(String.self, forKey: .name)
        host = try box.decode(String.self, forKey: .host)
        username = try box.decodeIfPresent(String.self, forKey: .username) ?? ""
        endpoint = try box.decodeIfPresent(String.self, forKey: .endpoint) ?? ""
        mac = try box.decodeIfPresent(String.self, forKey: .mac) ?? ""
        onvifPort = try box.decodeIfPresent(Int.self, forKey: .onvifPort) ?? 2000
        viscaPort = try box.decodeIfPresent(Int.self, forKey: .viscaPort) ?? 1259
        scenes = PtzScene.ten(try box.decodeIfPresent([PtzScene].self, forKey: .scenes) ?? [])
        movePaths = try box.decodeIfPresent([PtzMovePath].self, forKey: .movePaths) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: CodingKeys.self)
        try box.encode(id, forKey: .id)
        try box.encode(name, forKey: .name)
        try box.encode(host, forKey: .host)
        try box.encode(username, forKey: .username)
        try box.encode(endpoint, forKey: .endpoint)
        try box.encode(mac, forKey: .mac)
        try box.encode(onvifPort, forKey: .onvifPort)
        try box.encode(viscaPort, forKey: .viscaPort)
        try box.encode(PtzScene.ten(scenes), forKey: .scenes)
        try box.encode(movePaths, forKey: .movePaths)
    }
}

struct StudioProfile: Codable, Equatable, Sendable {
    static let maxDevices = 8
    static let storageKey = "[로닌컨트롤]_profile"

    var version: Int
    var devices: [DeviceRecord]
    var presets: [ShootPreset]
    var groupIds: [UUID]
    var leadMs: Int
    var practice: Bool
    var senderId: UInt32
    var senderMac: [UInt8]
    var stageSpots: [StageSpot]
    /// poe 또는 wifi. 기판은 한 장이며 웹소켓 81번입니다.
    var boardLane: String
    /// A, B, C 묶음입니다. 값은 장치 아이디입니다.
    var shootGroups: [String: [UUID]]
    /// 올리멕스 아래 액션 카메라 묶음입니다. 값은 카메라 맥 주소입니다.
    var cameraGroups: [String: [String]]
    /// 스튜디오 화면의 올리멕스 ESP32-PoE 입니다. 액션 카메라는 이 기판에만 있습니다.
    var olimexRegistered: Bool
    /// 일을 하나씩 맡은 C3 입니다.
    var c3Boards: [C3BoardRecord]
    /// 블루투스로 받은 올리멕스 집 망 주소입니다. 비어 있으면 192.168.10.151 입니다.
    var olimexLanHost: String
    /// 블루투스로 받은 C3 주소입니다. 아직 C3 를 등록하지 않았을 때 보관합니다.
    var lastC3Host: String
    /// 처음 연결에서 붙인 C3 이름입니다. 등록할 때 이 이름을 씁니다.
    var lastC3Name: String
    var ptzCameras: [PtzRecord]
    /// 사용자가 붙인 올리멕스 이름입니다. 비어 있으면 올리멕스로 보여 줍니다.
    var olimexName: String
    var olimexWifiMac: String
    var olimexEthMac: String
    var olimexApMac: String
    /// 사용자가 그린 무대입니다. 없으면 화면이 기본 사각형을 그립니다.
    var stageMark: FloorMark?
    /// 예전 FOH 칸 저장용입니다. 새 배치에서는 쓰지 않습니다.
    var fohMark: FloorMark?

    init(
        version: Int,
        devices: [DeviceRecord],
        presets: [ShootPreset],
        groupIds: [UUID],
        leadMs: Int,
        practice: Bool,
        senderId: UInt32,
        senderMac: [UInt8],
        stageSpots: [StageSpot] = [],
        boardLane: String = BoardLane.lan.rawValue,
        shootGroups: [String: [UUID]] = [:],
        cameraGroups: [String: [String]] = [:],
        olimexRegistered: Bool = false,
        c3Boards: [C3BoardRecord] = [],
        olimexLanHost: String = "",
        lastC3Host: String = "",
        lastC3Name: String = "",
        ptzCameras: [PtzRecord] = [],
        olimexName: String = "",
        olimexWifiMac: String = "",
        olimexEthMac: String = "",
        olimexApMac: String = "",
        stageMark: FloorMark? = nil,
        fohMark: FloorMark? = nil
    ) {
        self.version = version
        self.devices = devices
        self.presets = presets
        self.groupIds = groupIds
        self.leadMs = leadMs
        self.practice = practice
        self.senderId = senderId
        self.senderMac = senderMac
        self.stageSpots = stageSpots
        self.boardLane = boardLane
        self.shootGroups = shootGroups
        self.cameraGroups = cameraGroups
        self.olimexRegistered = olimexRegistered
        self.c3Boards = c3Boards
        self.olimexLanHost = olimexLanHost
        self.lastC3Host = lastC3Host
        self.lastC3Name = lastC3Name
        self.ptzCameras = ptzCameras
        self.olimexName = olimexName
        self.olimexWifiMac = olimexWifiMac
        self.olimexEthMac = olimexEthMac
        self.olimexApMac = olimexApMac
        self.stageMark = stageMark
        self.fohMark = fohMark
    }

    enum CodingKeys: String, CodingKey {
        case version, devices, presets, groupIds, leadMs, practice, senderId, senderMac, stageSpots, boardLane, shootGroups, cameraGroups, olimexRegistered, c3Boards, olimexLanHost, lastC3Host, lastC3Name, ptzCameras, olimexName, olimexWifiMac, olimexEthMac, olimexApMac, stageMark, fohMark
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        version = try box.decode(Int.self, forKey: .version)
        devices = try box.decode([DeviceRecord].self, forKey: .devices)
        presets = try box.decode([ShootPreset].self, forKey: .presets)
        groupIds = try box.decode([UUID].self, forKey: .groupIds)
        leadMs = try box.decode(Int.self, forKey: .leadMs)
        practice = try box.decode(Bool.self, forKey: .practice)
        senderId = try box.decode(UInt32.self, forKey: .senderId)
        senderMac = try box.decode([UInt8].self, forKey: .senderMac)
        stageSpots = try box.decodeIfPresent([StageSpot].self, forKey: .stageSpots) ?? []
        boardLane = try box.decodeIfPresent(String.self, forKey: .boardLane) ?? BoardLane.lan.rawValue
        shootGroups = try box.decodeIfPresent([String: [UUID]].self, forKey: .shootGroups) ?? [:]
        cameraGroups = try box.decodeIfPresent([String: [String]].self, forKey: .cameraGroups) ?? [:]
        olimexRegistered = try box.decodeIfPresent(Bool.self, forKey: .olimexRegistered) ?? false
        c3Boards = try box.decodeIfPresent([C3BoardRecord].self, forKey: .c3Boards) ?? []
        olimexLanHost = try box.decodeIfPresent(String.self, forKey: .olimexLanHost) ?? ""
        lastC3Host = try box.decodeIfPresent(String.self, forKey: .lastC3Host) ?? ""
        lastC3Name = try box.decodeIfPresent(String.self, forKey: .lastC3Name) ?? ""
        ptzCameras = try box.decodeIfPresent([PtzRecord].self, forKey: .ptzCameras) ?? []
        olimexName = try box.decodeIfPresent(String.self, forKey: .olimexName) ?? ""
        olimexWifiMac = try box.decodeIfPresent(String.self, forKey: .olimexWifiMac) ?? ""
        olimexEthMac = try box.decodeIfPresent(String.self, forKey: .olimexEthMac) ?? ""
        olimexApMac = try box.decodeIfPresent(String.self, forKey: .olimexApMac) ?? ""
        stageMark = try box.decodeIfPresent(FloorMark.self, forKey: .stageMark)
        fohMark = try box.decodeIfPresent(FloorMark.self, forKey: .fohMark)
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: CodingKeys.self)
        try box.encode(version, forKey: .version)
        try box.encode(devices, forKey: .devices)
        try box.encode(presets, forKey: .presets)
        try box.encode(groupIds, forKey: .groupIds)
        try box.encode(leadMs, forKey: .leadMs)
        try box.encode(practice, forKey: .practice)
        try box.encode(senderId, forKey: .senderId)
        try box.encode(senderMac, forKey: .senderMac)
        try box.encode(stageSpots, forKey: .stageSpots)
        try box.encode(boardLane, forKey: .boardLane)
        try box.encode(shootGroups, forKey: .shootGroups)
        try box.encode(cameraGroups, forKey: .cameraGroups)
        try box.encode(olimexRegistered, forKey: .olimexRegistered)
        try box.encode(c3Boards, forKey: .c3Boards)
        try box.encode(olimexLanHost, forKey: .olimexLanHost)
        try box.encode(lastC3Host, forKey: .lastC3Host)
        try box.encode(lastC3Name, forKey: .lastC3Name)
        try box.encode(ptzCameras, forKey: .ptzCameras)
        try box.encode(olimexName, forKey: .olimexName)
        try box.encode(olimexWifiMac, forKey: .olimexWifiMac)
        try box.encode(olimexEthMac, forKey: .olimexEthMac)
        try box.encode(olimexApMac, forKey: .olimexApMac)
        try box.encodeIfPresent(stageMark, forKey: .stageMark)
        try box.encodeIfPresent(fohMark, forKey: .fohMark)
    }

    static func makeNew() -> StudioProfile {
        StudioProfile(
            version: 1,
            devices: [],
            presets: [],
            groupIds: [],
            leadMs: 300,
            practice: false,
            senderId: UInt32.random(in: 1...0x7FFF_FFFF),
            senderMac: (0..<6).map { _ in UInt8.random(in: 0...255) }
        )
    }

    func targets(for preset: ShootPreset) -> [DeviceRecord] {
        let enabled = devices.filter(\.enabled)
        if preset.deviceIds.isEmpty {
            return enabled
        }
        return enabled.filter { preset.deviceIds.contains($0.id) }
    }
}

/// 이름 붙인 현장 설정입니다. 보드·무대·PTZ·카메라·로닌 묶음을 통째로 담습니다.
struct VenuePlace: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var name: String
    var updatedAt: Date
    var profile: StudioProfile
}

/// 장소에 붙인 설정 목록입니다. 지금 쓰는 프로필과 따로 저장합니다.
struct VenueBook: Codable, Equatable, Sendable {
    static let storageKey = "[로닌컨트롤]_venues"

    var places: [VenuePlace]
    var currentId: UUID?

    static func empty() -> VenueBook {
        VenueBook(places: [], currentId: nil)
    }

    var currentName: String {
        guard let currentId,
              let place = places.first(where: { $0.id == currentId }) else {
            return "이름 없는 장소"
        }
        return place.name
    }
}

enum RoninCatalog {
    static let shots = [
        "front", "wide", "tight", "verse", "chorus", "hero", "high", "hands",
        "reveal", "drop", "profile-l", "profile-r", "qtr-l", "qtr-r",
        "whip-l", "whip-r", "drift-l", "drift-r", "dutch-l", "dutch-r",
        "level", "sway", "push", "pull", "crash", "snap-wide", "snap-tight",
    ]

    static func title(_ shot: String) -> String {
        let names = [
            "front": "정면", "wide": "와이드", "tight": "타이트", "verse": "벌스",
            "chorus": "코러스", "hero": "히어로", "high": "하이", "hands": "손",
            "reveal": "리빌", "drop": "드롭", "profile-l": "옆 왼쪽", "profile-r": "옆 오른쪽",
            "qtr-l": "3/4 왼쪽", "qtr-r": "3/4 오른쪽", "whip-l": "휩 왼쪽", "whip-r": "휩 오른쪽",
            "drift-l": "드리프트 왼쪽", "drift-r": "드리프트 오른쪽",
            "dutch-l": "더치 왼쪽", "dutch-r": "더치 오른쪽", "level": "수평",
            "sway": "스웨이", "push": "푸시", "pull": "풀", "crash": "크래시",
            "snap-wide": "줌 와이드", "snap-tight": "줌 타이트",
        ]
        return names[shot] ?? shot
    }
}

enum OsmoCatalog {
    static let actionModes: [(Int, String)] = [
        (0x00, "슬로 모션"),
        (0x01, "비디오"),
        (0x02, "타임랩스"),
        (0x05, "사진"),
        (0x0A, "하이퍼랩스"),
        (0x1A, "라이브 스트림"),
        (0x23, "UVC 라이브"),
        (0x28, "슈퍼나이트"),
        (0x34, "피사체 추적"),
    ]

    static let osmo360Modes: [(Int, String)] = [
        (0x38, "360 영상"),
        (0x3A, "360 하이퍼랩스"),
        (0x3C, "셀피"),
        (0x3F, "360 사진"),
        (0x41, "부스트 영상"),
        (0x43, "보텍스"),
        (0x44, "360 슈퍼나이트"),
        (0x4A, "한 렌즈 슈퍼나이트"),
    ]

    static func writableModes(for model: OsmoModel) -> [(Int, String)] {
        model == .osmo360 ? actionModes + osmo360Modes : actionModes
    }

    static func resolutionName(_ value: Int) -> String {
        switch value {
        case 10: return "1080p"
        case 16: return "4K 16:9"
        case 45: return "2.7K 16:9"
        case 66: return "1080p 9:16"
        case 67: return "2.7K 9:16"
        case 95: return "2.7K 4:3"
        case 103: return "4K 4:3"
        case 109: return "4K 9:16"
        case 4: return "사진 L 또는 울트라 와이드"
        case 3: return "사진 M 또는 와이드"
        case 2: return "사진 스탠다드 12MP (360)"
        default: return "표에 없는 번호 \(value)"
        }
    }

    static func fpsName(_ value: Int) -> String {
        switch value {
        case 1: return "24"
        case 2: return "25"
        case 3: return "30"
        case 4: return "48"
        case 5: return "50"
        case 6: return "60"
        case 7: return "120"
        case 8: return "240"
        case 10: return "100"
        case 19: return "200"
        default: return "표에 없는 번호 \(value)"
        }
    }

    static func eisName(_ value: Int) -> String {
        switch value {
        case 0: return "끄기"
        case 1: return "RS"
        case 2: return "HS"
        case 3: return "RS+"
        case 4: return "HB"
        default: return "표에 없는 번호 \(value)"
        }
    }

    static func statusName(_ value: Int) -> String {
        switch value {
        case 0: return "화면 꺼짐"
        case 1: return "라이브 (녹화 전 포함)"
        case 2: return "재생"
        case 3: return "촬영 중"
        case 5: return "프리 레코드"
        default: return "표에 없는 번호 \(value)"
        }
    }

    static func modeName(_ value: Int) -> String {
        if let found = (actionModes + osmo360Modes).first(where: { $0.0 == value }) {
            return found.1
        }
        return "표에 없는 모드 \(value)"
    }
}
