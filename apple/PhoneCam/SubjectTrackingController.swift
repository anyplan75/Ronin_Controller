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
/// 기종별 배율: OM4=피사체보다 작다→키움 · OM5=상반신이 몸전체처럼→좁힘(준 12-19).
enum SubjectTrackRegionBox {
    /// 구역 확장·시드 반폭. 기본=기존 공통값.
    struct Scale {
        var headW: CGFloat
        var headH: CGFloat
        var headUp: CGFloat
        var upperW: CGFloat
        var upperH: CGFloat
        var upperUp: CGFloat
        var fullW: CGFloat
        var fullH: CGFloat
        var fullUp: CGFloat
        var seedHead: (CGFloat, CGFloat)
        var seedUpper: (CGFloat, CGFloat)
        var seedFull: (CGFloat, CGFloat)
    }

    static func scale(for kind: OsmoMobileKind) -> Scale {
        switch kind {
        case .om4:
            // 준: 박스가 피사체보다 작음 → 감지·시드 모두 키움.
            return Scale(
                headW: 1.28, headH: 1.35, headUp: 0.06,
                upperW: 2.40, upperH: 4.20, upperUp: 0.14,
                fullW: 2.70, fullH: 7.80, fullUp: 0.20,
                seedHead: (0.09, 0.12), seedUpper: (0.16, 0.30), seedFull: (0.18, 0.48)
            )
        case .om5:
            // 준: 머리는 OK · 상반신이 몸전체처럼 → 상반신·시드만 좁힘.
            return Scale(
                headW: 1.02, headH: 1.04, headUp: 0.04,
                upperW: 1.40, upperH: 2.10, upperUp: 0.08,
                fullW: 2.00, fullH: 5.40, fullUp: 0.16,
                seedHead: (0.06, 0.085), seedUpper: (0.085, 0.15), seedFull: (0.12, 0.30)
            )
        default:
            return Scale(
                headW: 1.02, headH: 1.04, headUp: 0.04,
                upperW: 1.85, upperH: 3.20, upperUp: 0.12,
                fullW: 2.10, fullH: 6.20, fullUp: 0.18,
                seedHead: (0.06, 0.085), seedUpper: (0.11, 0.22), seedFull: (0.13, 0.36)
            )
        }
    }

    /// face/human 감지 박스를 선택한 구역으로 바꾼다. 원점=좌상단, 0…1.
    static func fromDetection(
        _ r: CGRect,
        region: SubjectTrackRegion,
        frameAspect: CGFloat = 16.0 / 9.0,
        kind: OsmoMobileKind = .unknown
    ) -> CGRect {
        let face = r.standardized.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard face.width > 0.01, face.height > 0.01 else { return clamp01(r) }
        let s = scale(for: kind)
        switch region {
        case .head:
            let head = headSource(face, frameAspect: frameAspect)
            return expand(head, widthMul: s.headW, heightMul: s.headH, upBias: s.headUp)
        case .upperBody:
            // 이미 긴 인물 박스에 또 키우면 몸전체가 됨(OM5 준 보고). 가볍게만 감싼다.
            let aspect = max(frameAspect, 0.01)
            let pixelTall = (face.height / max(face.width, 0.001)) / aspect
            if pixelTall > 1.55 {
                return expand(face, widthMul: 1.08, heightMul: 1.12, upBias: 0.02)
            }
            return expand(face, widthMul: s.upperW, heightMul: s.upperH, upBias: s.upperUp)
        case .fullBody:
            // 준: 전신이 잡혀도 화면을 꽉 채우지 말고 주변에 여백.
            return withFrameMargin(expand(face, widthMul: s.fullW, heightMul: s.fullH, upBias: s.fullUp))
        }
    }

