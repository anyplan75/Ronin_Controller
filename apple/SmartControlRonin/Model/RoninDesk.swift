import Combine
import Foundation

/// 앱 전체가 함께 쓰는 묶음입니다. 연결 · 장소 · RS2 조종 · SC 조종을 이어 줍니다.
@MainActor
final class RoninDesk: ObservableObject {
    static let twoStepKey = "[스마트로닌]_두번눌러실행"

    let link: RoninLinkStore
    let places: RoninPlaceStore
    let models: [RoninMotionModel]

    @Published var twoStep: Bool {
        didSet {
            UserDefaults.standard.set(twoStep, forKey: Self.twoStepKey)
            models.forEach { $0.twoStep = twoStep }
        }
    }

    private var active = false

    init() {
        let link = RoninLinkStore()
        self.link = link
        places = RoninPlaceStore()
        models = RoninLinkStore.slots.map { RoninMotionModel(slot: $0, out: link) }
        twoStep = UserDefaults.standard.object(forKey: Self.twoStepKey) as? Bool ?? true
        for model in models {
            model.twoStep = twoStep
            model.onSettingsChanged = { [weak self] in self?.save(model) }
        }
        link.onGimbalRemembered = { [weak self] in
            guard let self else { return }
            self.models.forEach { self.save($0) }
        }
        applyPlace()
    }

    func model(_ slot: C3Slot) -> RoninMotionModel {
        models.first { $0.slot == slot } ?? models[0]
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

    func choosePlace(_ id: UUID) {
        guard id != places.currentId else { return }
        places.choose(id)
        applyPlace()
        reconnect()
    }

    func deletePlace() {
        places.deleteCurrent()
        applyPlace()
        reconnect()
    }

    /// 설정 화면에서 바꾼 주소·연결 방식을 저장하고 그 보드만 다시 붙습니다.
    func setLink(_ slot: C3Slot, host: String, linkMode: String) {
        var setup = places.current.setup(slot)
        guard setup.host != host || setup.linkMode != linkMode else { return }
        setup.host = host
        setup.linkMode = linkMode
        places.update(slot, setup)
        let model = model(slot)
        if active { model.deactivate() }
        link.configure(slot, host: host, linkMode: linkMode, gimbalName: setup.gimbalName)
        if active { model.activate() }
    }

    private func applyPlace() {
        if active { models.forEach { $0.deactivate() } }
        for model in models {
            let setup = places.current.setup(model.slot)
            link.configure(model.slot, host: setup.host, linkMode: setup.linkMode, gimbalName: setup.gimbalName)
            model.load(presets: setup.presets, speedTier: SpeedTier(rawValue: setup.speedTier) ?? .normal)
        }
    }

    private func reconnect() {
        if active { models.forEach { $0.activate() } }
    }

    private func save(_ model: RoninMotionModel) {
        var setup = places.current.setup(model.slot)
        setup.presets = model.presets
        setup.speedTier = model.speedTier.rawValue
        setup.gimbalName = link.board(model.slot).gimbalName
        places.update(model.slot, setup)
    }
}
