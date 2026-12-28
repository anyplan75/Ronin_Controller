import Foundation

/// 고정 프리셋 한 칸입니다. 각도는 제자리(0°)를 기준으로 한 값이고, 이 기기에만 저장합니다.
struct RoninFixedPreset: Codable, Equatable, Identifiable {
    var number: Int
    var name: String
    var pan: Double = 0
    var tilt: Double = 0
    /// 요(좌우로 기울이는 축).
    var roll: Double = 0
    var saved = false

    var id: Int { number }

    static func empty(_ number: Int) -> RoninFixedPreset {
        RoninFixedPreset(number: number, name: "고정 \(number)")
    }

    static let count = 9

    /// 저장본이 모자라거나 순서가 섞여도 늘 1~9 번 칸을 돌려줍니다.
    static func filled(_ raw: [RoninFixedPreset]) -> [RoninFixedPreset] {
        (1...count).map { number in raw.first { $0.number == number } ?? .empty(number) }
    }
}

/// 짐벌 한 대의 설정입니다.
struct RoninSlotSetup: Codable, Equatable {
    /// 비어 있으면 보드 자리의 기본 주소를 씁니다.
    var host = ""
    var linkMode = BoardLane.lan.rawValue
    var gimbalName = ""
    var speedTier = SpeedTier.normal.rawValue
    var presets = RoninFixedPreset.filled([])
    // 아래 넷은 나중에 생긴 값이라 예전 저장본에는 없습니다. 그래서 비어 있을 수 있게 둡니다.
    /// 셋째 칸의 기종(oled = RS2, rmsid = SC).
    var kind: String?
    /// 이 칸에 등록된 보드의 고유 번호(와이파이 MAC). 기종이 같은 두 보드를 구분합니다.
    var boardMac: String?
    /// 이 칸의 한계 각도.
    var limits: [String: Double]?
    /// 이 칸에서 보드가 잰 각도를 쓸지와 0 점 보정값.
    var trust: RoninAngleTrust?
}

/// 장소 하나. 장소를 바꾸면 모든 로닌의 주소·속도·고정 프리셋이 함께 바뀝니다.
struct RoninPlace: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    /// 열쇠는 칸 이름(oled, rmsid, third)입니다.
    var slots: [String: RoninSlotSetup] = [:]

    func setup(_ bay: RoninBay) -> RoninSlotSetup { slots[bay.rawValue] ?? RoninSlotSetup() }

    /// 이 칸에 등록된 기종. 셋째 칸이 비어 있으면 nil 입니다.
    func kind(_ bay: RoninBay) -> C3Slot? {
        if let fixed = bay.fixedKind { return fixed }
        guard let kind = C3Slot.from(text: slots[bay.rawValue]?.kind), kind != .s3 else { return nil }
        return kind
    }

    var registered: [RoninBay] { RoninBay.allCases.filter { kind($0) != nil } }

    /// 같은 보드를 두 칸에 두지 못하게 막습니다. 겹치면 그 까닭을, 괜찮으면 nil 을 돌려줍니다.
    func conflict(_ bay: RoninBay, kind: C3Slot, host: String, linkMode: String) -> String? {
        let mine = Self.record(kind, host: host, linkMode: linkMode)
        guard mine.link.shoots else { return nil }
        for other in registered where other != bay {
            guard let otherKind = self.kind(other) else { continue }
            let saved = setup(other)
            let theirs = Self.record(otherKind, host: saved.host, linkMode: saved.linkMode)
            guard theirs.socketHost == mine.socketHost else { continue }
            // 직접 연결은 모든 보드의 주소가 같습니다. 기종이 다르면 다른 보드이고, 붙은 뒤에 기종으로 구분합니다.
            if mine.link == .ap, otherKind != kind { continue }
            return "\(other.title(otherKind)) 칸에서 이미 쓰는 보드입니다(\(mine.socketHost)). 다른 주소를 적어 주세요."
        }
        return nil
    }

    private static func record(_ kind: C3Slot, host: String, linkMode: String) -> C3BoardRecord {
        C3BoardRecord(
            id: UUID(), name: "", job: C3Job.ronin.rawValue, slot: kind.rawValue, linkMode: linkMode,
            lanHost: host.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
}

@MainActor
final class RoninPlaceStore: ObservableObject {
    static let storageKey = "[스마트로닌]_장소_v1"

    private struct Book: Codable {
        var places: [RoninPlace]
        var currentId: UUID
    }

    @Published private(set) var places: [RoninPlace]
    @Published private(set) var currentId: UUID
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let book = try? JSONDecoder().decode(Book.self, from: data), !book.places.isEmpty {
            places = book.places
            currentId = book.places.contains { $0.id == book.currentId } ? book.currentId : book.places[0].id
        } else {
            let first = RoninPlace(name: "기본 장소")
            places = [first]
            currentId = first.id
        }
        splitSharedLimits()
    }

    /// 예전에는 두 로닌이 한계 한 벌을 같이 썼습니다. 그 값을 두 칸에 똑같이 옮겨, 쓰던 범위가 그대로 이어지게 합니다.
    private func splitSharedLimits() {
        guard let old = defaults.dictionary(forKey: StageAxisLimitsStore.sharedKey) as? [String: Double] else { return }
        var moved = false
        for index in places.indices {
            for bay in [RoninBay.first, .second] {
                var setup = places[index].setup(bay)
                guard setup.limits == nil else { continue }
                setup.limits = old
                places[index].slots[bay.rawValue] = setup
                moved = true
            }
        }
        if moved { save() }
        defaults.removeObject(forKey: StageAxisLimitsStore.sharedKey)
    }

    var current: RoninPlace { places.first { $0.id == currentId } ?? places[0] }

    func update(_ bay: RoninBay, _ setup: RoninSlotSetup) {
        guard let index = places.firstIndex(where: { $0.id == currentId }),
              places[index].slots[bay.rawValue] != setup else { return }
        places[index].slots[bay.rawValue] = setup
        save()
    }

    /// 셋째 칸을 비웁니다. 그 칸의 프리셋과 한계도 함께 지워집니다.
    func removeThird() {
        guard let index = places.firstIndex(where: { $0.id == currentId }) else { return }
        places[index].slots[RoninBay.third.rawValue] = nil
        save()
    }

    func choose(_ id: UUID) {
        guard places.contains(where: { $0.id == id }) else { return }
        currentId = id
        save()
    }

    /// 지금 설정을 그대로 복사해 새 장소로 만듭니다.
    func saveAsNew(_ name: String) {
        var copy = current
        copy.id = UUID()
        copy.name = Self.clean(name) ?? "장소 \(places.count + 1)"
        places.append(copy)
        currentId = copy.id
        save()
    }

    func renameCurrent(_ name: String) {
        guard let name = Self.clean(name), let index = places.firstIndex(where: { $0.id == currentId }) else { return }
        places[index].name = name
        save()
    }

    /// 마지막 한 곳은 지우지 않습니다.
    func deleteCurrent() {
        guard places.count > 1 else { return }
        places.removeAll { $0.id == currentId }
        currentId = places[0].id
        save()
    }

    private static func clean(_ name: String) -> String? {
        let text = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(Book(places: places, currentId: currentId)) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
