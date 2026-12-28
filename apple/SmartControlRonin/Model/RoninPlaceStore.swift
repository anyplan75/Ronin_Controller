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
}

/// 장소 하나. 장소를 바꾸면 두 짐벌의 주소·속도·고정 프리셋이 함께 바뀝니다.
struct RoninPlace: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    /// 열쇠는 보드 자리 이름(oled, rmsid)입니다.
    var slots: [String: RoninSlotSetup] = [:]

    func setup(_ slot: C3Slot) -> RoninSlotSetup { slots[slot.rawValue] ?? RoninSlotSetup() }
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
    }

    var current: RoninPlace { places.first { $0.id == currentId } ?? places[0] }

    func update(_ slot: C3Slot, _ setup: RoninSlotSetup) {
        guard let index = places.firstIndex(where: { $0.id == currentId }),
              places[index].slots[slot.rawValue] != setup else { return }
        places[index].slots[slot.rawValue] = setup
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