    /// 탭 직후 바로 그릴 시드 박스(감지 전).
    /// `frameAspect`는 세운 영상 가로/세로. 시드 숫자는 가로 16:9 기준이라 세로에서는 픽셀 비율을 맞춘다.
    static func seed(
        around p: CGPoint,
        region: SubjectTrackRegion,
        frameAspect: CGFloat = 16.0 / 9.0,
        kind: OsmoMobileKind = .unknown
    ) -> CGRect {
        let s = scale(for: kind)
        let (hw0, hh0): (CGFloat, CGFloat) = {
            switch region {
            case .head: return s.seedHead
            case .upperBody: return s.seedUpper
            case .fullBody: return s.seedFull
            }
        }()
        let (hw, hh) = orientHalf(hw: hw0, hh: hh0, frameAspect: frameAspect)
        let box = clamp01(CGRect(x: p.x - hw, y: p.y - hh * 0.35, width: hw * 2, height: hh))
        return region == .fullBody ? withFrameMargin(box) : box
    }

    /// 전신 박스 최대 크기·가장자리 여백(한쪽 약 8%). 꽉 찬 인식도 화면 가장자리에 틈을 남김.
    static let fullBodyEdgeMargin: CGFloat = 0.08

    static func withFrameMargin(_ r: CGRect, margin: CGFloat = fullBodyEdgeMargin) -> CGRect {
        let m = max(0, min(0.2, margin))
        let maxW = max(0.2, 1 - 2 * m)
        let maxH = max(0.2, 1 - 2 * m)
        var box = r.standardized
        let w = min(box.width, maxW)
        let h = min(box.height, maxH)
        var x = box.midX - w * 0.5
        var y = box.midY - h * 0.5
        x = min(1 - m - w, max(m, x))
        y = min(1 - m - h, max(m, y))
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// 가로에서 맞춘 반폭·반높이를 지금 화면 비율의 정규화 값으로.
    static func orientHalf(hw: CGFloat, hh: CGFloat, frameAspect: CGFloat) -> (CGFloat, CGFloat) {
        let aspect = max(frameAspect, 0.01)
        if aspect >= 1 { return (hw, hh) }
        let land = 1 / aspect
        return (hw * land, hh / land)
    }

    /// 인물(상반신) 박스의 위쪽을 머리 크기로 자른다. 얼굴 박스에는 쓰지 않는다.
    static func headCrop(_ r: CGRect) -> CGRect {
        let body = r.standardized
        let h = min(body.height * 0.36, max(body.width * 0.92, 0.06))
        let w = min(body.width * 0.62, h * 1.05)
        return clamp01(CGRect(x: body.midX - w * 0.5, y: body.minY, width: w, height: h))
    }

    /// 픽셀로 아주 긴 박스만 상반신으로 본다. 가로 얼굴은 정규화 높이가 커도 얼굴로 둔다.
    static func headSource(_ r: CGRect, frameAspect: CGFloat = 16.0 / 9.0) -> CGRect {
        let face = r.standardized
        let aspect = max(frameAspect, 0.01)
        let pixelTall = (face.height / max(face.width, 0.001)) / aspect
        if pixelTall <= 1.85 {
            return face
        }
        return headCrop(face)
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

/// 잠금 유지·박스 흔들림. 잠근 뒤에는 가까운 대상만 받고, 다른 인물로 자동 전환하지 않는다.
enum SubjectTrackLock {
    /// 잠금 중심에서 이보다 멀면 다른 대상으로 본다.
    static let maxCenterJump: CGFloat = 0.28
    /// 객체 추적 한 프레임 크기 비율 한도.
    static let maxSizeRatio: CGFloat = 1.45
    static let minSizeRatio: CGFloat = 0.68

    static func centerDistance(_ a: CGRect, _ b: CGRect) -> CGFloat {
        hypot(a.midX - b.midX, a.midY - b.midY)
    }

    /// 겹친 넓이 / 합친 넓이.
    static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let inter = a.intersection(b)
        if inter.isNull { return 0 }
        let u = a.width * a.height + b.width * b.height - inter.width * inter.height
        return u > 0 ? inter.width * inter.height / u : 0
    }

    /// Control이 「지금 박스로 잠금」을 뜻할 때 보내는 고정 탭 자리(iPhone·Android Control 공통).
    static let togglePoint = CGPoint(x: 0.5, y: 0.42)

    /// 탭으로 잠글 자리. 주황 박스 안(약간 여유)이나 잠금 버튼이면 박스 중심, 다른 곳을 찍었으면 찍은 자리.
    static func tapSeed(tap: CGPoint, orange: CGRect?) -> CGPoint {
        guard let orange else { return tap }
        let isToggle = hypot(tap.x - togglePoint.x, tap.y - togglePoint.y) < 0.002
        if isToggle || orange.insetBy(dx: -0.04, dy: -0.04).contains(tap) {
            return CGPoint(x: orange.midX, y: orange.midY)
        }
        return tap
    }

    /// 탭한 사람 고르기. 탭이 들어간 박스가 먼저, 없으면 아주 가까운 박스만. 멀면 nil(찍은 자리를 그대로 잠금).
    static func tapped(_ tap: CGPoint, regionRects: [CGRect]) -> Int? {
        func d(_ i: Int) -> CGFloat { hypot(regionRects[i].midX - tap.x, regionRects[i].midY - tap.y) }
        let inside = regionRects.indices.filter { regionRects[$0].contains(tap) }
        if let hit = inside.min(by: { d($0) < d($1) }) { return hit }
        return regionRects.indices.filter { d($0) < 0.15 }.min(by: { d($0) < d($1) })
    }

    /// 객체 추적 박스가 한 프레임에 너무 뛰거나 크기가 급변하면 버린다.
    static func acceptsTracker(candidate: CGRect, locked: CGRect) -> Bool {
        if centerDistance(candidate, locked) > maxCenterJump { return false }
        let wr = candidate.width / max(locked.width, 0.02)
        let hr = candidate.height / max(locked.height, 0.02)
        if wr > maxSizeRatio || wr < minSizeRatio { return false }
        if hr > maxSizeRatio || hr < minSizeRatio { return false }
        return true
    }
}

/// 고른 대상의 색 지문(색상·밝기 분포). 다시 잡을 때 같은 대상인지 비교만 하고 저장·전송하지 않는다.
struct SubjectAppearance: Equatable {
    static let hueBins = 12
    static let grayBins = 6
    static let binCount = hueBins * 2 + grayBins
    /// 합 1.
    private(set) var bins: [Float]

    init?(bins raw: [Float]) {
        let total = raw.reduce(0, +)
        guard raw.count == Self.binCount, total > 0 else { return nil }
        bins = raw.map { $0 / total }
    }

    /// 0…1. 1 = 같은 분포(Bhattacharyya 계수).
    func similarity(to other: SubjectAppearance) -> Float {
        var sum: Float = 0
        for i in 0..<Self.binCount { sum += (bins[i] * other.bins[i]).squareRoot() }
        return min(1, sum)
    }

    /// 조명·자세가 천천히 바뀌는 만큼만 따라간다.
    func blended(with next: SubjectAppearance, keep: Float) -> SubjectAppearance {
        var out = self
        for i in 0..<Self.binCount { out.bins[i] = keep * bins[i] + (1 - keep) * next.bins[i] }
        return out
    }

    /// 한 화소를 칸에 나눠 담는다. 이웃 칸에도 나눠 경계의 작은 색 변화로 값이 튀지 않게.
    static func add(r: Float, g: Float, b: Float, to bins: inout [Float]) {
        let maxV = max(r, g, b), minV = min(r, g, b), delta = maxV - minV
        let sat = maxV > 0 ? delta / maxV : 0
        if sat < 0.2 || maxV < 0.15 {
            let pos = maxV * Float(grayBins - 1)
            let lo = min(grayBins - 1, Int(pos)), hi = min(grayBins - 1, lo + 1)
            let f = pos - Float(lo)
            bins[hueBins * 2 + lo] += 1 - f
            bins[hueBins * 2 + hi] += f
            return
        }
        var hue: Float
        if maxV == r { hue = (g - b) / delta } else if maxV == g { hue = 2 + (b - r) / delta } else { hue = 4 + (r - g) / delta }
        if hue < 0 { hue += 6 }
        let pos = hue / 6 * Float(hueBins)
        let lo = Int(pos) % hueBins, hi = (lo + 1) % hueBins
        let f = pos - Float(Int(pos))
        let base = maxV < 0.5 ? 0 : hueBins
        bins[base + lo] += 1 - f
        bins[base + hi] += f
    }

    /// 색을 잴 칸. 머리만 고르면 피부색은 다들 비슷해서 옷까지 내려 잰다.
    static func sampleRect(for box: CGRect, region: SubjectTrackRegion) -> CGRect {
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        if region == .head {
            return CGRect(x: box.minX - box.width * 0.3, y: box.minY,
                          width: box.width * 1.6, height: box.height * 2.2).intersection(unit)
        }
        return box.insetBy(dx: box.width * 0.15, dy: box.height * 0.10).intersection(unit)
    }
}

/// 놓친 뒤 「같은 대상」만 다시 고르는 규칙. 확실하지 않으면 nil — 멈춰서 기다린다.
enum SubjectReacquire {
    struct Candidate: Equatable {
        /// 구역 박스.
        var rect: CGRect
        /// 고른 대상과의 색 비슷함. nil = 못 잼(조명 급변 등) → 겹침으로만 판단.
        var similarity: Float?
    }

    static let minSimilarity: Float = 0.75
    /// 자리가 멀수록 색이 더 비슷해야 한다.
    static let farPenalty: Float = 0.35
    static let maxSimilarityNeeded: Float = 0.90
    static let minOverlapWithoutColor: CGFloat = 0.3
    /// 비슷함 차이가 이보다 작으면 색만으로 구분하지 못한 것으로 본다.
    static let ambiguousMargin: Float = 0.06

    /// 놓친 시간만큼 찾는 범위를 넓힌다(화면 비율).
    static func radius(lostFor: TimeInterval) -> CGFloat {
        min(0.6, 0.16 + 0.12 * CGFloat(max(0, lostFor)))
    }

    static func requiredSimilarity(distance: CGFloat) -> Float {
        min(maxSimilarityNeeded, minSimilarity + farPenalty * Float(distance))
    }

    static func pick(lock: CGRect, candidates: [Candidate], lostFor: TimeInterval) -> Int? {
        let reach = radius(lostFor: lostFor)
        let passed = candidates.indices.filter { i in
            let c = candidates[i]
            let d = SubjectTrackLock.centerDistance(c.rect, lock)
            let ratio = c.rect.height / max(lock.height, 0.02)
            guard d <= reach, ratio > 0.5, ratio < 2.0 else { return false }
            if let s = c.similarity { return s >= requiredSimilarity(distance: d) }
            return SubjectTrackLock.overlap(c.rect, lock) >= minOverlapWithoutColor
        }
        func looks(_ i: Int) -> Float { candidates[i].similarity ?? 0 }
        guard let best = passed.max(by: { looks($0) < looks($1) }) else { return nil }
        // 같은 사람의 얼굴·몸 박스는 한 명으로 친다.
        let rivals = passed.filter { i in
            i != best && looks(best) - looks(i) < ambiguousMargin
                && SubjectTrackLock.overlap(candidates[i].rect, candidates[best].rect) < 0.3
                && SubjectTrackLock.centerDistance(candidates[i].rect, candidates[best].rect) > 0.06
        }
        guard !rivals.isEmpty else { return best }
        // 옷이 비슷한 사람이 여럿이면 마지막 자리에 뚜렷하게 가까운 쪽만. 아니면 기다린다.
        let byDistance = (rivals + [best]).sorted {
            SubjectTrackLock.centerDistance(candidates[$0].rect, lock)
                < SubjectTrackLock.centerDistance(candidates[$1].rect, lock)
        }
        let near = SubjectTrackLock.centerDistance(candidates[byDistance[0]].rect, lock)
        let next = SubjectTrackLock.centerDistance(candidates[byDistance[1]].rect, lock)
        return near <= 0.10 && near < next * 0.5 ? byDistance[0] : nil
    }
}

/// 네모 중심은 가볍게, 크기는 더 천천히 따라가게 해서 크기 깜빡임을 줄인다.
struct SubjectTrackBoxSmooth {
    var rect: CGRect?
    var centerKeep: CGFloat = 0.22
    var sizeKeep: CGFloat = 0.62
    var maxSizeStep: CGFloat = 0.10

    mutating func reset() {
        rect = nil
    }

    mutating func apply(_ next: CGRect) -> CGRect {
        guard let prev = rect else {
            rect = next
            return next
        }
        let cx = centerKeep * prev.midX + (1 - centerKeep) * next.midX
        let cy = centerKeep * prev.midY + (1 - centerKeep) * next.midY
        var w = sizeKeep * prev.width + (1 - sizeKeep) * next.width
        var h = sizeKeep * prev.height + (1 - sizeKeep) * next.height
        w = min(prev.width * (1 + maxSizeStep), max(prev.width * (1 - maxSizeStep), w))
        h = min(prev.height * (1 + maxSizeStep), max(prev.height * (1 - maxSizeStep), h))
        w = max(0.02, w)
        h = max(0.02, h)
        let out = CGRect(x: cx - w * 0.5, y: cy - h * 0.5, width: w, height: h)
        rect = out
        return out
    }
}

struct SubjectTrackingSettings: Equatable {
    /// P 게인. 따라가기↑(피사체 놓침 방지).
    var pGain: Float = 1.55
    /// D 게인(오차 변화율 감쇠).
    var dGain: Float = 0.20
    /// EMA 스무딩(0=즉시 · 1=이전만). v7: 0.30→0.18.
    var emaAlpha: Float = 0.18
    /// 데드존 반폭(기본 5%). 안이면 dX/dY·속도 0.
    var deadzone: Float = 0.05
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

    /// v7: 머리 범위·반응. v6 저장값은 영역·반전·직접 바꾼 P만 유지.
    static let storageKey = "phonecam.subjectTrack.settings.v7"
    private static let legacyKeys = [
        "phonecam.subjectTrack.settings.v6",
        "phonecam.subjectTrack.settings.v5",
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
            // 영역·반전 유지. 예전 기본 P(1.2)만 새 반응으로. 직접 바꾼 P는 그대로.
            s.invertX = obj.invertX
            s.invertY = obj.invertY
            if abs(obj.pGain - 1.2) > 0.001 {
                s.pGain = obj.pGain
            }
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
    var centerX: Float = 0.5
    var centerY: Float = 0.5
    var modelMul: Float = 1
}

/// 추적이 따라가는 속도 3단. 손 조작 표(`OsmoStickSpeed`)와 따로다. Android `SubjectTrackSpeed`와 같은 값.
enum SubjectTrackSpeed {
    struct Profile: Equatable {
        /// 최대 출력(0~1).
        let ceiling: Float
        /// 화면 오차 1.0당 출력. 크면 빨리 붙지만 지나치기 쉽다.
        let gain: Float
        /// 초당 출력 증가·감소 한도.
        let accel: Float
        let brake: Float
    }

    static let normal = 1
    static let om4: [Profile] = [
        // 2026-12-29: 흔들림을 줄이려다 최대 출력·반응이 너무 낮아 따라가기가 거의 멈춤.
        // 느림도 짐벌이 움직이는 출력 위에 두고, 가감속만으로 부드럽게 한다.
        Profile(ceiling: 0.70, gain: 4.4, accel: 2.2, brake: 3.6),
        Profile(ceiling: 0.86, gain: 6.0, accel: 3.2, brake: 5.2),
        Profile(ceiling: 0.96, gain: 6.4, accel: 4.0, brake: 6.2),
    ]
    /// OM5/6/7은 보통이 이전 속도 그대로.
    static let otherFactor: [Float] = [0.6, 1.0, 1.25]

    /// 모르는 값·빠진 값은 보통.
    static func tier(_ raw: Int?) -> Int {
        guard let raw, om4.indices.contains(raw) else { return normal }
        return raw
    }
}

/// PD + EMA · 데드존(5–7%) · 기종 배율(한곳) · 줌 스케일.
final class SubjectTrackingController {
    static let defaultLostSearchSeconds: TimeInterval = 1.5
    static let bleThrottleSeconds: TimeInterval = 0.033
    static let stopPacketCount = 3
    /// 팬(좌우) 조준 X — 화면 가로 중앙(준: 「좌우로 보는 건 센터」).
    static let aimPanX: Float = 0.5
    /// 머리 구역 틸트 조준 Y — 프레임 위쪽 1/3.
    static let aimHeadTiltY: Float = 1.0 / 3.0
    /// OM5 추적 EMA 하한(이전 비중). 기본 0.18보다 커야 04/0C가 부드러움.
    static let om5EmaAlpha: Float = 0.55
    /// OM5 한 갱신당 정규화 stick 최대 변화(슬루).
    static let om5SlewPerUpdate: Float = 0.08
    /// OM5 데드존 하한(정규화 반폭).
    static let om5DeadzoneFloor: Float = 0.07
    /// OM4 추적 EMA. 0이면 감지 흔들림이 그대로 짐벌로 간다.
    static let om4EmaAlpha: Float = 0.20
    /// OM4 P 기준. 설정에서 이보다 올린 만큼만 단별 반응에 곱한다.
    static let om4PGainFloor: Float = 2.2
    /// 인식 간격이 이보다 길면 그 비율만큼 반응을 낮춘다(늦은 위치로 세게 밀면 지나친다).
    static let om4GainRefSeconds: Float = 0.06
    /// 한 번에 이 시간분보다 크게 속도를 바꾸지 않는다.
    static let om4MaxStepSeconds: Float = 0.12
    /// OM4 데드존 하한(~5%).
    static let om4DeadzoneFloor: Float = 0.05

    var settings: SubjectTrackingSettings
    /// 0 느림 · 1 보통 · 2 빠름. 추적 중에 바꿔도 가감속 한도 안에서 이어진다.
    var speedTier = SubjectTrackSpeed.normal
    private var goalYaw: Float = 0
    private var goalPitch: Float = 0
    private var averageDt: Float = 0
    private var lastStepAt: Date?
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
        clearOm4Motion()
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
        clearOm4Motion()
        lastTarget = nil
        return SubjectTrackOutput(
            yaw: 0, pitch: 0, phase: .stopping, target: nil,
            errX: 0, errY: 0, centerX: 0.5, centerY: 0.5, modelMul: 1
        )
    }

    /// 고른 대상을 놓쳐 기다리는 동안. OM4는 감속해서 0, 다른 기종은 바로 0 · 추적은 켜 둠(1.5초 자동 종료 없음).
    func hold(rect: CGRect, now: Date = Date(), modelKind: OsmoMobileKind = .unknown) -> SubjectTrackOutput {
        if pendingStopLeft > 0 || phase == .idle {
            return update(targetCenter: nil, targetRect: nil, locked: false, now: now, modelKind: modelKind)
        }
        phase = .searching
        lastSeenAt = now
        if modelKind == .om4 {
            let dt = Float(lastStepAt.map { now.timeIntervalSince($0) } ?? 0)
            goalYaw = 0
            goalPitch = 0
            stepOm4(dt: dt, now: now)
        } else {
            emaYaw = 0
            emaPitch = 0
        }
        hasPrevErr = false
        lastTarget = SubjectTrackTarget(rect: rect, locked: true)
        return SubjectTrackOutput(
            yaw: emaYaw, pitch: emaPitch, phase: .searching, target: lastTarget, errX: 0, errY: 0,
            centerX: Float(rect.midX), centerY: Float(rect.midY),
            modelMul: OsmoModelGain.trackMultiplier(for: modelKind)
        )
    }

    /// 박스 중심(정규화) 또는 nil(유실). dtSeconds=프레임 간격.
    func update(
        targetCenter: CGPoint?,
        targetRect: CGRect?,
        locked: Bool,
        now: Date = Date(),
        dtSeconds: TimeInterval = 1.0 / 18.0,
        modelKind: OsmoMobileKind = .unknown
    ) -> SubjectTrackOutput {
        let mul = OsmoModelGain.trackMultiplier(for: modelKind)
        if pendingStopLeft > 0 {
            pendingStopLeft -= 1
            let done = pendingStopLeft <= 0
            if done { phase = .idle }
            return SubjectTrackOutput(
                yaw: 0, pitch: 0,
                phase: done ? .idle : .stopping,
                target: nil, errX: 0, errY: 0, centerX: 0.5, centerY: 0.5, modelMul: mul
            )
        }

        if phase == .idle {
            return SubjectTrackOutput(
                yaw: 0, pitch: 0, phase: .idle, target: nil,
                errX: 0, errY: 0, centerX: 0.5, centerY: 0.5, modelMul: mul
            )
        }

        // BLE ~33ms 쓰로틀 — 호출은 더 자주 와도 속도는 최신만 유지·출력 간격 제한.
        let throttleOk = now.timeIntervalSince(lastEmitAt) >= Self.bleThrottleSeconds

        if let c = targetCenter {
            lastSeenAt = now
            phase = locked ? .locked : .hunting
            let cx = Float(c.x)
            let cy = Float(c.y)
            // 조준점(준): 좌우(팬)=항상 화면 가로 중앙. 머리일 때만 세로=위쪽 1/3, 그 외=중앙.
            let aimX = Self.aimPanX
            let aimY = settings.region == .head ? Self.aimHeadTiltY : 0.5
            // 화면 오차(오른쪽 +, 아래 +). 닫힌루프 요는 아래에서 부호 반전.
            // 데드존 안 → OFF(0). 이중 클램프 없이 여기서만.
            var errX = cx - aimX
            var errY = cy - aimY
            // OM5: 미세 오차→04/0C 잔떨림. OM4: 5%로 잠금 빨리.
            let dz: Float
            switch modelKind {
            case .om5: dz = max(0, max(settings.deadzone, Self.om5DeadzoneFloor))
            case .om4: dz = max(0, max(settings.deadzone, Self.om4DeadzoneFloor))
            default: dz = max(0, settings.deadzone)
            }
            if modelKind == .om4 {
                // 데드존 밖에서 바로 큰 속도가 나오지 않게, 남은 오차만 쓴다.
                errX = Self.softDeadzone(errX, dz)
                errY = Self.softDeadzone(errY, dz)
            } else {
                if abs(errX) < dz { errX = 0 }
                if abs(errY) < dz { errY = 0 }
            }

            if let r = targetRect {
                lastTarget = SubjectTrackTarget(rect: r, locked: locked)
            }

            // 잠금 전(탐색/자동 표시만): 박스는 그리되 stick=0.
            // 자동 인물(몸 중심이 화면 아래)을 따라 바로 움직이면 홈이 위로 밀림(준 TF74).
            guard locked else {
                emaYaw = 0
                emaPitch = 0
                hasPrevErr = false
                clearOm4Motion()
                return SubjectTrackOutput(
                    yaw: 0, pitch: 0, phase: phase,
                    target: lastTarget, errX: errX, errY: errY,
                    centerX: cx, centerY: cy, modelMul: mul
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
            // PD × 기종 배율(한곳). Adapter에서 다시 곱하지 않음.
            let zoom = max(1, settings.zoomFactor)
            let tier = SubjectTrackSpeed.tier(speedTier)
            let pGain: Float
            let dGain: Float
            let maxSp: Float
            if modelKind == .om4 {
                averageDt = averageDt == 0 ? dt : 0.7 * averageDt + 0.3 * dt
                let profile = SubjectTrackSpeed.om4[tier]
                let userScale = max(settings.pGain, Self.om4PGainFloor) / Self.om4PGainFloor
                // 줌이면 같은 회전도 화면에서 더 크게 움직이므로 반응도 같이 나눈다.
                pGain = profile.gain * userScale * min(1, Self.om4GainRefSeconds / averageDt) / zoom
                dGain = pGain * settings.dGain
                maxSp = profile.ceiling / zoom
            } else {
                let factor = SubjectTrackSpeed.otherFactor[tier]
                pGain = settings.pGain * mul * factor
                dGain = settings.dGain * mul * factor
                maxSp = settings.maxSpeed * factor / zoom
            }
            var yawCmd = pGain * (-errX) + dGain * (-dErrX)
            var pitchCmd = pGain * (-errY) + dGain * (-dErrY)

            // 축 매핑
            if settings.portraitSwapAxes {
                swap(&yawCmd, &pitchCmd)
            }
            if settings.frontCamera { yawCmd = -yawCmd }
            if settings.invertX { yawCmd = -yawCmd }
            if settings.invertY { pitchCmd = -pitchCmd }

            yawCmd = clamp(yawCmd, -maxSp, maxSp)
            pitchCmd = clamp(pitchCmd, -maxSp, maxSp)

            if modelKind == .om5 {
                // OM5 04/0C 확인 프로필 유지(준 TF103).
                let a = clamp(max(settings.emaAlpha, Self.om5EmaAlpha), 0, 0.95)
                let filteredYaw = a * emaYaw + (1 - a) * yawCmd
                let filteredPitch = a * emaPitch + (1 - a) * pitchCmd
                emaYaw = Self.approach(emaYaw, toward: filteredYaw, maxStep: Self.om5SlewPerUpdate)
                emaPitch = Self.approach(emaPitch, toward: filteredPitch, maxStep: Self.om5SlewPerUpdate)
            } else if modelKind == .om4 {
                let a = Self.om4EmaAlpha
                goalYaw = a * goalYaw + (1 - a) * yawCmd
                goalPitch = a * goalPitch + (1 - a) * pitchCmd
                stepOm4(dt: dt, now: now)
            } else {
                let a = clamp(settings.emaAlpha, 0, 0.95)
                emaYaw = a * emaYaw + (1 - a) * yawCmd
                emaPitch = a * emaPitch + (1 - a) * pitchCmd
            }

            if throttleOk {
                lastEmitAt = now
            }
            return SubjectTrackOutput(
                yaw: emaYaw, pitch: emaPitch, phase: phase,
                target: lastTarget, errX: errX, errY: errY,
                centerX: cx, centerY: cy, modelMul: mul
            )
        }

        // 유실
        guard let seen = lastSeenAt else {
            phase = .hunting
            emaYaw = 0
            emaPitch = 0
            return SubjectTrackOutput(
                yaw: 0, pitch: 0, phase: .hunting, target: nil,
                errX: 0, errY: 0, centerX: 0.5, centerY: 0.5, modelMul: mul
            )
        }
        let lost = now.timeIntervalSince(seen)
        if lost < Self.defaultLostSearchSeconds {
            phase = .searching
            lastTarget = lastTarget.map { SubjectTrackTarget(rect: $0.rect, locked: false) }
            return SubjectTrackOutput(
                yaw: 0, pitch: 0, phase: .searching,
                target: lastTarget, errX: 0, errY: 0, centerX: 0.5, centerY: 0.5, modelMul: mul
            )
        }
        return requestStopBurst()
    }

    /// 목표 속도까지 단별 가감속 한도 안에서만 움직인다. 출발·정지·반전·단 변경·놓침이 모두 여기를 지난다.
    private func stepOm4(dt: Float, now: Date) {
        lastStepAt = now
        let profile = SubjectTrackSpeed.om4[SubjectTrackSpeed.tier(speedTier)]
        let seconds = min(max(dt, 0), Self.om4MaxStepSeconds)
        emaYaw = Self.ramp(emaYaw, toward: goalYaw, profile: profile, seconds: seconds)
        emaPitch = Self.ramp(emaPitch, toward: goalPitch, profile: profile, seconds: seconds)
    }

    private static func ramp(
        _ current: Float, toward goal: Float, profile: SubjectTrackSpeed.Profile, seconds: Float
    ) -> Float {
        let braking = abs(goal) < abs(current) || goal * current < 0
        return approach(current, toward: goal, maxStep: (braking ? profile.brake : profile.accel) * seconds)
    }

    private func clearOm4Motion() {
        goalYaw = 0
        goalPitch = 0
        averageDt = 0
        lastStepAt = nil
    }

    private func clamp(_ v: Float, _ lo: Float, _ hi: Float) -> Float {
        min(hi, max(lo, v))
    }

    /// 데드존 안은 0, 밖은 경계만큼 빼서 작은 흔들림이 큰 속도로 뛰지 않게.
    static func softDeadzone(_ err: Float, _ dz: Float) -> Float {
        let a = abs(err)
        if a < dz { return 0 }
        return err > 0 ? (a - dz) : -(a - dz)
    }

    /// 현재값에서 목표로 maxStep 이하만 이동(OM5 슬루용).
    static func approach(_ current: Float, toward target: Float, maxStep: Float) -> Float {
        let step = max(0, maxStep)
        let d = target - current
        if abs(d) <= step { return target }
        return current + (d > 0 ? step : -step)
    }
}
