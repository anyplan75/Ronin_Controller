import Foundation

/// 화면의 로닌 한 칸입니다. 첫째는 RS2, 둘째는 SC 로 정해져 있고, 셋째는 기종을 골라 추가합니다.
/// 저장 이름(rawValue)은 두 칸이던 때와 같아서, 예전에 저장한 값을 그대로 읽습니다.
enum RoninBay: String, CaseIterable, Identifiable {
    case first = "oled"
    case second = "rmsid"
    case third

    var id: String { rawValue }

    /// 정해진 기종. 셋째 칸은 등록할 때 고르므로 nil 입니다.
    var fixedKind: C3Slot? {
        switch self {
        case .first: return .oled
        case .second: return .rmsid
        case .third: return nil
        }
    }

    /// 칸마다 번호가 늘 같아야 저장한 설정과 연결이 섞이지 않습니다.
    var boardId: UUID {
        switch self {
        case .first: return UUID(uuidString: "5C000000-0000-4000-8000-000000000152")!
        case .second: return UUID(uuidString: "5C000000-0000-4000-8000-000000000154")!
        case .third: return UUID(uuidString: "5C000000-0000-4000-8000-000000000003")!
        }
    }

    /// 탭과 단추에 쓰는 짧은 이름입니다.
    var shortTitle: String {
        switch self {
        case .first: return "RS2"
        case .second: return "SC"
        case .third: return "로닌 3"
        }
    }

    var tabTitle: String { fixedKind?.roleTitle ?? shortTitle }

    func title(_ kind: C3Slot) -> String {
        fixedKind == nil ? "\(shortTitle) · \(kind == .rmsid ? "SC" : "RS2")" : kind.roleTitle
    }
}
