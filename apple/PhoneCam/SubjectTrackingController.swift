import Foundation

/// BLE 실시간 피사체 추적 — 오차→속도 변환(순수 로직, Vision/BLE 없음).
/// 화면 정규화 좌표(0…1, 원점=좌상단). 중앙(0.5,0.5) 대비 오차로 Yaw/Pitch 목표 속도.
/// 추적 구역 3단 — 탭·오버레이·조준 중심이 이 영역 기준.
enum SubjectTrackRegion: String, Codable, CaseIterable, Equatable {
    case head
    case upperBody
    case fullBody

    var titleKo: String {
        switch self {
        case .head: return "머리"
        case .upperBody: return "상반신"
        case .fullBody: return "몸전체"
        }
    }
}

/// 얼굴(또는 시드) 박스 → 머리/상반신/몸전체 정규화 사각형.
enum SubjectTrackRegionBox {
    /// face/human 감지 박스를 선택한 구역으로 바꾼다. 원점=좌상단, 0…1.
    static func fromDetection(_ r: CGRect, region: SubjectTrackRegion) -> CGRect {
        let face = r.standardized.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard face.width > 0.01, face.height > 0.01 else { return clamp01(r) }
        switch region {
        case .head:
            // 얼굴 살짝만 패딩.
            return expand(face, widthMul: 1.08, heightMul: 1.12, upBias: 0.08)
        case .upperBody:
            // 얼굴 기준으로 어깨~가슴까지 아래로 늘림.
            return expand(face, widthMul: 1.85, heightMul: 3.2, upBias: 0.12)
        case .fullBody:
            return expand(face, widthMul: 2.1, heightMul: 6.2, upBias: 0.18)
        }
    }

    /// 탭 직후 바로 그릴 시드 박스(감지 전).
    static func seed(around p: CGPoint, region: SubjectTrackRegion) -> CGRect {
        let (hw, hh): (CGFloat, CGFloat) = {
            switch region {
            case .head: return (0.07, 0.10)
            case .upperBody: return (0.11, 0.22)
            case .fullBody: return (0.13, 0.36)
            }
        }()
        return clamp01(CGRect(x: p.x - hw, y: p.y - hh * 0.35, width: hw * 2, height: hh))
    }

    private static func expand(_ face: CGRect, widthMul: CGFloat, heightMul: CGFloat, upBias: CGFloat) -> CGRect {
        let cx = face.midX
        let w = face.width * widthMul
        let h = face.height * heightMul
        let top = face.minY - face.height * upBias
        return clamp01(CGRect(x: cx - w * 0.5, y: top, width: w, height: h))
    }

    private static func clamp01(_ r: CGRect) -> CGRect {
        let x = min(1, max(0, r.origin.x))
        let y = min(1, max(0, r.origin.y))
        let right = min(1, max(x + 0.02, r.origin.x + r.width))
        let bottom = min(1, max(y + 0.02, r.origin.y + r.height))
        return CGRect(x: x, y: y, width: right - x, height: bottom - y)
    }
}

struct SubjectTrackingSettings: Equatable {
    /// P 게인. v5: 폭주 방지(2.6→1.2) · 부호 수정과 함께.
    var pGain: Float = 1.2
    /// D 게인(오차 변화율 감쇠).
    var dGain: Float = 0.25
    /// EMA 스무딩(0=즉시 · 1=이전만).
    var emaAlpha: Float = 0.30
    /// 데드존 반폭. 중앙 근처 미세 오차로 요 지속 회전 방지.
    var deadzone: Float = 0.035
    /// 정규화 최대 속도(|v|≤1). 추적 천장 낮춤(폭주 완화).
    var maxSpeed: Float = 0.55
    var invertX: Bool = false
    var invertY: Bool = false
    /// 세로 화면이면 X/Y 축을 바꿔 팬·틸트에 맞춤.
    var portraitSwapAxes: Bool = false
    /// 전면 카메라면 X 부호 반전.
    var frontCamera: Bool = false
    /// 디지털 줌 배율(1…). 줌↑ → 최대 속도 반비례 감소.
    var zoomFactor: Float = 1
    /// 머리 / 상반신 / 몸전체.
    var region: SubjectTrackRegion = .upperBody

    /// v5: TF90 요 폭주 — 부호·게인·데드존·천장.
    static let storageKey = "phonecam.subjectTrack.settings.v5"
    private static let legacyKeys = [
        "phonecam.subjectTrack.settings.v4",
        "phonecam.subjectTrack.settings.v3",
        "phonecam.subjectTrack.settings.v2",
        "phonecam.subjectTrack.settings.v1",
    ]

