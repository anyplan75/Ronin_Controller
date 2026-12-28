import Combine
import Foundation

/// 화면과 조종 로직이 읽는 연결 상태 한 묶음입니다.
struct RoninLinkFlags: Equatable {
    /// 보드와 웹소켓이 열렸는지.
    var online = false
    var connecting = false
    /// 보드가 짐벌과 블루투스로 붙었는지. 이름만 보고 붙었다고 하지 않습니다.
    var bleLinked = false
    /// 보드가 한계에 닿아 스스로 제자리로 돌아가는 중인지.
    var limitHome = false
    var limitHomeCool = false
    /// 1=soft, 2=hard.
    var limitHomeKind = 0
    var gimbalName = ""
    /// 연결 방식이 명령을 보내도 되는 방식인지(USB 점검이면 false).
    var commandsAllowed = true
    /// 주소에 다른 보드가 붙어 있으면 그 보드 이름. 정상이면 빈 글자입니다.
    var wrongBoard = ""
    /// 주소에 같은 기종의 새 보드가 붙어 있어, 사용자가 확인하면 바꿔 등록할 수 있는지.
    var canReplaceBoard = false
    /// 기종이 같은 다른 보드일 수 있어 고유 번호를 기다리는 중인지. 그동안은 명령을 보내지 않습니다.
    var identifying = false
    /// 짐벌이 잰 각도와 마지막으로 끊긴 때. 앱이 셈한 각도를 믿어도 되는지 볼 때만 씁니다.
    var reported: RoninReportedAngle?
    var bleLostAt: Date?

    var canSend: Bool { online && commandsAllowed && wrongBoard.isEmpty && !identifying }
}

/// 조종 로직이 보드에 부탁하는 일입니다. 시험에서는 가짜로 바꿔 끼워 실제 장비에 닿지 않게 합니다.
@MainActor
protocol RoninMotionOutput: AnyObject {
    func linkFlags(_ bay: RoninBay) -> RoninLinkFlags
    func reconnect(_ bay: RoninBay)
    func note(_ text: String)
    func nudgeRonin(yaw: Double, pitch: Double, quiet: Bool, home: Bool, boardId: UUID?, roll: Double) async
    func holdRoninRate(panDps: Double, pitchDps: Double, rollDps: Double, boardId: UUID?) async
    func stopRonin(boardId: UUID?, quiet: Bool) async
    func zoomRonin(speed: Int, boardId: UUID?, quiet: Bool) async
    func prepareRonin(boardId: UUID?, quiet: Bool, force: Bool) async
    func refreshRoninBleStatus(boardId: UUID?) async
    func fetchRoninRuntimeConfig(boardId: UUID?) async -> RoninRuntimeConfig?
    func applyRoninRuntimeConfig(_ cfg: RoninRuntimeConfig, boardId: UUID?, persist: Bool) async -> String
}

/// 주소에 붙은 보드가 이 칸에 등록한 그 보드인지 가립니다.
struct RoninBoardCheck: Equatable {
    var wrongBoard = ""
    var canReplace = false
    var identifying = false

    struct Other {
        var title: String
        var kind: C3Slot
        var mac: String
    }

    /// 와이파이가 꺼진 보드는 0 으로 채운 번호를 줍니다. 그런 번호로는 가리지 않습니다.
    static func usable(_ mac: String) -> Bool {
        BoardMac.isFull(mac) && mac.contains { $0.isHexDigit && $0 != "0" }
    }

    static func run(kind: C3Slot, savedMac: String, reportedSlot: String, reportedMac: String, others: [Other]) -> RoninBoardCheck {
        if !reportedSlot.isEmpty, reportedSlot != kind.rawValue {
            return RoninBoardCheck(wrongBoard: C3Slot.from(text: reportedSlot)?.boardTitle ?? reportedSlot)
        }
        if reportedMac.isEmpty {
            // 처음 붙는 보드라도, 같은 기종이 또 있으면 어느 쪽인지 알 때까지 기다립니다.
            return RoninBoardCheck(identifying: !savedMac.isEmpty || others.contains { $0.kind == kind })
        }
        guard usable(reportedMac), !BoardMac.same(savedMac, reportedMac) else { return RoninBoardCheck() }
        if let owner = others.first(where: { BoardMac.same($0.mac, reportedMac) }) {
            return RoninBoardCheck(wrongBoard: "\(owner.title) 칸의")
        }
        if savedMac.isEmpty { return RoninBoardCheck() }
        return RoninBoardCheck(wrongBoard: "다른 \(kind.boardTitle)", canReplace: true)
    }
}

