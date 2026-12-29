import Combine
import Foundation
import CoreVideo
import CoreGraphics

/// Camera 쪽 피사체 추적 오케스트레이션.
/// Vision(저해상도 샘플) → TrackingController → BLE setStick.
/// 수동 조이스틱·종료·유실 시 정지 패킷 3회. OM4 baseline 축 매핑은 Adapter가 담당.
@MainActor
final class SubjectTrackingService: ObservableObject {
    @Published private(set) var enabled = false
    @Published private(set) var output = SubjectTrackOutput(
        yaw: 0, pitch: 0, phase: .idle, target: nil, errX: 0, errY: 0
    )
    @Published var settings = SubjectTrackingSettings.load() {
        didSet { controller.settings = settings; settings.save() }
    }
    @Published var showDeadzoneGuide = false
    @Published var showDebugOverlay = true

    private let controller = SubjectTrackingController()
    /// Control에서 고른 느림·보통·빠름. Control이 없거나 옛 버전이면 보통.
    var speedTier: Int {
        get { controller.speedTier }
        set { controller.speedTier = SubjectTrackSpeed.tier(newValue) }
    }
    private let vision = SubjectVisionTracker()
    /// OM4만 네모 크기 흔들림을 줄인다. OM5/6/7 표시는 그대로.
    private var boxSmooth = SubjectTrackBoxSmooth()
    /// 오버레이가 시드·박스와 같은 영상 비율을 쓰게.
    var visionFrameAspect: CGFloat { withVision { vision.frameAspect } }

    private func withVision<T>(_ body: () -> T) -> T {
        visionLock.lock()
        defer { visionLock.unlock() }
        return body()
    }
    private weak var ble: PhoneCamBleGimbal?
    private weak var ndi: PhoneCamNdiBridge?

    private var lastProcessAt = Date.distantPast
    /// ~30fps. 인식이 화면 그리기와 따로 돌아가 미리보기가 바쁠 때도 따라가기가 늦지 않게.
    private let minInferInterval: TimeInterval = 1.0 / 30.0
    private var lastInferAt = Date.distantPast
    private var scaledBuffer: CVPixelBuffer?
    /// 인식은 메인 밖에서. 탭·켜고 끄기는 같은 잠금으로 추적기와 겹치지 않게.
    private let trackQueue = DispatchQueue(label: "phonecam.subject-infer", qos: .userInitiated)
    private let visionLock = NSLock()
    private var inferBusy = false
    /// 놓친 직후 짧게는 마지막 자리를 따라가, 인식이 한두 장 빠져도 짐벌이 바로 서지 않게.
    private var waitingSince: Date?
    private let waitFollowSeconds: TimeInterval = 0.18
    /// 수동 stick이 추적보다 우선 — Host가 알림.
    private(set) var manualOverrideActive = false
    /// 탭/자동시드 잠금 전엔 stick 금지(ON만으로 위를 보던 문제 · 준 TF75).
    private var stickArmed = false
    /// 탐색 중 연속 인식(표시용). 자동 LOCKED는 끔 — ON만으로 요·자세가 움직이던 문제(준 TF89).
    private var huntHitFrames = 0
    /// 고른 대상을 놓쳐 멈춰서 기다리는 중.
    private var waitingForTarget = false
    /// 놓친 뒤 감속이 끝나 정지 패킷까지 보냈는지.
    private var holdStopSent = false
    private let autoLockAfterHits = Int.max

    /// Control TCP stick=0이 추적 aim을 덮어쓰지 않게 Host가 조회.
    var isStickArmed: Bool { stickArmed && enabled && !manualOverrideActive }

    func attach(ble: PhoneCamBleGimbal, ndi: PhoneCamNdiBridge) {
        self.ble = ble
        self.ndi = ndi
    }

