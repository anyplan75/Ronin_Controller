import Foundation

/// 프리셋 한 칸을 가리킵니다.
enum RoninPresetRef: Hashable {
    case fixed(Int)
    case move(StageMovePreset)
    case skill(RoninWalkSkill)
}

/// 패드에서 손가락이 시키는 방향입니다. 값은 -1~1 이고, 켜진 축만 움직입니다.
struct RoninStick: Equatable {
    var pan = 0.0
    var tilt = 0.0
    var roll = 0.0
    var panActive = false
    var tiltActive = false
    var rollActive = false

    static func circle(pan: Double, tilt: Double) -> RoninStick {
        RoninStick(pan: pan, tilt: tilt, panActive: true, tiltActive: true)
    }
    static func panOnly(_ sign: Double) -> RoninStick { RoninStick(pan: sign, panActive: true) }
    static func rollOnly(_ sign: Double) -> RoninStick { RoninStick(roll: sign, rollActive: true) }
}

/// 짐벌 한 대의 조종 로직입니다. 칸마다 하나씩 가져서 각도·한계·속도·프리셋이 섞이지 않습니다.
///
/// 숫자(속도·간격·여유 각도)는 RoninControl TF125 의 `StudioControlScreen` 과 같습니다.
/// 각도는 RoninControl 과 같은 `RoninAngleKeeper` 가 기억합니다. 정지해도 0 으로 되돌리지 않고,
/// 멈춘 뒤 보드가 새로 잰 각도로 맞춥니다. 그 전에는 저장과 패드를 막습니다. 정지와 홈은 언제나 바로 됩니다.
@MainActor
final class RoninMotionModel: ObservableObject, Identifiable {
    enum LimitSetup: Equatable { case idle, limits }

    let bay: RoninBay
    let kind: C3Slot
    let boardId: UUID
    let limits: StageAxisLimitsStore
    private unowned let out: RoninMotionOutput

    @Published private(set) var angle = RoninAngleKeeper()
    /// 보드가 잰 각도를 쓸지와 0 점 보정값. 칸마다 따로 저장합니다.
    @Published private(set) var trust = RoninAngleTrust()
    /// 앱이 아는 각도입니다. 움직이는 동안은 셈한 값, 멈춘 뒤에는 보드가 잰 값으로 맞춘 값입니다.
    var pose: RoninSoftAbsolute.Pose {
        .init(yaw: angle.estimate.pan, pitch: angle.estimate.tilt, roll: angle.estimate.roll)
    }
    /// 프리셋에 저장해도 되는지. 요 0 은 「요를 움직이지 않음」이라 몰라도 괜찮습니다.
    var poseKnown: Bool { angle.canSave && (angle.rollKnown || abs(angle.estimate.roll) < 0.05) }
    @Published private(set) var padMoving = false
    @Published private(set) var zoomDirection = 0
    @Published private(set) var running: RoninPresetRef?
    @Published private(set) var armed: RoninPresetRef?
    /// 마지막으로 부른 고정 프리셋. 다른 움직임이 시작되면 지웁니다.
    @Published private(set) var currentFixed: Int?
    @Published private(set) var limitSetup: LimitSetup = .idle
    @Published private(set) var presets = RoninFixedPreset.filled([])
    @Published private(set) var speedTier: SpeedTier = .normal
    /// 방금 일어난 일을 잠깐 보여 주는 글입니다.
    @Published private(set) var notice = ""
    /// 값이 바뀌면 화면의 손잡이를 가운데로 돌립니다(앱이 뒤로 갔을 때 등).
    @Published private(set) var releaseEpoch = 0

    /// 두 번 눌러야 실행할지. 잘못 눌러 짐벌이 도는 것을 막습니다.
    var twoStep = true
    var onSettingsChanged: (() -> Void)?

    /// 줌은 RS2 포커스휠만 됩니다. SC 는 펌웨어에 아직 없습니다.
    var canZoom: Bool { kind == .oled }
    var title: String { bay.title(kind) }

    private let padThrottle: TimeInterval = 0.04
    private let zoomThrottle: TimeInterval = 0.05
    private let holdRefresh: UInt64 = 20_000_000
    private let armSeconds: UInt64 = 3_000_000_000

