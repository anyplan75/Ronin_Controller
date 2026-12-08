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
            presets = (1...6).map {
                PosePreset(id: "p\($0)", title: "P\($0)", note: "빈 자리")
            }
        }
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
