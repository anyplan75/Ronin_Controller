import Foundation

/// 로닌 보드(C3) 펌웨어 버전에 따라 달라지는 것을 한곳에 모읍니다.
/// RoninControl 과 Smart Control - RONIN 이 같은 파일을 씁니다.
enum BoardFirmware {
    /// 두 앱에 들어 있는 C3 펌웨어 버전입니다. OLED(RS2)와 RMSID(SC)가 같습니다.
    static let c3 = "1.0.112"

    /// "1.0.112" → [1, 0, 112]. 읽을 수 없으면 nil 입니다.
    static func numbers(_ version: String) -> [Int]? {
        let parts = version.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".", omittingEmptySubsequences: false)
        let values = parts.compactMap { Int($0) }
        return values.count == parts.count && values.count == 3 && values.allSatisfy { $0 >= 0 } ? values : nil
    }

    /// `version` 이 `other` 보다 옛 버전인지. 둘 중 하나라도 읽을 수 없으면 nil 입니다.
    static func isOlder(_ version: String, than other: String) -> Bool? {
        guard let a = numbers(version), let b = numbers(other) else { return nil }
        return a.lexicographicallyPrecedes(b)
    }

    /// 앱에 든 펌웨어를 올려도 되는지. 보드가 확실히 더 옛 버전일 때만 true 입니다.
    /// 같거나 새 버전이거나 버전을 모르면 올리지 않습니다. 옛 버전으로 되돌리는 일은 없습니다.
    static func canRaise(from current: String, to bundled: String) -> Bool {
        isOlder(current, than: bundled) == true
    }

    /// 절대각 명령 한 번에 보드가 쓰는 시간(초). 1.0.111 부터 0.2초이고, 그 전과 모르는 버전은 0.8초로 봅니다.
    static func moveSeconds(_ version: String) -> Double {
        isOlder(version, than: "1.0.111") == false ? 0.2 : 0.8
    }

    /// 새 각도를 받은 횟수를 알려 주는지(1.0.112 부터).
    static func countsAngles(_ version: String) -> Bool {
        isOlder(version, than: "1.0.112") == false
    }
}

/// 요(롤) 부호입니다. SC 만 뒤집어 RS2 와 같은 쪽으로 기울게 합니다(#34).
///
/// 뒤집는 곳은 한 군데여야 합니다. 1.0.110 까지는 보드가, 1.0.111 부터는 앱이 뒤집습니다.
/// 앱에서는 요를 보내거나 받을 때 모두 여기를 거칩니다.
enum RoninRollSign {
    /// 보드로 보낼 요. SC 보드의 버전을 아직 모르면 반대로 돌 수 있어 nil(보내지 않음)입니다.
    static func wire(_ roll: Double, slot: C3Slot?, firmware: String) -> Double? {
        guard slot == .rmsid, roll != 0 else { return roll }
        guard let boardFlips = BoardFirmware.isOlder(firmware, than: "1.0.111") else { return nil }
        return boardFlips ? roll : -roll
    }

    /// 짐벌이 잰 요를 앱의 방향으로 바꿉니다. 보드는 잰 값을 뒤집지 않으므로 버전과 상관없습니다.
    static func measured(_ roll: Double, slot: C3Slot?) -> Double {
        slot == .rmsid ? -roll : roll
    }
}

/// 보드가 잰 각도를 앱 각도로 쓸지와 0 점 보정값입니다. 보드마다 따로 기억합니다.
///
/// 절대각 명령의 0 과 보드가 잰 0 이 같은지는 실기로 확인하지 못했습니다.
/// 다르면 설정에서 보정하거나 끌 수 있습니다.
struct RoninAngleTrust: Codable, Equatable {
    var enabled = true
    var pan = 0.0
    var tilt = 0.0
    var roll = 0.0

    var isShifted: Bool { pan != 0 || tilt != 0 || roll != 0 }

    /// 보드가 잰 각도를 앱의 방향과 0 점에 맞춥니다.
    func corrected(_ report: RoninReportedAngle, slot: C3Slot?) -> RoninReportedAngle {
        func shift(_ value: Double, _ zero: Double) -> Double {
            let turned = (value - zero).remainder(dividingBy: 360)
            return (turned * 10).rounded() / 10
        }
        var next = report
        next.angle = RoninAngle(
            pan: shift(report.angle.pan, pan),
            tilt: shift(report.angle.tilt, tilt),
            roll: shift(RoninRollSign.measured(report.angle.roll, slot: slot), roll)
        )
        return next
    }

    /// 홈에서 본 차이만큼 0 점을 옮깁니다.
    mutating func absorb(_ gap: RoninAngle) {
        pan += gap.pan
        tilt += gap.tilt
        roll += gap.roll
    }

    private static func key(_ board: UUID) -> String { "roninAngleTrust.\(board.uuidString)" }

    static func load(_ board: UUID, from store: UserDefaults = .standard) -> RoninAngleTrust {
        guard let data = store.data(forKey: key(board)),
              let saved = try? JSONDecoder().decode(RoninAngleTrust.self, from: data) else { return RoninAngleTrust() }
        return saved
    }

    func save(_ board: UUID, to store: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        store.set(data, forKey: Self.key(board))
    }
}
