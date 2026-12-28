import Foundation

/// 보드로 나가는 요(롤) 부호입니다. SC 만 뒤집어 RS2 와 같은 쪽으로 기울게 합니다(#34).
/// 보드 펌웨어는 뒤집지 않으므로, 뒤집는 곳은 여기 한 곳뿐이어야 합니다.
enum RoninRollSign {
    static func wire(_ roll: Double, slot: C3Slot?) -> Double {
        slot == .rmsid ? -roll : roll
    }
}

/// 로닌 보드(OLED C3=RS2 · RMSID C3=SC)에 명령을 보내는 공통 코드입니다.
/// RoninControl 의 `Studio` 와 Smart Control - RONIN 의 `RoninLinkStore` 가 같이 씁니다.
/// 보드와 주고받는 말(프로토콜)을 고칠 때는 여기 한 곳만 고칩니다.
@MainActor
protocol RoninBoardCommanding: AnyObject {
    /// 보드별 마지막 준비(prepare) 시각. 60초 안에 다시 준비하지 않으려고 적어 둡니다.
    var lastRoninPrepareAt: [UUID: Date] { get set }
    /// 번호로 보드를 찾습니다. nil 이면 앱이 정한 기본 로닌 보드입니다.
    func roninBoard(_ boardId: UUID?) -> C3BoardRecord?
    func c3Socket(for board: C3BoardRecord) -> C3JobSocket
    func note(_ text: String)
    func noteOffline(_ text: String)
    func rememberGimbalName(_ id: UUID, _ name: String)
}

extension RoninBoardCommanding {
    /// RS2 줌(다이얼). speed +줌인 / -줌아웃 / 0멈춤. SC 보드는 자리만(거부 안내).
    func zoomRonin(speed: Int, boardId: UUID? = nil, quiet: Bool = false) async {
        guard let board = roninBoard(boardId) else {
            noteOffline("줌은 로닌용 OLED C3(RS2) 가 블루투스로 보냅니다. 보드 자리를 먼저 맞추세요.")
            return
        }
        if board.boardSlot == .rmsid {
            if !quiet {
                note("SC 줌은 아직 없습니다. 자리만 두었고, 지금은 RS2 줌만 씁니다.")
            }
            return
        }
        guard board.link.shoots else {
            noteOffline("\(board.listTitle) 은 USB 점검입니다. 줌을 보내지 않았습니다.")
            return
        }
        if !(await c3Socket(for: board).ensureOnline(board)) {
            if !quiet { note("\(board.listTitle) 에 붙지 못했습니다. \(board.socketHost):82") }
            return
        }
        let payload: [String: Any] = ["op": "ronin", "action": "zoom", "speed": speed]
        if quiet {
            _ = await c3Socket(for: board).fire(payload)
            return
        }
        let result = await c3Socket(for: board).command(payload, timeout: 2)
        note(result.sent ? result.reason : "\(board.listTitle) 에 줌을 보내지 않았습니다. \(result.reason)")
    }

    /// 짐벌 BLE 붙음 여부·이름을 hello/status 로 갱신(패드 표시용).
    func refreshRoninBleStatus(boardId: UUID? = nil) async {
        guard let board = roninBoard(boardId) else { return }
        let sock = c3Socket(for: board)
        if sock.state != .online {
            if !(await sock.ensureOnline(board)) { return }
        }
        _ = await sock.fire(["op": "ronin", "action": "status"])
    }

    /// 시작 초기화: stop → prepare. 같은 보드 60초 안 재prepare 생략.
    func prepareRonin(boardId: UUID? = nil, quiet: Bool = false, force: Bool = false) async {
        guard let board = roninBoard(boardId) else {
            if !quiet { noteOffline("로닌용 OLED/RMSID C3 를 먼저 등록하세요.") }
            return
        }
        guard board.link.shoots else {
            if !quiet { noteOffline("\(board.listTitle) 은 USB 점검입니다.") }
            return
        }
        if !force, let last = lastRoninPrepareAt[board.id], Date().timeIntervalSince(last) < 60 {
            return
        }
        if !(await c3Socket(for: board).ensureOnline(board)) {
            if !quiet { note("\(board.listTitle) 에 붙지 못했습니다. \(board.socketHost):82") }
            return
        }
        _ = await c3Socket(for: board).fire(["op": "ronin", "action": "stop"])
        let result = await c3Socket(for: board).command(["op": "ronin", "action": "prepare"], timeout: 4)
        lastRoninPrepareAt[board.id] = Date()
        if !quiet {
            note(result.sent ? result.reason : "\(board.listTitle) 준비를 보내지 못했습니다. \(result.reason)")
        }
    }