    func setEnabled(_ on: Bool) {
        if on == enabled { return }
        if on {
            enabled = true
            manualOverrideActive = false
            stickArmed = false
            huntHitFrames = 0
            boxSmooth.reset()
            controller.settings = settings
            controller.start(hunting: true)
            withVision { vision.clearLock() }
            waitingSince = nil
            // 모드 바꾸지 않음. Follow(1)은 OM6/OM7에서 홈이 위로 감(준 2026-12-13).
            // 핸드셰이크 기본 FPV(2) 유지 — stick만으로 추적.
            ble?.setTrackingStick(pan: 0, tilt: 0, roll: 0)
            // ON 직후에도 탭 유도용 주황 박스(준 TF80: 박스 하나도 안 보임).
            let guide = SubjectTrackRegionBox.seed(
                around: CGPoint(x: 0.5, y: 0.42),
                region: settings.region,
                frameAspect: withVision { vision.frameAspect },
                kind: ble?.linkedKind ?? .unknown
            )
            output = SubjectTrackOutput(
                yaw: 0, pitch: 0, phase: .hunting,
                target: SubjectTrackTarget(rect: guide, locked: false),
                errX: 0, errY: 0
            )
        } else {
            stopWithBurst(reason: "끔")
        }
    }

    func toggle() {
        setEnabled(!enabled)
    }

    /// Control TCP / 로컬 토글.
    func applyRemote(on: Bool) {
        setEnabled(on)
    }

    /// 추적 ON + 미잠금이면 현재 주황 박스로 LOCKED. 이미 잠금이면 끔.
    /// (준 TF85: 탭이 안 먹혀 초록 전환 실패 → 토글 2단으로 stickArmed 진입)
    @discardableResult
    func armOrDisable() -> Bool {
        if !enabled {
            setEnabled(true)
            return true
        }
        if !stickArmed {
            lockToCurrentOrCenter()
            return true
        }
        setEnabled(false)
        return false
    }

    /// 미리보기 탭. 주황 박스 안이면 그 중심, 다른 곳이면 찍은 자리를 잠근다(어디를 찍어도 LOCKED).
    func tap(at normalized: CGPoint) {
        guard enabled else { return }
        let orange = output.target.flatMap { output.phase == .hunting || !$0.locked ? $0.rect : nil }
        applyLockSeed(at: SubjectTrackLock.tapSeed(tap: normalized, orange: orange))
    }

    /// 현재 인식/가이드 박스 또는 화면 상단 중앙으로 즉시 LOCKED·stickArmed.
    func lockToCurrentOrCenter() {
        guard enabled else { return }
        if let t = output.target {
            applyLockSeed(at: CGPoint(x: t.rect.midX, y: t.rect.midY))
        } else {
            applyLockSeed(at: CGPoint(x: 0.5, y: 0.42))
        }
    }

    private func applyLockSeed(at normalized: CGPoint) {
        let p = CGPoint(
            x: min(1, max(0, normalized.x)),
            y: min(1, max(0, normalized.y))
        )
        stickArmed = true
        waitingForTarget = false
        waitingSince = nil
        huntHitFrames = 0
        boxSmooth.reset()
        let frameAspect = withVision { () -> CGFloat in
            vision.region = settings.region
            vision.modelKind = ble?.linkedKind ?? .unknown
            vision.tapToTrack(at: p)
            return vision.frameAspect
        }
        let modelKind = withVision { vision.modelKind }
        // 탭마다 컨트롤러 재시작 — STOPPING/유실 잔여 상태 제거.
        controller.start(hunting: false)
        // 탭 즉시 구역 박스 표시(다음 프레임 감지 전).
        let seed = SubjectTrackRegionBox.seed(
            around: p, region: settings.region, frameAspect: frameAspect, kind: modelKind
        )
        output = SubjectTrackOutput(
            yaw: 0, pitch: 0,
            phase: .locked,
            target: SubjectTrackTarget(rect: seed, locked: true),
            errX: 0, errY: 0
        )
        // 0 stick 먼저 — applyStick(!kick)가 yawFpvEnsured를 지움. 그 다음 FPV.
        ble?.setTrackingStick(pan: 0, tilt: 0, roll: 0)
        // Follow면 roll(요) 잠금 → yaw→roll stick이 본체를 못 돌림. LOCKED 진입 즉시 FPV.
        ble?.ensureTrackingFpv()
    }