    static func load() -> SubjectTrackingSettings {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let obj = try? JSONDecoder().decode(Stored.self, from: data) {
            return fromStored(obj, migrateDefaults: false)
        }
        for key in legacyKeys {
            if let data = UserDefaults.standard.data(forKey: key),
               let obj = try? JSONDecoder().decode(Stored.self, from: data) {
                let s = fromStored(obj, migrateDefaults: true)
                s.save()
                UserDefaults.standard.removeObject(forKey: key)
                return s
            }
        }
        return SubjectTrackingSettings()
    }

    private static func fromStored(_ obj: Stored, migrateDefaults: Bool) -> SubjectTrackingSettings {
        var s = SubjectTrackingSettings()
        if migrateDefaults {
            // 영역·반전만 유지. 게인/데드존/속도는 TF88 기본으로 교체.
            s.invertX = obj.invertX
            s.invertY = obj.invertY
            if let raw = obj.region, let r = SubjectTrackRegion(rawValue: raw) {
                s.region = r
            }
            return s
        }
        s.pGain = obj.pGain
        s.dGain = obj.dGain
        s.emaAlpha = obj.emaAlpha
        s.deadzone = obj.deadzone
        s.maxSpeed = obj.maxSpeed
        s.invertX = obj.invertX
        s.invertY = obj.invertY
        if let raw = obj.region, let r = SubjectTrackRegion(rawValue: raw) {
            s.region = r
        }
        return s
    }

    func save() {
        let obj = Stored(
            pGain: pGain, dGain: dGain, emaAlpha: emaAlpha,
            deadzone: deadzone, maxSpeed: maxSpeed,
            invertX: invertX, invertY: invertY,
            region: region.rawValue
        )
        if let data = try? JSONEncoder().encode(obj) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }

    private struct Stored: Codable {
        var pGain: Float
        var dGain: Float
        var emaAlpha: Float
        var deadzone: Float
        var maxSpeed: Float
        var invertX: Bool
        var invertY: Bool
        var region: String?
    }
}

enum SubjectTrackPhase: String, Equatable {
    case idle
    case hunting
    case locked
    case searching
    case stopping
}

struct SubjectTrackTarget: Equatable {
    /// 정규화 박스(x,y,w,h) — 0…1.
    var rect: CGRect
    /// 잠금(초록) vs 탐색(주황).
    var locked: Bool
}

struct SubjectTrackOutput: Equatable {
    var yaw: Float
    var pitch: Float
    var phase: SubjectTrackPhase
    var target: SubjectTrackTarget?
    /// 디버그 오버레이용.
    var errX: Float
    var errY: Float
}

/// PD + EMA · 데드존 · 줌 스케일 · 축 매핑. Latest-value-wins(호출마다 최신 박스만).
final class SubjectTrackingController {
    static let defaultLostSearchSeconds: TimeInterval = 1.5
    static let bleThrottleSeconds: TimeInterval = 0.040
    static let stopPacketCount = 3

    var settings: SubjectTrackingSettings
    private(set) var phase: SubjectTrackPhase = .idle
    private var emaYaw: Float = 0
    private var emaPitch: Float = 0
    private var prevErrX: Float = 0
    private var prevErrY: Float = 0
    private var hasPrevErr = false
    private var lastSeenAt: Date?
    private var lastEmitAt: Date = .distantPast
    private var pendingStopLeft = 0
    private var lastTarget: SubjectTrackTarget?

    init(settings: SubjectTrackingSettings = .load()) {
        self.settings = settings
    }

    func reset() {
        phase = .idle
        emaYaw = 0
        emaPitch = 0
        prevErrX = 0
        prevErrY = 0
        hasPrevErr = false
        lastSeenAt = nil
        pendingStopLeft = 0
        lastTarget = nil
    }

    /// 추적 시작(자동 인물 또는 탭 잠금 대기).
    func start(hunting: Bool = true) {
        reset()
        phase = hunting ? .hunting : .locked
    }

    /// 수동 조이스틱·종료 시 속도 0 정지 패킷 N회.
    @discardableResult
    func requestStopBurst(count: Int = SubjectTrackingController.stopPacketCount) -> SubjectTrackOutput {
        pendingStopLeft = max(pendingStopLeft, count)
        phase = .stopping
        emaYaw = 0
        emaPitch = 0
        hasPrevErr = false
        lastTarget = nil
        return SubjectTrackOutput(yaw: 0, pitch: 0, phase: .stopping, target: nil, errX: 0, errY: 0)
    }