    /// SC Force: 패드 누름 유지 속도(°/s). SC는 UDP 8282 바이너리, RS2는 WS.
    /// 손 떼면 stopRonin. 절대홈·soft 가드는 보드 FW. 끊김 시 보드가 재페어·깨우기.
    func holdRoninRate(panDps: Double, pitchDps: Double, rollDps: Double = 0, boardId: UUID? = nil) async {
        guard let board = roninBoard(boardId) else { return }
        guard board.link.shoots else { return }
        if board.boardSlot == .rmsid {
            // 저지연 패드: WS fire 대신 UDP rate. ensureOnline은 최초 1회만(페어·상태용).
            // SC 요(roll)만 부호 반전(#34). 팬·틸트는 그대로. FW RMSID 반전은 두지 않음(이중 반전 금지).
            _ = await c3Socket(for: board).ensureOnline(board)
            RoninUdp.sendRate(host: board.socketHost, panDps: panDps, pitchDps: pitchDps, rollDps: RoninRollSign.wire(rollDps, slot: board.boardSlot))
            return
        }
        if !(await c3Socket(for: board).ensureOnline(board)) { return }
        var payload: [String: Any] = [
            "op": "ronin",
            "action": "rate",
            "pan": panDps,
            "pitch": pitchDps,
        ]
        if rollDps != 0 { payload["roll"] = rollDps }
        _ = await c3Socket(for: board).fire(payload)
    }

    /// 패드에서 손 뗄 때: 대기열 비움 + 스틱 중립. SC는 UDP STOP.
    func stopRonin(boardId: UUID? = nil, quiet: Bool = true) async {
        guard let board = roninBoard(boardId) else { return }
        guard board.link.shoots else { return }
        if board.boardSlot == .rmsid {
            RoninUdp.sendStop(host: board.socketHost)
            // WS stop도 한 번(대기열·hold 정리). 실패해도 UDP STOP은 이미 감.
            if await c3Socket(for: board).ensureOnline(board) {
                _ = await c3Socket(for: board).fire(["op": "ronin", "action": "stop"])
            }
            return
        }
        if !(await c3Socket(for: board).ensureOnline(board)) { return }
        let payload: [String: Any] = ["op": "ronin", "action": "stop"]
        if quiet {
            _ = await c3Socket(for: board).fire(payload)
            return
        }
        let result = await c3Socket(for: board).command(payload, timeout: 2)
        if !result.ack { note(result.sent ? result.reason : "로닌 정지를 보내지 못했습니다.") }
    }

    /// 모터 절전·일시정지 후 깨우기(prepare=follow·깨우기 경로). SC Force 유지.
    func wakeRonin(boardId: UUID? = nil) async {
        guard let board = roninBoard(boardId) else {
            noteOffline("깨우기는 로닌용 C3 가 필요합니다.")
            return
        }
        if !(await c3Socket(for: board).ensureOnline(board)) {
            note("\(board.listTitle) 에 붙지 못했습니다. \(board.socketHost):82")
            return
        }
        let result = await c3Socket(for: board).command(["op": "ronin", "action": "wake"], timeout: 4)
        note(result.sent ? result.reason : "깨우기를 보내지 못했습니다. \(result.reason)")
        _ = await c3Socket(for: board).command(["op": "ronin", "action": "status"], timeout: 2)
    }