    /// 튜닝에서 영역(머리/상반신/몸전체) 바꿀 때 중앙에 미리보기 박스.
    func applyRegion(_ region: SubjectTrackRegion) {
        settings.region = region
        let aspect = withVision { () -> CGFloat in
            vision.region = region
            vision.modelKind = ble?.linkedKind ?? .unknown
            return vision.frameAspect
        }
        let kind = withVision { vision.modelKind }
        guard enabled else { return }
        let seed = SubjectTrackRegionBox.seed(
            around: CGPoint(x: 0.5, y: 0.42),
            region: region,
            frameAspect: aspect,
            kind: kind
        )
        output = SubjectTrackOutput(
            yaw: 0, pitch: 0,
            phase: stickArmed ? .locked : .hunting,
            target: SubjectTrackTarget(rect: seed, locked: stickArmed),
            errX: 0, errY: 0
        )
    }

    /// Control 패드가 움직이면 추적 양보 + 정지 3회.
    func noteManualStick(pan: Float, tilt: Float, roll: Float) {
        let live = abs(pan) > 0.02 || abs(tilt) > 0.02 || abs(roll) > 0.02
        guard enabled, live else { return }
        manualOverrideActive = true
        stopWithBurst(reason: "수동 조이스틱")
    }

    private func stopWithBurst(reason: String) {
        enabled = false
        stickArmed = false
        waitingForTarget = false
        huntHitFrames = 0
        waitingSince = nil
        boxSmooth.reset()
        withVision { vision.clearLock() }
        let out = controller.requestStopBurst(count: SubjectTrackingController.stopPacketCount)
        output = out
        // OM4(joystick)는 stopFrame=nil → setStick(0) 3회로 정지 전달.
        ble?.setTrackingStick(pan: 0, tilt: 0, roll: 0)
        ble?.requestTrackingStopBurst(count: SubjectTrackingController.stopPacketCount)
        finishTrackingRestore()
        _ = reason
    }

    /// 추적 종료 공통 — FPV 복구. 수평(level)은 prefs 켠 경우만(기본 OFF·준 TF89 누워짐 금지).
    private func finishTrackingRestore() {
        ble?.restoreDriveMode()
        ble?.restoreLevelAfterTrack()
    }

    /// NDI 캡처 콜백. 게이트만 메인에서 보고, Vision은 추적 큐에서 돌린다.
    nonisolated func ingestFrame(_ pixelBuffer: CVPixelBuffer, portrait: Bool, front: Bool, zoom: Float) {
        Task { @MainActor in
            self.startInfer(pixelBuffer, portrait: portrait, front: front, zoom: zoom)
        }
    }

    private func startInfer(_ pixelBuffer: CVPixelBuffer, portrait: Bool, front: Bool, zoom: Float) {
        guard enabled, !manualOverrideActive else { return }
        let now = Date()
        if now.timeIntervalSince(lastInferAt) < minInferInterval { return }
        if inferBusy { return }
        inferBusy = true
        lastInferAt = now

        let z = max(1, Float(ndi?.zoomFactor ?? CGFloat(zoom)))
        // 캡처 connection이 미리보기와 같은 각도로 돌린 버퍼(h>w=세로). Vision·탭과 같은 축.
        // 여기서 X/Y를 바꾸면 세로 오차가 요(roll)로 가서 잠금 뒤 요가 돈다(준 2026-12-17).
        settings.portraitSwapAxes = false
        settings.frontCamera = front
        _ = portrait
        settings.zoomFactor = z
        controller.settings = settings
        let region = settings.region
        let kind = ble?.linkedKind ?? .unknown

        trackQueue.async { [weak self] in
            guard let self else { return }
            self.visionLock.lock()
            let small = self.downscaleIfNeeded(pixelBuffer)
            var det: SubjectVisionTracker.Detection?
            var lockedRect: CGRect?
            if let small {
                let bw = CGFloat(CVPixelBufferGetWidth(small))
                let bh = CGFloat(max(CVPixelBufferGetHeight(small), 1))
                self.vision.frameAspect = bw / bh
                self.vision.region = region
                self.vision.modelKind = kind
                det = self.vision.process(pixelBuffer: small, now: now)
                lockedRect = self.vision.lockedRect
            }
            self.visionLock.unlock()
            Task { @MainActor in
                self.inferBusy = false
                guard self.enabled, !self.manualOverrideActive, small != nil else { return }
                self.finishInfer(det: det, lockedRect: lockedRect, now: now)
            }
        }
    }

