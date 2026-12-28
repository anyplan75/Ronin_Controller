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

    var canSend: Bool { online && commandsAllowed && wrongBoard.isEmpty }
}

/// 조종 로직이 보드에 부탁하는 일입니다. 시험에서는 가짜로 바꿔 끼워 실제 장비에 닿지 않게 합니다.
@MainActor
protocol RoninMotionOutput: AnyObject {
    func linkFlags(_ slot: C3Slot) -> RoninLinkFlags
    func reconnect(_ slot: C3Slot)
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

/// RS2 보드와 SC 보드 두 대의 연결을 맡습니다. 조명·고프로 보드는 이 앱에 없습니다.
/// 명령을 만드는 코드는 RoninControl 과 같은 `RoninBoardCommanding` 입니다.
@MainActor
final class RoninLinkStore: ObservableObject, RoninBoardCommanding, RoninMotionOutput {
    static let slots: [C3Slot] = [.oled, .rmsid]

    @Published private(set) var boards: [C3BoardRecord]
    @Published private(set) var log: [String] = []
    var lastRoninPrepareAt: [UUID: Date] = [:]
    var onGimbalRemembered: (() -> Void)?

    private let bag = C3SocketBag()
    private var bagWatch: AnyCancellable?
    private var lastOfflineNote = Date.distantPast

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
        boards = Self.slots.map { slot in
            C3BoardRecord(
                id: Self.boardId(slot),
                name: slot.listTitle,
                job: C3Job.ronin.rawValue,
                slot: slot.rawValue,
                linkMode: (Self.offlineCheck ? BoardLane.usb : BoardLane.lan).rawValue
            )
        }
        bagWatch = bag.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    /// 보드 자리마다 번호가 늘 같아야 저장한 설정과 연결이 섞이지 않습니다.
    static func boardId(_ slot: C3Slot) -> UUID {
        slot == .rmsid
            ? UUID(uuidString: "5C000000-0000-4000-8000-000000000154")!
            : UUID(uuidString: "5C000000-0000-4000-8000-000000000152")!
    }

    func board(_ slot: C3Slot) -> C3BoardRecord {
        boards.first { $0.boardSlot == slot } ?? boards[0]
    }

    func socket(_ slot: C3Slot) -> C3JobSocket { bag.socket(for: Self.boardId(slot)) }

    /// 저장해 둔 주소·연결 방식을 적용합니다. 바뀐 보드만 끊습니다.
    func configure(_ slot: C3Slot, host: String, linkMode: String, gimbalName: String) {
        guard let index = boards.firstIndex(where: { $0.boardSlot == slot }) else { return }
        var next = boards[index]
        next.lanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        next.linkMode = Self.offlineCheck ? BoardLane.usb.rawValue : linkMode
        next.gimbalName = gimbalName
        let moved = next.socketHost != boards[index].socketHost || next.link != boards[index].link
        if next != boards[index] { boards[index] = next }
        if moved { bag.disconnect(next.id) }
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
        onGimbalRemembered?()
    }

    // MARK: - RoninMotionOutput

    func linkFlags(_ slot: C3Slot) -> RoninLinkFlags {
        let board = board(slot)
        let sock = bag.socket(for: board.id)
        let reported = sock.lastSlot
        return RoninLinkFlags(
            online: sock.state == .online,
            connecting: sock.state == .connecting,
            bleLinked: sock.bleLinked,
            limitHome: sock.limitHome,
            limitHomeCool: sock.limitHomeCool,
            limitHomeKind: sock.limitHomeKind,
            gimbalName: sock.pairedName.isEmpty ? board.gimbalName : sock.pairedName,
            commandsAllowed: board.link.shoots,
            wrongBoard: reported.isEmpty || reported == slot.rawValue ? "" : (C3Slot.from(text: reported)?.boardTitle ?? reported)
        )
    }

    func reconnect(_ slot: C3Slot) {
        let board = board(slot)
        guard board.link.shoots else {
            noteOffline("\(slot.boardTitle) 은 USB 점검 상태라 붙지 않습니다.")
            return
        }
        bag.socket(for: board.id).connect(board)
    }
}