/// 등록한 로닌 보드(최대 세 대)의 연결을 맡습니다. 조명·고프로 보드는 이 앱에 없습니다.
/// 명령을 만드는 코드는 RoninControl 과 같은 `RoninBoardCommanding` 입니다.
@MainActor
final class RoninLinkStore: ObservableObject, RoninBoardCommanding, RoninMotionOutput {
    @Published private(set) var boards: [C3BoardRecord] = []
    @Published private(set) var log: [String] = []
    var lastRoninPrepareAt: [UUID: Date] = [:]
    /// 짐벌 이름이나 보드 고유 번호를 새로 알게 됐을 때. 저장은 `RoninDesk` 가 합니다.
    var onRemembered: ((RoninBay) -> Void)?

    private let bag = C3SocketBag()
    private var bagWatch: AnyCancellable?
    private var lastOfflineNote = Date.distantPast
    private var learnQueued = false

    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    /// 화면 확인용. 디버그 빌드에서 이 환경값이 있으면 보드에 절대 붙지 않습니다.
    static let offlineCheck: Bool = {
        #if DEBUG
        return ProcessInfo.processInfo.environment["SMART_RONIN_OFFLINE"] == "1"
        #else
        return false
        #endif
    }()

    init() {
        bagWatch = bag.objectWillChange.sink { [weak self] _ in
            guard let self else { return }
            self.objectWillChange.send()
            self.queueLearning()
        }
    }

    func board(_ bay: RoninBay) -> C3BoardRecord? { boards.first { $0.id == bay.boardId } }

    func socket(_ bay: RoninBay) -> C3JobSocket { bag.socket(for: bay.boardId) }

    /// 저장해 둔 기종·주소·연결 방식을 적용합니다. 바뀐 보드만 끊고, 끊었으면 true 를 돌려줍니다.
    @discardableResult
    func configure(_ bay: RoninBay, kind: C3Slot, setup: RoninSlotSetup) -> Bool {
        let next = C3BoardRecord(
            id: bay.boardId,
            name: bay.title(kind),
            job: C3Job.ronin.rawValue,
            slot: kind.rawValue,
            linkMode: Self.offlineCheck ? BoardLane.usb.rawValue : setup.linkMode,
            lanHost: setup.host.trimmingCharacters(in: .whitespacesAndNewlines),
            wifiMac: setup.boardMac ?? "",
            gimbalName: setup.gimbalName
        )
        guard let index = boards.firstIndex(where: { $0.id == next.id }) else {
            boards.append(next)
            return true
        }
        let old = boards[index]
        guard old != next else { return false }
        boards[index] = next
        // 고유 번호를 비운 것은 새 보드로 다시 알아보라는 뜻이라, 이때도 새로 붙습니다.
        let forgot = !old.wifiMac.isEmpty && next.wifiMac.isEmpty
        guard old.socketHost != next.socketHost || old.link != next.link || old.slot != next.slot || forgot else { return false }
        forget(next.id)
        return true
    }

    func remove(_ bay: RoninBay) {
        boards.removeAll { $0.id == bay.boardId }
        forget(bay.boardId)
    }

    private func forget(_ id: UUID) {
        bag.disconnect(id)
        lastRoninPrepareAt[id] = nil
    }

    // MARK: - 보드 알아보기

    private func check(_ board: C3BoardRecord) -> RoninBoardCheck {
        let sock = bag.socket(for: board.id)
        // 끊었다 새로 붙는 동안 남아 있는 옛 보드의 번호는 쓰지 않습니다.
        let live = sock.boardId == board.id
        return RoninBoardCheck.run(
            kind: board.boardSlot ?? .oled,
            savedMac: board.wifiMac,
            reportedSlot: live ? sock.lastSlot : "",
            reportedMac: live ? sock.wifiMac : "",
            others: boards.filter { $0.id != board.id }.map {
                .init(title: $0.name, kind: $0.boardSlot ?? .oled, mac: $0.wifiMac)
            }
        )
    }