    /// 박스 중심(정규화) 또는 nil(유실). dtSeconds=프레임 간격.
    func update(
        targetCenter: CGPoint?,
        targetRect: CGRect?,
        locked: Bool,
        now: Date = Date(),
        dtSeconds: TimeInterval = 1.0 / 18.0
    ) -> SubjectTrackOutput {
        if pendingStopLeft > 0 {
            pendingStopLeft -= 1
            let done = pendingStopLeft <= 0
            if done { phase = .idle }
            return SubjectTrackOutput(
                yaw: 0, pitch: 0,
                phase: done ? .idle : .stopping,
                target: nil, errX: 0, errY: 0
            )
        }

        if phase == .idle {
            return SubjectTrackOutput(yaw: 0, pitch: 0, phase: .idle, target: nil, errX: 0, errY: 0)
        }

        // BLE ~40ms 쓰로틀 — 호출은 더 자주 와도 속도는 최신만 유지·출력 간격 제한.
        let throttleOk = now.timeIntervalSince(lastEmitAt) >= Self.bleThrottleSeconds

        if let c = targetCenter {
            lastSeenAt = now
            phase = locked ? .locked : .hunting
            let cx = Float(c.x)
            let cy = Float(c.y)
            // 화면 오차(오른쪽 +, 아래 +). 닫힌루프 요는 아래에서 부호 반전.
            var errX = cx - 0.5
            var errY = cy - 0.5
            let dz = max(0, settings.deadzone)
            if abs(errX) < dz { errX = 0 }
            if abs(errY) < dz { errY = 0 }

            if let r = targetRect {
                lastTarget = SubjectTrackTarget(rect: r, locked: locked)
            }

            // 잠금 전(탐색/자동 표시만): 박스는 그리되 stick=0.
            // 자동 인물(몸 중심이 화면 아래)을 따라 바로 움직이면 홈이 위로 밀림(준 TF74).
            guard locked else {
                emaYaw = 0
                emaPitch = 0
                hasPrevErr = false
                return SubjectTrackOutput(
                    yaw: 0, pitch: 0, phase: phase,
                    target: lastTarget, errX: errX, errY: errY
                )
            }

            let dt = Float(max(1e-3, dtSeconds))
            let dErrX = hasPrevErr ? (errX - prevErrX) / dt : 0
            let dErrY = hasPrevErr ? (errY - prevErrY) / dt : 0
            prevErrX = errX
            prevErrY = errY
            hasPrevErr = true

            // 요→roll 닫힌루프: 화면 오른쪽(+errX)에 +roll 넣으면 더 멀어져 빙글 폭주(준 TF89).
            // 부호 반전(−errX)으로 중앙으로 끌어옴. 패드 개루프 요 부호와 별개.
            // 화면 Y 아래(+) → 카메라 위(tilt+)는 −errY.
            var yawCmd = settings.pGain * (-errX) + settings.dGain * (-dErrX)
            var pitchCmd = settings.pGain * (-errY) + settings.dGain * (-dErrY)

            // 축 매핑
            if settings.portraitSwapAxes {
                swap(&yawCmd, &pitchCmd)
            }
            if settings.frontCamera { yawCmd = -yawCmd }
            if settings.invertX { yawCmd = -yawCmd }
            if settings.invertY { pitchCmd = -pitchCmd }

            let zoom = max(1, settings.zoomFactor)
            let maxSp = settings.maxSpeed / zoom
            yawCmd = clamp(yawCmd, -maxSp, maxSp)
            pitchCmd = clamp(pitchCmd, -maxSp, maxSp)

            let a = clamp(settings.emaAlpha, 0, 0.95)
            emaYaw = a * emaYaw + (1 - a) * yawCmd
            emaPitch = a * emaPitch + (1 - a) * pitchCmd

            if throttleOk {
                lastEmitAt = now
                return SubjectTrackOutput(
                    yaw: emaYaw, pitch: emaPitch, phase: phase,
                    target: lastTarget, errX: errX, errY: errY
                )
            }
            // 쓰로틀 안쪽: 최신 EMA는 갱신했지만 속도 0이 아니라 **직전 속도 유지**(Latest-value-wins).
            return SubjectTrackOutput(
                yaw: emaYaw, pitch: emaPitch, phase: phase,
                target: lastTarget, errX: errX, errY: errY
            )
        }

        // 유실
        guard let seen = lastSeenAt else {
            phase = .hunting
            emaYaw = 0
            emaPitch = 0
            return SubjectTrackOutput(yaw: 0, pitch: 0, phase: .hunting, target: nil, errX: 0, errY: 0)
        }
        let lost = now.timeIntervalSince(seen)
        if lost < Self.defaultLostSearchSeconds {
            phase = .searching
            // 탐색 중에는 속도 0(흔들림 방지). 박스는 마지막 유지하지 않음.
            lastTarget = lastTarget.map { SubjectTrackTarget(rect: $0.rect, locked: false) }
            return SubjectTrackOutput(
                yaw: 0, pitch: 0, phase: .searching,
                target: lastTarget, errX: 0, errY: 0
            )
        }
        // 1.5초 후 정지 패킷
        return requestStopBurst()
    }

    private func clamp(_ v: Float, _ lo: Float, _ hi: Float) -> Float {
        min(hi, max(lo, v))
    }
}
