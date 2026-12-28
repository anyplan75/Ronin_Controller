import Combine
import Foundation

/// 앱 전체가 함께 쓰는 묶음입니다. 연결 · 장소 · 로닌별 조종을 이어 줍니다.
@MainActor
final class RoninDesk: ObservableObject {
    static let twoStepKey = "[스마트로닌]_두번눌러실행"

    let link: RoninLinkStore
    let places: RoninPlaceStore
    /// 지금 장소에 등록된 로닌만 들어 있습니다(두 대나 세 대).
    @Published private(set) var models: [RoninMotionModel] = []

    @Published var twoStep: Bool {
        didSet {
            defaults.set(twoStep, forKey: Self.twoStepKey)
            models.forEach { $0.twoStep = twoStep }
        }
    }

    private let out: RoninMotionOutput
    private let defaults: UserDefaults
    private var active = false

    /// `out` 은 시험에서만 가짜로 바꿔 끼웁니다.
    init(defaults: UserDefaults = .standard, out: RoninMotionOutput? = nil) {
        let link = RoninLinkStore()
        self.link = link
        self.out = out ?? link
        self.defaults = defaults
        places = RoninPlaceStore(defaults: defaults)
        twoStep = defaults.object(forKey: Self.twoStepKey) as? Bool ?? true
        link.onRemembered = { [weak self] bay in
            guard let self, let model = self.model(bay) else { return }
            self.save(model)
        }
        applyPlace()
    }

    /// 셋째 칸이 비어 있으면 nil 입니다.
    func model(_ bay: RoninBay) -> RoninMotionModel? {
        models.first { $0.bay == bay }
    }

    /// 앱이 화면에 있을 때만 붙어 있습니다. 뒤로 가면 움직이던 짐벌을 멈춥니다.
    func setActive(_ on: Bool) {
        guard on != active else { return }
        active = on
        models.forEach { on ? $0.activate() : $0.deactivate() }
    }

    func stopAll() { models.forEach { $0.stop() } }
    func homeAll() { models.forEach { $0.home() } }

    // MARK: - 장소

    func choosePlace(_ id: UUID) async {
        guard id != places.currentId else { return }
        await haltAll()
        places.choose(id)
        applyPlace()
    }

    func deletePlace() async {
        await haltAll()
        places.deleteCurrent()
        applyPlace()
    }

    // MARK: - 보드 등록

    /// 셋째 로닌을 등록합니다. 다른 칸과 같은 보드면 등록하지 않고 그 까닭을 돌려줍니다.
    func addThird(kind: C3Slot, host: String, linkMode: String) -> String? {
        guard model(.third) == nil, kind != .s3 else { return "셋째 로닌이 이미 있습니다." }
        if let reason = places.current.conflict(.third, kind: kind, host: host, linkMode: linkMode) { return reason }
        var setup = RoninSlotSetup()
        setup.kind = kind.rawValue
        setup.host = host
        setup.linkMode = linkMode
        places.update(.third, setup)
        applyPlace()
        return nil
    }

    func removeThird() async {
        guard let model = model(.third) else { return }
        await model.halt()
        places.removeThird()
        applyPlace()
    }

    /// 설정 화면에서 바꾼 주소·연결 방식을 저장하고 그 보드만 다시 붙습니다. 겹치는 보드면 바꾸지 않습니다.
    func setLink(_ bay: RoninBay, host: String, linkMode: String) async -> String? {
        guard let model = model(bay) else { return nil }
        var setup = places.current.setup(bay)
        guard setup.host != host || setup.linkMode != linkMode else { return nil }
        if let reason = places.current.conflict(bay, kind: model.kind, host: host, linkMode: linkMode) { return reason }
        await model.halt()
        setup.host = host
        setup.linkMode = linkMode
        setup.boardMac = nil
        places.update(bay, setup)
        relink(model)
        return nil
    }

    /// 고장 난 보드를 같은 기종의 새 보드로 바꿨을 때, 새 보드를 이 칸의 보드로 받아들입니다.
    func acceptNewBoard(_ bay: RoninBay) async {
        guard let model = model(bay), link.linkFlags(bay).canReplaceBoard else { return }
        await model.halt()
        var setup = places.current.setup(bay)
        setup.boardMac = nil
        places.update(bay, setup)
        relink(model)
    }

    private func relink(_ model: RoninMotionModel) {
        link.configure(model.bay, kind: model.kind, setup: places.current.setup(model.bay))
        model.forgetPose()
        if active { model.activate() }
    }

    private func haltAll() async {
        for model in models { await model.halt() }
    }

    /// 지금 장소의 등록 내용대로 칸을 맞춥니다. 그대로인 칸의 조종 상태는 건드리지 않습니다.
    private func applyPlace() {
        let place = places.current
        var next: [RoninMotionModel] = []
        for bay in RoninBay.allCases {
            guard let kind = place.kind(bay) else {
                link.remove(bay)
                continue
            }
            let setup = place.setup(bay)
            let moved = link.configure(bay, kind: kind, setup: setup)
            let model = model(bay).flatMap { $0.kind == kind ? $0 : nil } ?? makeModel(bay, kind)
            if moved { model.forgetPose() }
            model.limits.replace(with: setup.limits)
            model.load(trust: setup.trust ?? RoninAngleTrust())
            model.load(presets: setup.presets, speedTier: SpeedTier(rawValue: setup.speedTier) ?? .normal)
            next.append(model)
        }
        models = next
        if active { models.forEach { $0.activate() } }
    }

    private func makeModel(_ bay: RoninBay, _ kind: C3Slot) -> RoninMotionModel {
        let limits = StageAxisLimitsStore(onSave: { [weak self] box in
            guard let self else { return }
            var setup = self.places.current.setup(bay)
            setup.limits = box
            self.places.update(bay, setup)
        })
        let model = RoninMotionModel(bay: bay, kind: kind, out: out, limits: limits)
        model.twoStep = twoStep
        model.onSettingsChanged = { [weak self, weak model] in
            if let model { self?.save(model) }
        }
        return model
    }

    private func save(_ model: RoninMotionModel) {
        guard places.current.kind(model.bay) == model.kind, let board = link.board(model.bay) else { return }
        var setup = places.current.setup(model.bay)
        setup.presets = model.presets
        setup.speedTier = model.speedTier.rawValue
        setup.trust = model.trust == RoninAngleTrust() ? nil : model.trust
        setup.gimbalName = board.gimbalName
        setup.boardMac = board.wifiMac.isEmpty ? nil : board.wifiMac
        places.update(model.bay, setup)
    }
}
