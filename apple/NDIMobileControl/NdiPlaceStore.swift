import Combine
import Foundation

/// Control 앱 로컬 장소 프로필. 기기(PTZ/Osmo/로닌) 프리셋은 절대 안 씀.
struct NdiPlaceProfile: Identifiable, Equatable {
    var id: String
    var name: String
    var updatedAt: TimeInterval
    var slots: [NdiSlotSnapshot]
    /// 이 장소에서 쓸 Control 표시 이름(claim 방송). 기기 본체와 무관.
    var controlLabel: String

    static func blank(name: String) -> NdiPlaceProfile {
        NdiPlaceProfile(
            id: UUID().uuidString,
            name: name,
            updatedAt: Date().timeIntervalSince1970,
            slots: (0..<3).map { NdiSlotSnapshot.empty(index: $0) },
            controlLabel: ""
        )
    }
}

extension NdiPlaceProfile: Codable {
    enum CodingKeys: String, CodingKey {
        case id, name, updatedAt, slots, controlLabel
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        updatedAt = try c.decodeIfPresent(TimeInterval.self, forKey: .updatedAt) ?? Date().timeIntervalSince1970
        slots = try c.decodeIfPresent([NdiSlotSnapshot].self, forKey: .slots) ?? []
        controlLabel = try c.decodeIfPresent(String.self, forKey: .controlLabel) ?? ""
    }
}

/// 한 칸·기기 연결 세팅의 앱 로컬 스냅샷(기기 본체 메모리/프리셋은 포함·기록하지 않음).
struct NdiSlotSnapshot: Equatable {
    var ndiName: String
    var driveKind: String
    var ptzHost: String
    var ptzViscaPort: Int
    var ipDraft: String
    /// 0느림 1보통 2빠름 — 패드 속도
    var speedTier: Int
    /// Osmo/Camera 모드 0Lock 1Follow 2FPV
    var selectedMode: Int
    var gimbalNameHint: String
    var presets: [NdiControlSlotModel.PosePreset]
    var selectedPresetId: String?

    static func empty(index: Int) -> NdiSlotSnapshot {
        NdiSlotSnapshot(
            ndiName: "",
            driveKind: NdiControlSlotModel.DriveKind.previewOnly.rawValue,
            ptzHost: "192.168.10.203",
            ptzViscaPort: 1259,
            ipDraft: "",
            speedTier: 1,
            selectedMode: 1,
            gimbalNameHint: "",
            presets: (1...12).map {
                NdiControlSlotModel.PosePreset(id: "p\($0)", title: "P\($0)", note: "빈 자리")
            },
            selectedPresetId: nil
        )
    }
}

extension NdiSlotSnapshot: Codable {
    enum CodingKeys: String, CodingKey {
        case ndiName, driveKind, ptzHost, ptzViscaPort, ipDraft
        case speedTier, selectedMode, gimbalNameHint, presets, selectedPresetId
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ndiName = try c.decodeIfPresent(String.self, forKey: .ndiName) ?? ""
        driveKind = try c.decodeIfPresent(String.self, forKey: .driveKind)
            ?? NdiControlSlotModel.DriveKind.previewOnly.rawValue
        ptzHost = try c.decodeIfPresent(String.self, forKey: .ptzHost) ?? "192.168.10.203"
        ptzViscaPort = try c.decodeIfPresent(Int.self, forKey: .ptzViscaPort) ?? 1259
        ipDraft = try c.decodeIfPresent(String.self, forKey: .ipDraft) ?? ""
        speedTier = try c.decodeIfPresent(Int.self, forKey: .speedTier) ?? 1
        selectedMode = try c.decodeIfPresent(Int.self, forKey: .selectedMode) ?? 1
        gimbalNameHint = try c.decodeIfPresent(String.self, forKey: .gimbalNameHint) ?? ""
        presets = try c.decodeIfPresent([NdiControlSlotModel.PosePreset].self, forKey: .presets) ?? []
        selectedPresetId = try c.decodeIfPresent(String.self, forKey: .selectedPresetId)
    }
}

@MainActor
final class NdiPlaceStore: ObservableObject {
    @Published private(set) var places: [NdiPlaceProfile] = []
    @Published var currentPlaceId: String = ""
    @Published var note: String = ""

    private let listKey = "[로닌컨트롤]_ndi_ctrl_places_v1"
    private let currentKey = "[로닌컨트롤]_ndi_ctrl_place_current"

    var currentPlace: NdiPlaceProfile? {
        places.first { $0.id == currentPlaceId }
    }

    var currentName: String {
        currentPlace?.name ?? "장소 없음"
    }

    /// 장소 JSON 속도단 마이그레이션 판(슬롯 prefs와 별도 — 기동 순서 무관).
    private let placesScaleKey = "[로닌컨트롤]_osmo_stick_speed_places_v"