    /// 화면의 팬·틸트입니다. 오프라인이면 붙인 뒤 바로 명령을 보냅니다. 「지금 연결」을 다시 누르지 않습니다.
    /// - pan: 좌우(팬). 예전 인자 이름 yaw 는 호환용이며 팬으로 보냅니다.
    /// - roll: 요(롤 모터). 팬과 다릅니다.
    func nudgeRonin(yaw: Double, pitch: Double, quiet: Bool = false, home: Bool = false, boardId: UUID? = nil, roll: Double = 0) async {
        guard let board = roninBoard(boardId) else {
            noteOffline("짐벌은 로닌용 OLED/RMSID C3 가 블루투스로 움직입니다. 보드 자리를 먼저 맞추세요.")
            return
        }
        guard board.link.shoots else {
            noteOffline("\(board.listTitle) 은 USB 점검입니다. 팬과 틸트를 보내지 않았습니다.")
            return
        }
        if !(await c3Socket(for: board).ensureOnline(board)) {
            if !quiet { note("\(board.listTitle) 에 붙지 못했습니다. \(board.socketHost):82") }
            return
        }
        var payload: [String: Any] = ["op": "ronin", "pan": yaw, "yaw": yaw, "pitch": pitch]
        if roll != 0 {
            // SC 요만 부호 반전(#34). RS2는 그대로. FW쪽 RMSID 반전은 TF124에서 제거됨.
            payload["roll"] = RoninRollSign.wire(roll, slot: board.boardSlot)
        }
        if home { payload["home"] = true }
        // 연속 팬·틸트(quiet): ack 대기 없이 fire — 체감 <0.5s. 제자리·일반은 command.
        if quiet && !home {
            var sent = await c3Socket(for: board).fire(payload)
            if !sent {
                // TF124: 명령 드롭·잠깐 끊김 → 즉시 재연결 후 1회 재전송(끊김 우선).
                c3Socket(for: board).reconnectSoon()
                if await c3Socket(for: board).ensureOnline(board, timeout: 2.5) {
                    sent = await c3Socket(for: board).fire(payload)
                }
            }
            if !sent {
                note("\(board.listTitle) 에 팬·틸트를 보내지 못했습니다(오프라인).")
            }
            return
        }
        let result = await c3Socket(for: board).command(payload, timeout: home ? 4 : 2)
        if result.ack, !c3Socket(for: board).pairedName.isEmpty {
            rememberGimbalName(board.id, c3Socket(for: board).pairedName)
        }
        if result.ack {
            if home {
                note("\(board.listTitle) 이 로닌 제자리를 블루투스로 보냈다고 답했습니다.")
            } else if roll != 0 && yaw == 0 && pitch == 0 {
                note("\(board.listTitle) 이 요 \(Int(roll))° 를 블루투스로 받았다고 답했습니다.")
            } else {
                note("\(board.listTitle) 이 팬 \(Int(yaw))°, 틸트 \(Int(pitch))° 를 블루투스로 받았다고 답했습니다.")
            }
        } else {
            let hard = result.reason.contains("붙은 로닌") || result.reason.contains("붙지 못") || !result.sent
            if !quiet || hard {
                note(result.sent ? result.reason : "\(board.listTitle) 에 팬과 틸트를 보내지 않았습니다. \(result.reason)")
            }
        }
    }

    /// C3 런타임 한계·속도 불러오기(WS getConfig).
    func fetchRoninRuntimeConfig(boardId: UUID? = nil) async -> RoninRuntimeConfig? {
        guard let board = roninBoard(boardId) else { return nil }
        guard board.link.shoots else { return nil }
        if !(await c3Socket(for: board).ensureOnline(board)) { return nil }
        let sock = c3Socket(for: board)
        let result = await sock.command(["op": "ronin", "action": "getConfig"], timeout: 3)
        guard result.ack else { return nil }
        var cfg = RoninRuntimeConfig.defaults(for: board.boardSlot)
        cfg.apply(json: sock.lastAckObject)
        return cfg
    }

    /// 한계·속도 즉시적용. persist=true 면 NVS. SC는 UDP cfg도 한 번(저지연).
    func applyRoninRuntimeConfig(_ cfg: RoninRuntimeConfig, boardId: UUID? = nil, persist: Bool) async -> String {
        guard let board = roninBoard(boardId) else { return "로닌 C3 없음" }
        guard board.link.shoots else { return "USB 점검 모드 — 적용 안 함" }
        if !(await c3Socket(for: board).ensureOnline(board)) {
            return "\(board.listTitle) 연결 실패"
        }
        var next = cfg
        next.clampToCeilings()
        if board.boardSlot == .rmsid {
            RoninUdp.sendConfig(host: board.socketHost, cfg: next, persist: persist)
        }
        let sock = c3Socket(for: board)
        let result = await sock.command(next.wsPayload(persist: persist), timeout: 3)
        // setConfig ack에 fillConfig가 실려 옴 — 별도 getConfig 전에 반영.
        if result.ack, !sock.lastAckObject.isEmpty {
            var fromAck = next
            fromAck.apply(json: sock.lastAckObject)
            _ = fromAck
        }
        return result.sent ? result.reason : "적용 실패 · \(result.reason)"
    }

