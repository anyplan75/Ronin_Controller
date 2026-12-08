import Combine
import Foundation

/// 한 칸(카메라 1대)의 연결·프리셋·스틱 상태.
@MainActor
final class NdiControlSlotModel: ObservableObject {
    let index: Int
    let session: PhoneCamSession

    struct PosePreset: Identifiable, Codable, Equatable {
        var id: String
        var title: String
        /// 자리: 수신 측 자세 복원 키. soft/hard 실측 전 라벨만.
        var note: String
    }

    @Published var presets: [PosePreset]
    @Published var selectedPresetId: String?

    private let presetsKey: String

    init(index: Int) {
        self.index = index
        self.session = PhoneCamSession()
        self.presetsKey = "[로닌컨트롤]_ndi_ctrl_presets_\(index)"
        if let data = UserDefaults.standard.data(forKey: presetsKey),
           let decoded = try? JSONDecoder().decode([PosePreset].self, from: data),
           !decoded.isEmpty {
            presets = decoded
        } else {
            presets = Self.makePresets(count: 8)
        }
    }

    private static func makePresets(count: Int) -> [PosePreset] {
        (1...count).map { PosePreset(id: "p\($0)", title: "P\($0)", note: "빈 자리") }
    }

    /// 넓은 이름 칸용(부족분만 채움, 줄이지는 않음).
    func ensurePresetCount(_ count: Int) {
        guard presets.count < count else { return }
        let start = presets.count + 1
        for i in start...count {
            presets.append(PosePreset(id: "p\(i)", title: "P\(i)", note: "빈 자리"))
        }
        savePresets()
    }

    func renamePreset(_ id: String, title: String) {
        guard let i = presets.firstIndex(where: { $0.id == id }) else { return }
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        presets[i].title = t.isEmpty ? "P\(i + 1)" : String(t.prefix(16))
        savePresets()
    }

    func savePresets() {
        if let data = try? JSONEncoder().encode(presets) {
            UserDefaults.standard.set(data, forKey: presetsKey)
        }
    }

    /// 현재 연결 메모를 프리셋에 저장(자세 숫자는 자리).
    func capturePreset(_ id: String) {
        guard let i = presets.firstIndex(where: { $0.id == id }) else { return }
        let host = session.deviceName.isEmpty ? session.detail : session.deviceName
        presets[i].note = "저장 \(host) · \(session.ndiName.isEmpty ? "NDI—" : session.ndiName)"
        selectedPresetId = id
        savePresets()
        session.lastCommandNote = "프리셋 \(presets[i].title) 저장(자리)"
    }

    func recallPreset(_ id: String) {
        selectedPresetId = id
        // 자세 복원 프로토콜은 자리. 지금은 제자리만 보냄.
        session.recenter()
        if let p = presets.first(where: { $0.id == id }) {
            session.lastCommandNote = "프리셋 \(p.title) 호출(제자리·자리)"
        }
    }
}