    private func finishInfer(det startDet: SubjectVisionTracker.Detection?, lockedRect: CGRect?, now: Date) {
        var det = startDet
        if stickArmed, let lost = det, lost.waiting {
            if waitingSince == nil { waitingSince = now }
            // 한두 장 놓친 동안은 마지막 자리를 계속 따라간다. 그 뒤에야 세운다.
            if now.timeIntervalSince(waitingSince!) >= waitFollowSeconds {
                holdForTarget(rect: lost.rect, now: now)
                return
            }
        } else {
            waitingSince = nil
        }
        if waitingForTarget {
            waitingForTarget = false
            boxSmooth.reset()
        }
        if ble?.linkedKind == .om4, let raw = det {
            let smoothed = boxSmooth.apply(raw.rect)
            det = SubjectVisionTracker.Detection(
                rect: smoothed, confidence: raw.confidence, isHuman: raw.isHuman, isFace: raw.isFace, waiting: raw.waiting
            )
        }
        // 탐색 중 인식이 이어지면 시드 자동 LOCKED(준 TF85: 주황만·초록 전환 실패).
        if !stickArmed {
            if det != nil {
                huntHitFrames += 1
                if huntHitFrames >= autoLockAfterHits {
                    let c = CGPoint(x: det!.rect.midX, y: det!.rect.midY)
                    applyLockSeed(at: c)
                    // 같은 프레임에서 stick까지 이어서 보냄.
                }
            } else {
                huntHitFrames = 0
            }
        }
        // 탭 잠금 후 얼굴 유실이어도 시드/잠금 박스로 조준(준: 박스·움직임 없음).
        let lockRect = lockedRect ?? (stickArmed ? output.target?.rect : nil)
        let center: CGPoint? = {
            if let d = det { return CGPoint(x: d.rect.midX, y: d.rect.midY) }
            if let r = lockRect { return CGPoint(x: r.midX, y: r.midY) }
            return nil
        }()
        let locked = stickArmed && center != nil
        let targetRect: CGRect? = det?.rect ?? lockRect
        let out = controller.update(
            targetCenter: center,
            targetRect: targetRect,
            locked: locked,
            now: now,
            dtSeconds: now.timeIntervalSince(lastProcessAt == .distantPast ? now.addingTimeInterval(-minInferInterval) : lastProcessAt),
            modelKind: ble?.linkedKind ?? .unknown
        )
        lastProcessAt = now
        // 잠금 중 타깃 유실해도 시드/직전 박스·위상 유지(준: 탭 후 박스 증발).
        if stickArmed {
            let keep = out.target ?? output.target.map { SubjectTrackTarget(rect: $0.rect, locked: true) }
            let yaw = out.yaw
            let pitch = out.pitch
            output = SubjectTrackOutput(
                yaw: yaw, pitch: pitch,
                phase: (out.phase == .idle || out.phase == .stopping) ? out.phase : .locked,
                target: keep,
                errX: out.errX, errY: out.errY
            )
        } else if out.target == nil, let keep = output.target {
            output = SubjectTrackOutput(
                yaw: 0, pitch: 0, phase: .hunting,
                target: keep, errX: out.errX, errY: out.errY
            )
        } else {
            output = out
        }

        if out.phase == .idle {
            enabled = false
            stickArmed = false
            finishTrackingRestore()
            return
        }
        if out.phase == .stopping || !stickArmed {
            ble?.setTrackingStick(pan: 0, tilt: 0, roll: 0)
            return
        }
        // 추적 가로=팬, 세로=틸트. 요(roll)는 쓰지 않음. 패드 요는 그대로.
        // 요 명령은 −errX. 패드 +팬은 오른쪽이므로 팬 = −yaw(= +errX).
        ble?.setTrackingStick(pan: -out.yaw, tilt: out.pitch, roll: 0)
    }