    private var stick: RoninStick?
    private var holdTask: Task<Void, Never>?
    private var motionSentAt = Date.distantPast
    private var zoomSentAt = Date.distantPast
    private var reconnectAskedAt = Date.distantPast
    /// 홈을 잇달아 누른 것을 거르는 데 씁니다. 그 사이에 움직였거나 멈췄으면 지워서 홈이 바로 나가게 합니다.
    private var homeAt = Date.distantPast
    private var homeBusy = false
    /// 정지를 누른 횟수. 홈을 보내는 도중에 정지를 누르면 남은 홈 명령을 보내지 않습니다.
    private var stopCount = 0
    private var runTask: Task<Void, Never>?
    private var runToken = 0
    private var armTask: Task<Void, Never>?
    private var queueTask: Task<Void, Never>?
    private var queued: RoninSoftAbsolute.Pose?
    private var liveTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var settleTask: Task<Void, Never>?

    init(bay: RoninBay, kind: C3Slot, out: RoninMotionOutput, limits: StageAxisLimitsStore = StageAxisLimitsStore()) {
        self.bay = bay
        self.kind = kind
        self.boardId = bay.boardId
        self.out = out
        self.limits = limits
    }

    private func say(_ text: String) {
        out.note("\(title) · \(text)")
        notice = text
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if !Task.isCancelled { self?.notice = "" }
        }
    }

    // MARK: - 설정

    func load(presets: [RoninFixedPreset], speedTier: SpeedTier) {
        self.presets = RoninFixedPreset.filled(presets)
        self.speedTier = speedTier
        currentFixed = nil
        disarm()
    }

    func load(trust: RoninAngleTrust) {
        self.trust = trust
        angle.follows = trust.enabled
    }

    func setTrust(_ next: RoninAngleTrust) {
        guard next != trust else { return }
        let turnedOn = next.enabled && !trust.enabled
        load(trust: next)
        // 켜기 전까지 셈한 값은 틀렸을 수 있어, 보드가 잰 값으로 처음부터 다시 맞춥니다.
        if turnedOn { angle.forget() }
        angle.recalibrated()
        onSettingsChanged?()
        watchAngle()
    }

    func setSpeed(_ tier: SpeedTier) {
        guard tier != speedTier else { return }
        speedTier = tier
        onSettingsChanged?()
        if tier == .fast { pushHardwareRate() }
    }

    /// 빠름이면 보드의 속도 천장도 하드웨어 최대로 맞춥니다(보드에 영구 저장하지 않음).
    private func pushHardwareRate() {
        guard out.linkFlags(bay).canSend else { return }
        Task {
            var cfg = await out.fetchRoninRuntimeConfig(boardId: boardId) ?? .defaults(for: kind)
            Self.raiseRate(&cfg)
            _ = await out.applyRoninRuntimeConfig(cfg, boardId: boardId, persist: false)
        }
    }

    private static func raiseRate(_ cfg: inout RoninRuntimeConfig) {
        cfg.maxRatePan = SpeedTier.hardwareMaxPanDps
        cfg.maxRatePitch = SpeedTier.hardwareMaxTiltDps
        cfg.maxRateRoll = SpeedTier.hardwareMaxYawDps
        cfg.ratePan = SpeedTier.hardwareMaxPanDps
        cfg.ratePitch = SpeedTier.hardwareMaxTiltDps
        cfg.rateRoll = SpeedTier.hardwareMaxYawDps
        cfg.clampToCeilings()
    }

    // MARK: - 연결 유지

    /// 화면에 보이는 동안 연결·준비·상태 확인을 맡습니다.
    func activate() {
        guard liveTask == nil else { return }
        liveTask = Task { [weak self] in
            guard let self else { return }
            guard self.out.linkFlags(self.bay).commandsAllowed else { return }
            self.out.reconnect(self.bay)
            var prepared = false
            // 평소 30초, 각도를 모르면 2초, 한계 복귀 중에는 0.8초마다 상태를 봅니다.
            // 손으로 미는 중에는 명령이 우선이라 건너뜁니다.
            var idle = 0.0
            while !Task.isCancelled {
                let pause = prepared ? 0.8 : 0.2
                try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
                if Task.isCancelled { return }
                idle += pause
                let flags = self.out.linkFlags(self.bay)
                if flags.online, flags.identifying {
                    // 상태 답에 보드 고유 번호가 들어 있습니다. 맞는 보드인지 알기 전에는 아무것도 시키지 않습니다.
                    await self.out.refreshRoninBleStatus(boardId: self.boardId)
                    continue
                }
                if !prepared, flags.canSend, !self.padMoving {
                    prepared = true
                    await self.out.prepareRonin(boardId: self.boardId, quiet: true, force: false)
                    await self.refreshStatus()
                    await self.loadLimitsOnce()
                    if self.trust.enabled, self.angle.needsReport { self.watchAngle() }
                    if self.speedTier == .fast { self.pushHardwareRate() }
                    continue
                }
                let returning = flags.limitHome || flags.limitHomeCool
                if self.padMoving && !returning { continue }
                guard returning || idle >= (self.trust.enabled && self.angle.needsReport ? 2 : 30) else { continue }
                idle = 0
                await self.refreshStatus()
            }
        }
    }

    func deactivate() {
        liveTask?.cancel()
        settleTask?.cancel()
        liveTask = nil
        if padMoving || running != nil || zoomDirection != 0 { stop() }
        releaseEpoch += 1
    }

    /// 주소나 장소를 바꾸기 전에 부릅니다. 움직이던 짐벌의 정지가 옛 주소로 나간 뒤에 돌아옵니다.
    func halt() async {
        liveTask?.cancel()
        settleTask?.cancel()
        liveTask = nil
        let moving = padMoving || running != nil || zoomDirection != 0
        clearMotion()
        if moving {
            settle()
            settleTask?.cancel()
            await sendStop()
        }
    }

    /// 새로 깐 앱은 한계값이 비어 있습니다. RoninControl 에서 보드에 저장해 둔 값을 읽어 같은 범위로 시작합니다.
    private func loadLimitsOnce() async {
        guard !limits.hasSavedLimits,
              let cfg = await out.fetchRoninRuntimeConfig(boardId: boardId) else { return }
        limits.apply(from: cfg)
        say("보드에 저장된 한계를 읽어 왔습니다.")
    }

    private func refreshStatus() async {
        await out.refreshRoninBleStatus(boardId: boardId)
        // 상태 답은 조금 뒤에 옵니다.
        try? await Task.sleep(nanoseconds: 150_000_000)
        syncLimitHome()
        checkAngle()
    }

    /// 정지를 보낼 때 부릅니다. 마지막 이동이 덜 끝났을 수 있으면, 실제로 멈춘 각도를 확인할 때까지 저장과 패드를 막습니다.
    private func settle() {
        angle.stopped(moveSeconds: BoardFirmware.moveSeconds(out.linkFlags(bay).firmware))
        watchAngle()
    }

    /// 각도를 확인할 때까지 0.3초마다, 확인한 뒤에도 4초쯤 더 상태를 물어봅니다. 다시 움직이면 그만둡니다.
    private func watchAngle() {
        settleTask?.cancel()
        settleTask = Task { [weak self] in
            var left = 14
            while left > 0 {
                guard let self, !Task.isCancelled, !self.padMoving, self.running == nil else { return }
                await self.refreshStatus()
                try? await Task.sleep(nanoseconds: 150_000_000)
                if !self.angle.isSettling { left -= 1 }
            }
        }
    }

    private func checkAngle() {
        let flags = out.linkFlags(bay)
        var next = angle
        next.noticeLoss(at: flags.bleLostAt)
        if !padMoving, running == nil, !flags.limitHome, !flags.limitHomeCool {
            let range = RoninAngleRange(
                pan: StageAxisLimits.softPanHalf(in: limits),
                tiltUp: StageAxisLimits.softTiltUp(in: limits), tiltDown: StageAxisLimits.softTiltDown(in: limits),
                roll: StageAxisLimits.softYawHalf(in: limits)
            )
            next.observe(flags.reported.map { trust.corrected($0, slot: kind) }, range: range)
        }
        if next != angle { angle = next }
    }

    /// 보드가 한계에서 스스로 제자리로 돌아갔으면 화면 각도도 0 으로 맞춥니다.
    func syncLimitHome() {
        let flags = out.linkFlags(bay)
        guard flags.limitHome || flags.limitHomeCool else { return }
        angle.autoReturnedHome()
        currentFixed = nil
    }

    /// 다른 보드에 붙게 되면 지금까지의 추정 각도는 그 로닌의 각도가 아닙니다.
    func forgetPose() {
        angle = RoninAngleKeeper()
        angle.follows = trust.enabled
        currentFixed = nil
    }

    /// 짐벌이 제자리로 갔거나 가는 중입니다. 이때의 0/0 은 진짜 각도입니다.
    private func arriveHome() {
        angle.returnedHome()
        currentFixed = nil
    }

    /// 보낼 수 있으면 true. 끊겨 있으면 다시 붙이기만 하고, 화면 각도는 바꾸지 않습니다.
    private func ready(_ what: String? = nil) -> Bool {
        let flags = out.linkFlags(bay)
        if flags.canSend { return true }
        if Date().timeIntervalSince(reconnectAskedAt) > 2 {
            reconnectAskedAt = Date()
            if flags.commandsAllowed, flags.wrongBoard.isEmpty { out.reconnect(bay) }
        }
        if let what {
            say("연결되지 않아 \(what) 명령을 보내지 않았습니다.")
        }
        return false
    }

    // MARK: - 패드

    /// 손가락이 닿아 있는 동안 값을 바꿉니다. nil 이면 손을 뗀 것입니다.
    func setStick(_ next: RoninStick?) {
        guard let next else {
            guard stick != nil else { return }
            stick = nil
            endHoldIfIdle()
            finishPad()
            return
        }
        if stick == nil {
            // 자동 이동은 속도로 움직여 거리를 어림합니다. 그대로 이어 밀면 튈 수 있어, 먼저 멈추고 각도를 확인합니다.
            let interrupted = running != nil && trust.enabled
            cancelRun()
            disarm()
            if interrupted {
                settle()
                Task { await sendStop() }
            }
            if !padCanStart(next), let reason = angle.waitReason { say(reason) }
            currentFixed = nil
            motionSentAt = .distantPast
        }
        stick = next
        steer(next)
        startHold()
    }

    /// +1 줌인, -1 줌아웃, 0 정지.
    func setZoom(_ direction: Int) {
        guard canZoom, direction != zoomDirection else { return }
        zoomDirection = direction
        zoomSentAt = .distantPast
        if direction == 0 {
            endHoldIfIdle()
            let id = boardId
            Task(priority: .userInitiated) { await out.zoomRonin(speed: 0, boardId: id, quiet: true) }
        } else {
            sendZoom()
            startHold()
        }
    }

    private func startHold() {
        guard holdTask == nil else { return }
        holdTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                try? await Task.sleep(nanoseconds: self.holdRefresh)
                if Task.isCancelled { return }
                if let stick = self.stick { self.steer(stick) }
                if self.zoomDirection != 0 { self.sendZoom() }
            }
        }
    }

    private func endHoldIfIdle() {
        guard stick == nil, zoomDirection == 0 else { return }
        holdTask?.cancel()
        holdTask = nil
    }

    private func finishPad() {
        let moved = padMoving
        padMoving = false
        motionSentAt = .distantPast
        guard moved else { return }
        settle()
        let id = boardId
        Task { await out.stopRonin(boardId: id, quiet: true) }
    }

    private func sendZoom() {
        let now = Date()
        guard now.timeIntervalSince(zoomSentAt) >= zoomThrottle, ready() else { return }
        zoomSentAt = now
        let speed = Int((Double(zoomDirection) * speedTier.zoomHoldBase * speedTier.amount / 0.5).rounded())
        let id = boardId
        Task(priority: .userInitiated) { await out.zoomRonin(speed: speed, boardId: id, quiet: true) }
    }

    /// 멈춘 각도를 모르는 채로 밀면 그 차이만큼 갑자기 움직입니다. 손을 대고 있으면 확인되는 대로 움직이기 시작합니다.
    private func padCanStart(_ stick: RoninStick) -> Bool {
        padMoving || angle.canSteer(roll: stick.rollActive)
    }

    /// 제자리(0°) 기준 절대각을 조금씩 옮겨 보냅니다. 한계 근처에서는 느려지고 한계에서 멈춥니다.
    private func steer(_ stick: RoninStick) {
        guard stick.panActive || stick.tiltActive || stick.rollActive, !homeBusy, ready() else { return }
        let flags = out.linkFlags(bay)
        if flags.limitHome {
            syncLimitHome()
            return
        }
        if flags.limitHomeCool, !isInward(stick) { return }
        // SC 보드의 펌웨어 버전을 모르면 요의 방향을 정할 수 없습니다. 보내지 못할 요를 간 것으로 셈하지 않습니다.
        if stick.rollActive, RoninRollSign.wire(1, slot: kind, firmware: flags.firmware) == nil { return }
        guard padCanStart(stick), let dt = nextStep() else { return }
        padMoving = true
        homeAt = .distantPast
        let target = RoninSoftAbsolute.step(
            current: pose,
            panNorm: stick.pan, tiltNorm: stick.tilt, rollNorm: stick.roll,
            panActive: stick.panActive, tiltActive: stick.tiltActive, rollActive: stick.rollActive,
            panDps: speedTier.panDpsAtFull, tiltDps: speedTier.tiltDpsAtFull, yawDps: speedTier.yawDpsAtFull,
            dt: dt, limits: limits
        )
        angle.commanded(pan: target.yaw, tilt: target.pitch, roll: target.roll)
        let id = boardId
        Task(priority: .userInitiated) {
            await out.nudgeRonin(
                yaw: target.yaw, pitch: target.pitch, quiet: true, home: false, boardId: id, roll: target.roll
            )
        }
    }

    /// 한계 복귀 직후에는 안쪽(제자리 쪽)으로 미는 것만 받습니다.
    private func isInward(_ stick: RoninStick) -> Bool {
        func inward(_ active: Bool, _ norm: Double, _ at: Double) -> Bool {
            active && abs(norm) > 0.001 && (at * norm < 0 || abs(at) < 1)
        }
        return inward(stick.panActive, stick.pan, pose.yaw)
            || inward(stick.tiltActive, stick.tilt, pose.pitch)
            || inward(stick.rollActive, stick.roll, pose.roll)
    }

    /// 40ms 보다 빨리 보내지 않습니다. 보낼 때가 되면 지난 시간을 돌려줍니다.
    private func nextStep() -> TimeInterval? {
        let now = Date()
        let gap = now.timeIntervalSince(motionSentAt)
        if gap < padThrottle { return nil }
        let first = motionSentAt == .distantPast
        motionSentAt = now
        return first ? padThrottle : min(0.08, gap)
    }

    // MARK: - 정지 · 홈

    /// 지금 자리에서 멈춥니다. 제자리로 돌아가지 않습니다.
    func stop() {
        clearMotion()
        settle()
        stopCount += 1
        homeAt = .distantPast
        Task { await sendStop() }
    }

    private func clearMotion() {
        cancelRun()
        disarm()
        stick = nil
        zoomDirection = 0
        endHoldIfIdle()
        queued = nil
        padMoving = false
        motionSentAt = .distantPast
        releaseEpoch += 1
    }

    /// 주소에 다른 보드가 붙어 있으면 정지도 보내지 않습니다. 다른 칸이 조종하는 로닌을 멈추게 됩니다.
    private func sendStop() async {
        guard out.linkFlags(bay).wrongBoard.isEmpty else { return }
        await out.stopRonin(boardId: boardId, quiet: true)
        if canZoom { await out.zoomRonin(speed: 0, boardId: boardId, quiet: true) }
    }

    func home() { returnHome("홈", unlockMotors: false) }

    /// 모터가 잠겼을 때 준비 명령을 다시 보내고 제자리로 돌립니다.
    func unlock() { returnHome("잠금 해제", unlockMotors: true) }

    private func returnHome(_ reason: String, unlockMotors: Bool) {
        guard !homeBusy else { return }
        if !unlockMotors, Date().timeIntervalSince(homeAt) < 1.2 { return }
        guard ready(reason) else { return }
        cancelRun()
        disarm()
        homeBusy = true
        homeAt = Date()
        padMoving = false
        motionSentAt = .distantPast
        arriveHome()
        let stops = stopCount
        Task {
            await out.stopRonin(boardId: boardId, quiet: true)
            if unlockMotors { await out.prepareRonin(boardId: boardId, quiet: false, force: true) }
            guard stops == stopCount else {
                homeBusy = false
                return
            }
            await out.nudgeRonin(yaw: 0, pitch: 0, quiet: true, home: false, boardId: boardId, roll: 0)
            guard stops == stopCount else {
                homeBusy = false
                return
            }
            arriveHome()
            homeBusy = false
            say("\(reason) · 제자리로 보냈습니다.")
            watchAngle()
        }
    }

    // MARK: - 기본 방향 · 한계

    /// 제자리를 다시 잡고 한계 정하기로 넘어갑니다. 짐벌이 움직일 수 있어 화면에서 먼저 확인을 받습니다.
    func beginLimitSetup() {
        guard ready("기본 방향") else { return }
        cancelRun()
        arriveHome()
        let id = boardId
        Task { await out.nudgeRonin(yaw: 0, pitch: 0, quiet: true, home: true, boardId: id, roll: 0) }
        limits.applyGazeLimitDefaults()
        limitSetup = .limits
        say("기본 방향을 잡았습니다.")
        watchAngle()
    }

    func cancelLimitSetup() { limitSetup = .idle }

    func finishLimitSetup() {
        let store = limits
        store.applySoftMinimumBands()
        store.persistNow()
        var cfg = RoninRuntimeConfig.defaults(for: kind)
        cfg.softPan = store.softPanHalf * 10
        cfg.hardPan = store.hardPanHalf * 10
        cfg.softTilt = min(store.softTiltUp, store.softTiltDown) * 10
        cfg.hardTilt = min(store.hardTiltUp, store.hardTiltDown) * 10
        cfg.softRoll = store.softYawHalf * 10
        cfg.hardRoll = store.hardYawHalf * 10
        Self.raiseRate(&cfg)
        let hardPan = Int(store.hardPanHalf)
        limitSetup = .idle
        Task {
            let reason = await out.applyRoninRuntimeConfig(cfg, boardId: boardId, persist: true)
            say("한계 팬 ±\(hardPan)° · \(reason)")
        }
    }

    // MARK: - 프리셋

    /// SC 는 줌이 없어서, 줌만 쓰는 기법은 눌러도 아무 일이 없습니다. 그런 칸은 꺼 둡니다.
    func isAvailable(_ ref: RoninPresetRef) -> Bool {
        guard case .skill(let skill) = ref, !canZoom else { return true }
        return skill.isHomeWide || abs(skill.panDps) > 0.01 || abs(skill.tiltDps) > 0.01
    }

    func preset(_ number: Int) -> RoninFixedPreset {
        presets.first { $0.number == number } ?? .empty(number)
    }

    func tap(_ ref: RoninPresetRef) {
        guard isAvailable(ref) else { return }
        if running == ref {
            stop()
            return
        }
        var emptyFixed = false
        if case .fixed(let number) = ref { emptyFixed = !preset(number).saved }
        if armed == ref || (!twoStep && !emptyFixed) {
            disarm()
            run(ref)
        } else {
            arm(ref)
        }
    }

    private func arm(_ ref: RoninPresetRef) {
        armTask?.cancel()
        armed = ref
        armTask = Task { [weak self, armSeconds] in
            try? await Task.sleep(nanoseconds: armSeconds)
            if !Task.isCancelled { self?.armed = nil }
        }
    }

    private func disarm() {
        armTask?.cancel()
        armTask = nil
        if armed != nil { armed = nil }
    }

    private func run(_ ref: RoninPresetRef) {
        if angle.isSettling, !isHomeOrSave(ref) {
            say(RoninAngleKeeper.runWaitReason)
            return
        }
        switch ref {
        case .fixed(let number):
            if preset(number).saved { recall(number) } else { savePose(to: number) }
        case .move(let move):
            runMove(move)
        case .skill(let skill):
            runSkill(skill)
        }
    }

    private func isHomeOrSave(_ ref: RoninPresetRef) -> Bool {
        switch ref {
        case .fixed(let number): return !preset(number).saved
        case .skill(let skill): return skill.isHomeWide
        case .move: return false
        }
    }

    /// 누를 준비가 된 칸, 없으면 첫 빈 칸에 지금 각을 저장합니다.
    func savePoseToSuggestedCell() {
        if case .fixed(let number)? = armed {
            savePose(to: number)
        } else if let empty = presets.first(where: { !$0.saved }) {
            savePose(to: empty.number)
        } else {
            say("고정 프리셋이 꽉 찼습니다. 바꿀 칸을 길게 눌러 덮어쓰세요.")
        }
        disarm()
    }

    func savePose(to number: Int) {
        guard out.linkFlags(bay).canSend else {
            say("저장 안 함 · 연결된 뒤에 저장할 수 있습니다.")
            return
        }
        checkAngle()
        if poseKnown {
            storePose(to: number)
            return
        }
        if angle.isSettling {
            say(RoninAngleKeeper.settlingReason)
            watchAngle()
            return
        }
        // 짐벌이 잰 각도가 추정과 맞으면 저장할 수 있으니 한 번 물어보고 정합니다.
        Task {
            await refreshStatus()
            if poseKnown {
                storePose(to: number)
            } else {
                say(angle.isSettling ? RoninAngleKeeper.settlingReason : RoninAngleKeeper.unknownReason)
            }
        }
    }

    private func storePose(to number: Int) {
        guard let index = presets.firstIndex(where: { $0.number == number }) else { return }
        let clamped = StageAxisLimits.clampPose(pan: pose.yaw, tilt: pose.pitch, in: limits)
        presets[index].pan = clamped.pan
        presets[index].tilt = clamped.tilt
        presets[index].roll = pose.roll
        presets[index].saved = true
        currentFixed = number
        onSettingsChanged?()
        if abs(clamped.pan - pose.yaw) > 0.5 || abs(clamped.tilt - pose.pitch) > 0.5 {
            say("\(presets[index].name) · 한계 안쪽 각도로 줄여 저장했습니다.")
        } else if let gap = angle.difference(from: out.linkFlags(bay).reported.map({ trust.corrected($0, slot: kind) })) {
            say("\(presets[index].name) 저장 · \(gap)")
        } else {
            say("\(presets[index].name) 에 지금 각을 저장했습니다.")
        }
    }

    func renamePreset(_ number: Int, to name: String) {
        let text = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let index = presets.firstIndex(where: { $0.number == number }) else { return }
        presets[index].name = text
        onSettingsChanged?()
    }

    func clearPreset(_ number: Int) {
        guard let index = presets.firstIndex(where: { $0.number == number }) else { return }
        presets[index] = .empty(number)
        if currentFixed == number { currentFixed = nil }
        onSettingsChanged?()
    }

    private func recall(_ number: Int) {
        let scene = preset(number)
        guard scene.saved, ready(scene.name) else { return }
        cancelRun()
        homeAt = .distantPast
        let clamped = StageAxisLimits.clampPose(pan: scene.pan, tilt: scene.tilt, in: limits)
        let yawSoft = StageAxisLimits.softYawHalf(in: limits)
        if abs(clamped.pan - scene.pan) > 0.5 || abs(clamped.tilt - scene.tilt) > 0.5 {
            say("\(scene.name) · 한계 안쪽 각도로 줄여 불렀습니다.")
        }
        angle.commanded(pan: clamped.pan, tilt: clamped.tilt, roll: min(yawSoft, max(-yawSoft, scene.roll)))
        currentFixed = number
        queue(pose)
        watchAngle()
    }

    /// 절대각 한 번 보내기. 밀려 있으면 가장 새 값만 보냅니다.
    private func queue(_ target: RoninSoftAbsolute.Pose) {
        queued = target
        guard queueTask == nil else { return }
        queueTask = Task {
            while let next = queued {
                queued = nil
                await out.nudgeRonin(
                    yaw: next.yaw, pitch: next.pitch, quiet: true, home: false, boardId: boardId, roll: next.roll
                )
                try? await Task.sleep(nanoseconds: 8_000_000)
            }
            queueTask = nil
        }
    }

    // MARK: - 움직이는 프리셋(이동 · 뮤뱅)

    private func cancelRun() {
        runToken += 1
        runTask?.cancel()
        runTask = nil
        if running != nil { running = nil }
    }

    private func startRun(_ ref: RoninPresetRef, _ body: @escaping (_ token: Int) async -> Void) {
        cancelRun()
        currentFixed = nil
        homeAt = .distantPast
        running = ref
        motionSentAt = .distantPast
        let token = runToken
        runTask = Task {
            await sendStop()
            guard token == runToken else { return }
            await body(token)
        }
    }

    /// 끝까지 갔거나 한계에서 멈췄을 때. 도중에 취소된 것은 취소한 쪽이 정지를 보냅니다.
    private func endRun(_ token: Int, title: String, hitLimit: Bool) async {
        guard token == runToken else { return }
        await sendStop()
        guard token == runToken else { return }
        running = nil
        runTask = nil
        settle()
        say(hitLimit ? "\(title) · 한계에서 멈췄습니다." : "\(title) 끝")
    }

    /// 한계 바깥쪽으로 더 가려는지 봅니다. 안쪽으로 돌아오는 움직임은 막지 않습니다.
    private func pushesPastLimit(pan: Double, tilt: Double) -> Bool {
        let room = StageAxisLimits.softApproachMargin
        let panSoft = StageAxisLimits.softPanHalf(in: limits)
        if pan > 0, pose.yaw >= panSoft - room { return true }
        if pan < 0, pose.yaw <= -(panSoft - room) { return true }
        if tilt > 0, pose.pitch >= StageAxisLimits.softTiltUp(in: limits) - room { return true }
        if tilt < 0, pose.pitch <= -(StageAxisLimits.softTiltDown(in: limits) - room) { return true }
        return false
    }

    private func runMove(_ move: StageMovePreset) {
        guard ready(move.title) else { return }
        startRun(.move(move)) { [self] token in
            let end = Date().addingTimeInterval(min(move.duration, 4.0))
            var flip = false
            var flipAt = Date().addingTimeInterval(0.35)
            var hitLimit = false
            while Date() < end, token == runToken {
                guard out.linkFlags(bay).canSend else { break }
                let pan = move.pan * 28
                let tilt = (move.isArc && flip ? -move.tilt : move.tilt) * 28
                if pushesPastLimit(pan: pan, tilt: tilt) {
                    hitLimit = true
                    break
                }
                driveRate(pan: pan, tilt: tilt)
                try? await Task.sleep(nanoseconds: 40_000_000)
                if move.isArc, Date() >= flipAt {
                    flip.toggle()
                    flipAt = Date().addingTimeInterval(0.35)
                }
            }
            await endRun(token, title: move.title, hitLimit: hitLimit)
        }
    }

    private func runSkill(_ skill: RoninWalkSkill) {
        guard ready(skill.title) else { return }
        startRun(.skill(skill)) { [self] token in
            let start = Date()
            func passed(_ part: Double) -> Bool { Date() >= start.addingTimeInterval(skill.duration * part) }
            var zoomAt = Date.distantPast
            var hitLimit = false

            func zoomSpeed() -> Int {
                let factor: Double
                if skill.reversesZoomAtMid {
                    factor = passed(0.5) ? -skill.zoom : skill.zoom
                } else if let pulsed = skill.zoomAfterHalf, passed(0.5) {
                    factor = pulsed
                } else if skill.isHomeWide {
                    factor = -0.85
                } else if skill.isCloseLock {
                    factor = 0.85
                } else {
                    factor = skill.zoom
                }
                return Int((factor * 700).rounded())
            }

            if skill.isHomeWide {
                arriveHome()
                queue(pose)
            }

            while !passed(1), token == runToken {
                guard out.linkFlags(bay).canSend else { break }
                if canZoom, Date().timeIntervalSince(zoomAt) >= 0.40 {
                    let speed = zoomSpeed()
                    if speed != 0 {
                        zoomAt = Date()
                        await out.zoomRonin(speed: speed, boardId: boardId, quiet: true)
                        guard token == runToken else { return }
                    }
                }
                if !skill.isHomeWide, !skill.isCloseLock {
                    var pan = skill.panDps
                    if skill.reversesPanAtMid, passed(0.5) { pan = -pan }
                    if skill.zigzagPan, passed(0.75) || (passed(0.25) && !passed(0.5)) { pan = -pan }
                    let tilt = skill.isOrbit && passed(0.5) ? -skill.tiltDps : skill.tiltDps
                    if pushesPastLimit(pan: pan, tilt: tilt) {
                        hitLimit = true
                        break
                    }
                    if abs(pan) > 0.01 || abs(tilt) > 0.01 { driveRate(pan: pan, tilt: tilt) }
                }
                try? await Task.sleep(nanoseconds: UInt64(max(0.04, skill.tick) * 1_000_000_000))
            }
            await endRun(token, title: skill.title, hitLimit: hitLimit)
        }
    }

    /// 속도(°/s)로 움직이고, 간 만큼 화면 각도를 더합니다. 한계 가까이에서는 느려집니다.
    private func driveRate(pan panDps: Double, tilt tiltDps: Double) {
        guard let dt = nextStep() else { return }
        let margin = max(4.0, StageAxisLimits.softApproachMargin * 2.5)
        func eased(_ dps: Double, room: Double) -> Double {
            if room <= 0 { return 0 }
            return dps * (room >= margin ? 1 : max(0.08, room / margin))
        }
        let panSoft = StageAxisLimits.softPanHalf(in: limits)
        var pan = max(-22, min(22, panDps))
        var tilt = max(-18, min(18, tiltDps))
        pan = eased(pan, room: pan >= 0 ? panSoft - pose.yaw : pose.yaw + panSoft)
        tilt = eased(
            tilt,
            room: tilt >= 0 ? StageAxisLimits.softTiltUp(in: limits) - pose.pitch : pose.pitch + StageAxisLimits.softTiltDown(in: limits)
        )
        let next = StageAxisLimits.clampPose(pan: pose.yaw + pan * dt, tilt: pose.pitch + tilt * dt, in: limits)
        angle.drifted(pan: next.pan, tilt: next.tilt)
        let id = boardId
        Task(priority: .userInitiated) {
            await out.holdRoninRate(panDps: pan, pitchDps: tilt, rollDps: 0, boardId: id)
        }
    }
}