    init() {
        load()
        if places.isEmpty {
            let base = NdiPlaceProfile.blank(name: "기본")
            places = [base]
            currentPlaceId = base.id
            persistMeta()
        } else if currentPlaceId.isEmpty || currentPlace == nil {
            currentPlaceId = places[0].id
            persistMeta()
        }
        migratePlaceSpeedsIfNeeded()
    }

    func load() {
        if let data = UserDefaults.standard.data(forKey: listKey),
           let decoded = try? JSONDecoder().decode([NdiPlaceProfile].self, from: data) {
            places = decoded
        }
        currentPlaceId = UserDefaults.standard.string(forKey: currentKey) ?? ""
    }

    /// 스케일 바뀌면 모든 장소 속도단=보통. iPhone≠Wide 시작점 차이 제거.
    private func migratePlaceSpeedsIfNeeded() {
        let ver = UserDefaults.standard.integer(forKey: placesScaleKey)
        guard ver != OsmoStickSpeed.scaleVersion else { return }
        for i in places.indices {
            var place = places[i]
            for j in place.slots.indices {
                place.slots[j].speedTier = OsmoStickSpeed.startTier
            }
            places[i] = place
        }
        UserDefaults.standard.set(OsmoStickSpeed.scaleVersion, forKey: placesScaleKey)
        persistMeta()
    }

    private func persistMeta() {
        if let data = try? JSONEncoder().encode(places) {
            UserDefaults.standard.set(data, forKey: listKey)
        }
        UserDefaults.standard.set(currentPlaceId, forKey: currentKey)
    }

    /// 지금 칸 상태를 현재 장소에 덮어씀(앱만).
    func saveCurrent(from slots: [NdiControlSlotModel], nameOverride: String? = nil) {
        guard let i = places.firstIndex(where: { $0.id == currentPlaceId }) else { return }
        if let nameOverride {
            let t = nameOverride.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { places[i].name = String(t.prefix(32)) }
        }
        places[i].slots = slots.map { $0.makeSnapshot() }
        places[i].updatedAt = Date().timeIntervalSince1970
        persistMeta()
        note = "장소 「\(places[i].name)」 앱에 저장"
    }

    /// 새 장소로 현재 세팅 복제 저장 후 선택.
    func saveAsNew(name: String, from slots: [NdiControlSlotModel]) {
        var place = NdiPlaceProfile.blank(name: name.isEmpty ? "새 장소" : name)
        place.slots = slots.map { $0.makeSnapshot() }
        places.append(place)
        currentPlaceId = place.id
        persistMeta()
        note = "장소 「\(place.name)」 새로 저장"
    }

    /// 장소 고르고 칸에 적용(NDI 수신만 앱에서 다시 붙임. 기기 프리셋 안 씀).
    func selectPlace(_ id: String, applyTo slots: [NdiControlSlotModel]) {
        guard let place = places.first(where: { $0.id == id }) else { return }
        // 바꾸기 전 현재 장소 자동 저장
        if currentPlace != nil {
            saveCurrent(from: slots)
        }
        currentPlaceId = id
        persistMeta()
        for (idx, slot) in slots.enumerated() {
            let snap = idx < place.slots.count ? place.slots[idx] : NdiSlotSnapshot.empty(index: idx)
            slot.applySnapshot(snap)
        }
        note = "장소 「\(place.name)」 선택"
    }

    func renameCurrent(_ name: String) {
        guard let i = places.firstIndex(where: { $0.id == currentPlaceId }) else { return }
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        places[i].name = String(t.prefix(32))
        persistMeta()
        note = "장소 이름 「\(places[i].name)」"
    }

    func setControlLabel(_ label: String) {
        guard let i = places.firstIndex(where: { $0.id == currentPlaceId }) else { return }
        places[i].controlLabel = String(label.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
        persistMeta()
    }

    func deletePlace(_ id: String, applyTo slots: [NdiControlSlotModel]) {
        guard places.count > 1 else {
            note = "장소가 하나뿐이라 지울 수 없음"
            return
        }
        places.removeAll { $0.id == id }
        if currentPlaceId == id {
            currentPlaceId = places[0].id
            let place = places[0]
            for (idx, slot) in slots.enumerated() {
                let snap = idx < place.slots.count ? place.slots[idx] : NdiSlotSnapshot.empty(index: idx)
                slot.applySnapshot(snap)
            }
        }
        persistMeta()
        note = "장소 삭제 · 지금 「\(currentName)」"
    }

    /// 앱 기동 시 현재 장소를 칸에 반영.
    func applyCurrent(to slots: [NdiControlSlotModel]) {
        guard let place = currentPlace else { return }
        for (idx, slot) in slots.enumerated() {
            let snap = idx < place.slots.count ? place.slots[idx] : NdiSlotSnapshot.empty(index: idx)
            slot.applySnapshot(snap)
        }
    }
}