    /// 놓친 뒤 0.18초가 지나면 짐벌을 세우고 마지막 자리에 박스를 둔다. 마지막 오차로 계속 밀면 대상에서 더 멀어진다.
    private func holdForTarget(rect: CGRect, now: Date) {
        let out = controller.hold(rect: rect, now: now, modelKind: ble?.linkedKind ?? .unknown)
        lastProcessAt = now
        let stopped = out.yaw == 0 && out.pitch == 0
        // 단계 이름은 locked 유지 — Control이 다른 값이면 「잠금 전」으로 읽어 끄기 버튼이 다시 잠그기가 된다.
        output = SubjectTrackOutput(
            yaw: out.yaw, pitch: out.pitch, phase: .locked,
            target: SubjectTrackTarget(rect: out.target?.rect ?? rect, locked: true), errX: 0, errY: 0
        )
        if !waitingForTarget {
            waitingForTarget = true
            holdStopSent = false
        }
        if !stopped {
            ble?.setTrackingStick(pan: -out.yaw, tilt: out.pitch, roll: 0)
        } else if holdStopSent {
            ble?.setTrackingStick(pan: 0, tilt: 0, roll: 0)
        } else {
            holdStopSent = true
            ble?.requestTrackingStopBurst(count: SubjectTrackingController.stopPacketCount)
        }
    }

    private func downscaleIfNeeded(_ src: CVPixelBuffer) -> CVPixelBuffer? {
        let w = CVPixelBufferGetWidth(src)
        let h = CVPixelBufferGetHeight(src)
        let long = max(w, h)
        // Android ML Kit 640과 맞춤(예전 480보다 인식↑).
        if long <= 640 { return src }
        let scale = 640.0 / CGFloat(long)
        let nw = max(2, Int((CGFloat(w) * scale).rounded() / 2) * 2)
        let nh = max(2, Int((CGFloat(h) * scale).rounded() / 2) * 2)
        if scaledBuffer == nil
            || CVPixelBufferGetWidth(scaledBuffer!) != nw
            || CVPixelBufferGetHeight(scaledBuffer!) != nh {
            var buf: CVPixelBuffer?
            let attrs: [CFString: Any] = [
                kCVPixelBufferCGImageCompatibilityKey: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey: true
            ]
            CVPixelBufferCreate(nil, nw, nh, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &buf)
            scaledBuffer = buf
        }
        guard let dst = scaledBuffer else { return src }
        // 단순 최근접 리샘플(저발열). Vision 입력용.
        CVPixelBufferLockBaseAddress(src, .readOnly)
        CVPixelBufferLockBaseAddress(dst, [])
        defer {
            CVPixelBufferUnlockBaseAddress(dst, [])
            CVPixelBufferUnlockBaseAddress(src, .readOnly)
        }
        guard let sBase = CVPixelBufferGetBaseAddress(src),
              let dBase = CVPixelBufferGetBaseAddress(dst) else { return src }
        let sStride = CVPixelBufferGetBytesPerRow(src)
        let dStride = CVPixelBufferGetBytesPerRow(dst)
        let sPtr = sBase.assumingMemoryBound(to: UInt8.self)
        let dPtr = dBase.assumingMemoryBound(to: UInt8.self)
        for y in 0..<nh {
            let sy = min(h - 1, y * h / nh)
            for x in 0..<nw {
                let sx = min(w - 1, x * w / nw)
                let si = sy * sStride + sx * 4
                let di = y * dStride + x * 4
                dPtr[di] = sPtr[si]
                dPtr[di + 1] = sPtr[si + 1]
                dPtr[di + 2] = sPtr[si + 2]
                dPtr[di + 3] = sPtr[si + 3]
            }
        }
        return dst
    }
}