    /// 한 축 초단 시험(≤8°). 한바퀴 금지.
    func testRoninShort(axis: Int, dir: Int, deg: Double = 5, boardId: UUID? = nil) async -> String {
        guard let board = roninBoard(boardId) else { return "로닌 C3 없음" }
        if !(await c3Socket(for: board).ensureOnline(board)) {
            return "\(board.listTitle) 연결 실패"
        }
        let payload: [String: Any] = [
            "op": "ronin",
            "action": "testShort",
            "axis": axis,
            "dir": dir,
            "deg": min(5, max(1, deg)),
        ]
        let result = await c3Socket(for: board).command(payload, timeout: 2)
        return result.sent ? result.reason : "초단 실패 · \(result.reason)"
    }

    /// 요(롤 모터)만 보냅니다. 팬·틸트와 다른 축입니다.
    func nudgeRoninYaw(roll: Double, boardId: UUID? = nil, quiet: Bool = false) async {
        guard let board = roninBoard(boardId) else {
            noteOffline("요는 로닌용 C3 가 블루투스로 보냅니다. 보드 자리를 먼저 맞추세요.")
            return
        }
        guard board.link.shoots else {
            noteOffline("\(board.listTitle) 은 USB 점검입니다. 요를 보내지 않았습니다.")
            return
        }
        if !(await c3Socket(for: board).ensureOnline(board)) {
            if !quiet { note("\(board.listTitle) 에 붙지 못했습니다. \(board.socketHost):82") }
            return
        }
        // SC만 요 부호 반전(#34, 카메라가 보는 방향). RS2·PTZ 팬과 섞지 않음.
        let sendRoll = RoninRollSign.wire(roll, slot: board.boardSlot)
        let payload: [String: Any] = ["op": "ronin", "action": "yaw", "roll": sendRoll, "yaw": sendRoll]
        let result = await c3Socket(for: board).command(payload, timeout: quiet ? 1.5 : 4)
        if quiet && result.ack { return }
        note(result.sent ? result.reason : "\(board.listTitle) 에 요를 보내지 않았습니다. \(result.reason)")
    }

    /// C3 가 주변 로닌 블루투스 이름을 읽습니다.
    func scanRoninGimbals(_ boardId: UUID? = nil) async {
        guard let board = roninBoard(boardId) else {
            noteOffline("로닌용 OLED/RMSID C3 를 먼저 등록하세요.")
            return
        }
        if !(await c3Socket(for: board).ensureOnline(board)) {
            note("\(board.listTitle) 에 붙지 못했습니다. \(board.socketHost):82")
            return
        }
        let result = await c3Socket(for: board).command(["op": "scan"], timeout: 10)
        note(result.sent ? result.reason : "로닌 스캔을 보내지 못했습니다. \(result.reason)")
    }

    /// 고른 로닌 이름으로 C3 블루투스를 붙입니다.
    func pairRoninGimbal(name: String, id: String = "", boardId: UUID? = nil) async {
        guard let board = roninBoard(boardId) else {
            noteOffline("로닌용 OLED/RMSID C3 를 먼저 등록하세요.")
            return
        }
        if !(await c3Socket(for: board).ensureOnline(board)) {
            note("\(board.listTitle) 에 붙지 못했습니다. \(board.socketHost):82")
            return
        }
        var payload: [String: Any] = ["op": "pair", "name": name]
        if !id.isEmpty { payload["id"] = id }
        let result = await c3Socket(for: board).command(payload, timeout: 15)
        if result.ack {
            rememberGimbalName(board.id, c3Socket(for: board).pairedName.isEmpty ? name : c3Socket(for: board).pairedName)
        }
        note(result.sent ? result.reason : "로닌 붙이기를 보내지 못했습니다. \(result.reason)")
    }
}