    private func queueLearning() {
        guard !learnQueued else { return }
        learnQueued = true
        Task { [weak self] in
            self?.learnQueued = false
            self?.learnBoards()
        }
    }

    /// 처음 붙은 보드의 고유 번호를 그 칸에 적어 둡니다. 다음부터는 같은 주소에 다른 보드가 와도 알아챕니다.
    private func learnBoards() {
        for bay in RoninBay.allCases {
            guard let index = boards.firstIndex(where: { $0.id == bay.boardId }), boards[index].wifiMac.isEmpty else { continue }
            let sock = bag.socket(for: bay.boardId)
            guard sock.boardId == bay.boardId, !sock.lastSlot.isEmpty, RoninBoardCheck.usable(sock.wifiMac),
                  check(boards[index]).wrongBoard.isEmpty else { continue }
            boards[index].wifiMac = BoardMac.normalize(sock.wifiMac)
            onRemembered?(bay)
        }
    }

    /// 같은 이름의 짐벌을 쓰는 다른 칸. 설정 화면에서 헷갈리지 않게 알려 줍니다.
    func gimbalUser(_ name: String, except bay: RoninBay) -> String? {
        boards.first { $0.id != bay.boardId && !name.isEmpty && $0.gimbalName == name }?.name
    }

    // MARK: - RoninBoardCommanding

    func roninBoard(_ boardId: UUID?) -> C3BoardRecord? {
        boards.first { $0.id == boardId }
    }

    func c3Socket(for board: C3BoardRecord) -> C3JobSocket { bag.socket(for: board.id) }

    func note(_ text: String) {
        log.insert("\(Self.stamp.string(from: Date()))  \(text)", at: 0)
        if log.count > 40 { log.removeLast(log.count - 40) }
    }

    func noteOffline(_ text: String) {
        if Date().timeIntervalSince(lastOfflineNote) < 2 { return }
        lastOfflineNote = Date()
        note(text)
    }

    func rememberGimbalName(_ id: UUID, _ name: String) {
        guard !name.isEmpty, let index = boards.firstIndex(where: { $0.id == id }),
              boards[index].gimbalName != name else { return }
        boards[index].gimbalName = name
        if let bay = RoninBay.allCases.first(where: { $0.boardId == id }) { onRemembered?(bay) }
    }

    // MARK: - RoninMotionOutput

    func linkFlags(_ bay: RoninBay) -> RoninLinkFlags {
        guard let board = board(bay) else { return RoninLinkFlags(commandsAllowed: false) }
        let sock = bag.socket(for: board.id)
        let check = check(board)
        return RoninLinkFlags(
            online: sock.state == .online,
            connecting: sock.state == .connecting,
            bleLinked: sock.bleLinked,
            limitHome: sock.limitHome,
            limitHomeCool: sock.limitHomeCool,
            limitHomeKind: sock.limitHomeKind,
            gimbalName: sock.pairedName.isEmpty ? board.gimbalName : sock.pairedName,
            commandsAllowed: board.link.shoots,
            wrongBoard: check.wrongBoard,
            canReplaceBoard: check.canReplace,
            identifying: check.identifying,
            reported: reportedAngle(sock, slot: board.boardSlot),
            bleLostAt: sock.bleLostAt
        )
    }

    /// SC 는 요 명령을 뒤집어 보내므로, 짐벌이 잰 요도 같은 방향으로 되돌려 앱 각도와 견줍니다.
    private func reportedAngle(_ sock: C3JobSocket, slot: C3Slot?) -> RoninReportedAngle? {
        guard var reported = sock.reportedAngle else { return nil }
        reported.angle.roll = RoninRollSign.wire(reported.angle.roll, slot: slot)
        return reported
    }

    func reconnect(_ bay: RoninBay) {
        guard let board = board(bay) else { return }
        guard board.link.shoots else {
            noteOffline("\(board.name) 은 USB 점검 상태라 붙지 않습니다.")
            return
        }
        bag.socket(for: board.id).connect(board)
    }
}
