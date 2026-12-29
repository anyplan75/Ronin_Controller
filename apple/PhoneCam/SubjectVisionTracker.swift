import Foundation
import CoreVideo
import CoreGraphics
#if canImport(Vision)
import Vision
#endif

/// Vision 기반 인물·객체 추적(≤480p · 15~20fps 샘플링은 호출측에서).
/// Tap-to-Track: 탭 정규화 좌표로 객체 잠금. 자동: 가장 크거나 중앙에 가까운 인물.
/// 구역(머리/상반신/몸전체)은 감지 박스를 `SubjectTrackRegionBox`로 바꾼 뒤 조준·표시.
final class SubjectVisionTracker {
    struct Detection {
        var rect: CGRect
        var confidence: Float
        var isHuman: Bool
        /// 얼굴 박스면 true. 인물(상반신) 박스면 false.
        var isFace: Bool = true
        /// 고른 대상을 놓쳐 마지막 자리만 보여 주는 중. 서비스가 짧게 따라간 뒤 짐벌을 세운다.
        var waiting: Bool = false
    }

    var region: SubjectTrackRegion = .upperBody {
        didSet {
            // 구역을 바꾸면 박스 크기·색 지문 기준이 달라진다. 같은 사람 위쪽에서 새 구역으로 다시 잠금.
            guard region != oldValue, let r = lockedRect else { return }
            tapToTrack(at: CGPoint(x: r.midX, y: r.minY + r.height * 0.2))
        }
    }
    /// 세운 추적 영상 가로/세로. 시드 박스 픽셀 비율용.
    var frameAspect: CGFloat = 16.0 / 9.0
    /// 기종별 박스 배율(OM4 키움 · OM5 상반신 좁힘).
    var modelKind: OsmoMobileKind = .unknown

    private(set) var lockedRect: CGRect?
    private var tapPoint: CGPoint?
    /// 사람을 골랐는지. 물건을 골랐으면 사람이 아니라 그 자리를 다시 확인한다.
    private var lockedIsHuman = true
    /// 고른 대상의 색 지문과, 그때 화면 전체의 색(조명 급변 구분용).
    private var appearance: SubjectAppearance?
    private var sceneAppearance: SubjectAppearance?
    private var framesSinceCheck = 0
    private var mismatchCount = 0
    /// 색까지 맞다고 확인된 마지막 자리. 다른 대상으로 끌려간 것을 알아채면 여기서 기다린다.
    private var verifiedRect: CGRect?
    /// 물건을 다시 확인할 때 쓰는 처음 크기. 가려지며 줄어든 박스로 다시 시작하지 않게.
    private var lockSize: CGSize?
    private var weakCount = 0
    private var lostAt: Date?
    /// 다시 잡기 후보. 두 프레임 연속 같은 자리여야 확정.
    private var pendingRect: CGRect?
    #if canImport(Vision)
    private var objectRequest: VNTrackObjectRequest?
    private var sequenceHandler = VNSequenceRequestHandler()
    #endif

    /// 이보다 낮으면 믿지 않는다(대상이 사라지면 0.01 근처로 떨어짐).
    static let minTrackerConfidence: Float = 0.20
    /// 낮은 신뢰도를 이 프레임 수까지는 순간 흔들림으로 보고 마지막 자리를 유지.
    static let weakFrameGrace = 2
    /// 색 지문 확인 간격(프레임)과, 연속으로 다르면 놓친 것으로 볼 횟수.
    static let checkEveryFrames = 2
    static let maxMismatch = 2
    static let driftSimilarity: Float = 0.65
    /// 이 이상일 때만 자리·지문을 「확인됨」으로 저장. 반쯤 가려진 상태를 기준으로 삼지 않게.
    static let verifiedSimilarity: Float = 0.85
    static let lightingChangeSimilarity: Float = 0.80

    func clearLock() {
        lockedRect = nil
        tapPoint = nil
        lockedIsHuman = true
        resetIdentity()
        #if canImport(Vision)
        dropObjectTrack()
        #endif
    }

    private func resetIdentity() {
        appearance = nil
        sceneAppearance = nil
        framesSinceCheck = 0
        mismatchCount = 0
        verifiedRect = nil
        lockSize = nil
        weakCount = 0
        lostAt = nil
        pendingRect = nil
    }

    /// 프리뷰 탭(정규화 0…1). 즉시 시드 잠금 + 다음 프레임에서 근처 인물/객체 갱신.
    func tapToTrack(at normalized: CGPoint) {
        let p = CGPoint(
            x: min(1, max(0, normalized.x)),
            y: min(1, max(0, normalized.y))
        )
        tapPoint = p
        // 즉시 시드 — 다음 프레임 전에도 stick/박스가 동작(준: 탭 후 무반응).
        lockedRect = SubjectTrackRegionBox.seed(around: p, region: region, frameAspect: frameAspect, kind: modelKind)
        resetIdentity()
        #if canImport(Vision)
        dropObjectTrack()
        #endif
    }

    /// pixelBuffer는 BGRA/또는 Vision이 받는 포맷. 결과는 정규화(원점=좌상단, Vision은 좌하단 → 변환).
    func process(pixelBuffer: CVPixelBuffer, now: Date = Date()) -> Detection? {
        #if canImport(Vision)
        // 1) 기존 객체 추적 유지(이미 구역 박스로 시드됨)
        if let held = continueObjectTrack(pixelBuffer: pixelBuffer) { return held }

        // 2) 얼굴(+가능하면 인물) 감지 → 구역 박스로 변환
        let anchors = detectAnchors(pixelBuffer: pixelBuffer)

        // 탭 잠금: 탭이 들어간 사람 → 없으면 찍은 자리 그대로(멀리 있는 다른 사람으로 옮기지 않음)
        if let tap = tapPoint {
            tapPoint = nil
            let boxes = anchorsForRegion(anchors)
            let regions = boxes.map(regionRect)
            if let i = SubjectTrackLock.tapped(tap, regionRects: regions) {
                return beginLock(pixelBuffer: pixelBuffer, rect: regions[i], confidence: boxes[i].confidence, isHuman: true)
            }
            let seed = SubjectTrackRegionBox.seed(
                around: tap, region: region, frameAspect: frameAspect, kind: modelKind
            )
            if seed.width > 0.02, seed.height > 0.02 {
                return beginLock(pixelBuffer: pixelBuffer, rect: seed, confidence: 0.4, isHuman: false)
            }
        }

        if let lock = lockedRect {
            // 잠금 뒤에는 고른 대상만. 확실하지 않으면 마지막 자리를 보여 주며 기다린다.
            if let found = reacquire(lock: lock, anchors: anchors, pixelBuffer: pixelBuffer, now: now) {
                return found
            }
            return Detection(rect: lock, confidence: 0, isHuman: lockedIsHuman, waiting: true)
        }

        // 자동: 가장 크거나 중앙에 가까운 인물 → 구역(잠금 전에만)
        guard let pick = pickAuto(anchorsForRegion(anchors)) else { return nil }
        return Detection(rect: regionRect(pick), confidence: pick.confidence, isHuman: true)
        #else
        return nil
        #endif
    }

    private func regionRect(_ d: Detection) -> CGRect {
        SubjectTrackRegionBox.fromDetection(d.rect, region: region, frameAspect: frameAspect, kind: modelKind)
    }

    #if canImport(Vision)
    /// 얼굴 우선, 없으면 인물 사각형(상반신/몸전체 요청에 맞춤).
    private func detectAnchors(pixelBuffer: CVPixelBuffer) -> [Detection] {
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, options: [:])
        var out: [Detection] = []

        let face = VNDetectFaceRectanglesRequest()
        try? handler.perform([face])
        for obs in face.results ?? [] {
            out.append(Detection(rect: visionToUI(obs.boundingBox), confidence: obs.confidence, isHuman: true, isFace: true))
        }
        // 얼굴이 있어도 상반신/몸 폴백을 같이 모아 원거리·옆모습 인식↑(오탐은 IOU·스코어로 걸름).
        let human = VNDetectHumanRectanglesRequest()
        if #available(iOS 15.0, *) {
            human.upperBodyOnly = (region != .fullBody)
        }
        try? handler.perform([human])
        for obs in human.results ?? [] {
            out.append(Detection(rect: visionToUI(obs.boundingBox), confidence: obs.confidence, isHuman: true, isFace: false))
        }
        return out
    }

    /// 머리 구역: 얼굴이 있으면 얼굴만. 없으면 인물 박스 위쪽을 머리 후보로.
    private func anchorsForRegion(_ boxes: [Detection]) -> [Detection] {
        guard region == .head else { return boxes }
        let faces = boxes.filter(\.isFace)
        if !faces.isEmpty { return faces }
        return boxes.map { det in
            var head = det
            head.rect = SubjectTrackRegionBox.headCrop(det.rect)
            return head
        }
    }

    private func dropObjectTrack() {
        objectRequest = nil
        // 버린 추적기는 핸들러 안에 남아 자리를 차지하고, 한도를 넘으면 그 뒤 추적이 전부 실패한다
        // (Mac Vision에서 같은 핸들러로 다시 시작하면 33번째부터 오류). 핸들러째 새로 만든다.
        sequenceHandler = VNSequenceRequestHandler()
    }

    /// 추적 한 프레임. nil = 놓침(또는 추적 중 아님) → 다시 찾기로.
    private func continueObjectTrack(pixelBuffer: CVPixelBuffer) -> Detection? {
        guard let req = objectRequest, let lock = lockedRect else { return nil }
        do {
            try sequenceHandler.perform([req], on: pixelBuffer)
        } catch {
            dropObjectTrack()
            return nil
        }
        guard let obs = req.results?.first as? VNDetectedObjectObservation else {
            dropObjectTrack()
            return nil
        }
        let rect = visionToUI(obs.boundingBox)
        guard obs.confidence >= Self.minTrackerConfidence,
              SubjectTrackLock.acceptsTracker(candidate: rect, locked: lock) else {
            weakCount += 1
            if weakCount <= Self.weakFrameGrace {
                return Detection(rect: lock, confidence: obs.confidence, isHuman: lockedIsHuman)
            }
            dropObjectTrack()
            return nil
        }
        weakCount = 0
        // 결과를 다음 입력으로 넘기지 않으면 추적기가 몇 프레임마다 처음 자리로 되돌아간다.
        req.inputObservation = obs
        guard stillSameTarget(rect: rect, pixelBuffer: pixelBuffer) else {
            dropObjectTrack()
            lockedRect = verifiedRect ?? lock
            return nil
        }
        lockedRect = rect
        return Detection(rect: rect, confidence: obs.confidence, isHuman: lockedIsHuman)
    }

    /// 추적 박스가 다른 사람·배경으로 옮겨 갔는지 색 지문으로 가끔 확인.
    private func stillSameTarget(rect: CGRect, pixelBuffer: CVPixelBuffer) -> Bool {
        framesSinceCheck += 1
        guard framesSinceCheck >= Self.checkEveryFrames else { return true }
        framesSinceCheck = 0
        guard let known = appearance, let seen = fingerprint(rect, in: pixelBuffer) else { return true }
        let scene = fingerprint(nil, in: pixelBuffer)
        let match = known.similarity(to: seen)
        if match >= Self.driftSimilarity {
            mismatchCount = 0
            sceneAppearance = scene
            if match >= Self.verifiedSimilarity {
                verifiedRect = rect
                appearance = known.blended(with: seen, keep: 0.9)
            }
            return true
        }
        if lightingChanged(now: scene) {
            appearance = seen
            sceneAppearance = scene
            mismatchCount = 0
            verifiedRect = rect
            return true
        }
        mismatchCount += 1
        return mismatchCount < Self.maxMismatch
    }

    private func lightingChanged(now scene: SubjectAppearance?) -> Bool {
        guard let before = sceneAppearance, let scene else { return false }
        return before.similarity(to: scene) < Self.lightingChangeSimilarity
    }

    private func beginLock(pixelBuffer: CVPixelBuffer, rect: CGRect, confidence: Float, isHuman: Bool) -> Detection {
        resetIdentity()
        lockedIsHuman = isHuman
        lockSize = rect.size
        lockedRect = rect
        verifiedRect = rect
        startObjectTrack(pixelBuffer: pixelBuffer, rectUI: rect)
        appearance = fingerprint(rect, in: pixelBuffer)
        sceneAppearance = fingerprint(nil, in: pixelBuffer)
        return Detection(rect: rect, confidence: confidence, isHuman: isHuman)
    }

    /// 놓친 뒤 같은 대상만 다시 잡는다. 두 프레임 연속 확인된 뒤에만 추적을 다시 시작.
    private func reacquire(lock: CGRect, anchors: [Detection], pixelBuffer: CVPixelBuffer, now: Date) -> Detection? {
        let since = lostAt ?? now
        lostAt = since
        let colorUsable = appearance != nil && !lightingChanged(now: fingerprint(nil, in: pixelBuffer))
        func candidate(_ rect: CGRect) -> SubjectReacquire.Candidate {
            let look = colorUsable ? fingerprint(rect, in: pixelBuffer).flatMap { appearance?.similarity(to: $0) } : nil
            return .init(rect: rect, similarity: look)
        }
        var found: [SubjectReacquire.Candidate] = anchors.map { det in
            var d = det
            // 다른 사람 얼굴이 보여도 고른 사람의 몸 박스를 후보에서 빼지 않는다.
            if region == .head, !d.isFace { d.rect = SubjectTrackRegionBox.headCrop(d.rect) }
            return candidate(regionRect(d))
        }
        // 물건은 감지기가 없으니 마지막 자리에 같은 색이 다시 보이는지 확인.
        if !lockedIsHuman, colorUsable {
            let size = lockSize ?? lock.size
            let place = candidate(CGRect(x: lock.midX - size.width / 2, y: lock.midY - size.height / 2,
                                         width: size.width, height: size.height))
            if (place.similarity ?? 0) >= Self.verifiedSimilarity { found.append(place) }
        }

        guard let i = SubjectReacquire.pick(lock: lock, candidates: found, lostFor: now.timeIntervalSince(since)) else {
            pendingRect = nil
            return nil
        }
        let rect = found[i].rect
        guard let before = pendingRect, SubjectTrackLock.centerDistance(before, rect) < 0.10 else {
            pendingRect = rect
            return nil
        }
        pendingRect = nil
        lostAt = nil
        weakCount = 0
        mismatchCount = 0
        framesSinceCheck = 0
        lockedRect = rect
        verifiedRect = rect
        startObjectTrack(pixelBuffer: pixelBuffer, rectUI: rect)
        return Detection(rect: rect, confidence: 0.5, isHuman: lockedIsHuman)
    }

    private func startObjectTrack(pixelBuffer: CVPixelBuffer, rectUI: CGRect) {
        dropObjectTrack()
        let obs = VNDetectedObjectObservation(boundingBox: uiToVision(rectUI))
        let req = VNTrackObjectRequest(detectedObjectObservation: obs)
        // .fast: 폰에서 유실↓·따라감↑(.accurate는 부하로 인식 끊김·준 TF89).
        req.trackingLevel = .fast
        objectRequest = req
        try? sequenceHandler.perform([req], on: pixelBuffer)
        if let updated = req.results?.first as? VNDetectedObjectObservation {
            req.inputObservation = updated
            lockedRect = visionToUI(updated.boundingBox)
        }
    }

    /// 박스 안 색 지문. box nil = 화면 전체. BGRA가 아니면 nil(색 비교 없이 자리로만 판단).
    private func fingerprint(_ box: CGRect?, in pb: CVPixelBuffer) -> SubjectAppearance? {
        guard CVPixelBufferGetPixelFormatType(pb) == kCVPixelFormatType_32BGRA else { return nil }
        let area = box.map { SubjectAppearance.sampleRect(for: $0, region: region) }
            ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        guard !area.isNull, area.width > 0.005, area.height > 0.005 else { return nil }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb), stride = CVPixelBufferGetBytesPerRow(pb)
        let px = base.assumingMemoryBound(to: UInt8.self)
        var bins = [Float](repeating: 0, count: SubjectAppearance.binCount)
        let n = 40
        for iy in 0..<n {
            let y = min(h - 1, Int((area.minY + area.height * (CGFloat(iy) + 0.5) / CGFloat(n)) * CGFloat(h)))
            for ix in 0..<n {
                let x = min(w - 1, Int((area.minX + area.width * (CGFloat(ix) + 0.5) / CGFloat(n)) * CGFloat(w)))
                let i = y * stride + x * 4
                SubjectAppearance.add(r: Float(px[i + 2]) / 255, g: Float(px[i + 1]) / 255,
                                      b: Float(px[i]) / 255, to: &bins)
            }
        }
        return SubjectAppearance(bins: bins)
    }
    #endif

    private func pickAuto(_ boxes: [Detection]) -> Detection? {
        guard !boxes.isEmpty else { return nil }
        return boxes.max { a, b in
            score(a) < score(b)
        }
    }

    private func score(_ d: Detection) -> Float {
        let area = Float(d.rect.width * d.rect.height)
        let cx = Float(d.rect.midX)
        let cy = Float(d.rect.midY)
        let distC = sqrt((cx - 0.5) * (cx - 0.5) + (cy - 0.5) * (cy - 0.5))
        return area * 2.5 - distC
    }

    /// Vision(좌하단 원점) → UI(좌상단 원점).
    private func visionToUI(_ r: CGRect) -> CGRect {
        CGRect(x: r.origin.x, y: 1 - r.origin.y - r.height, width: r.width, height: r.height)
    }

    private func uiToVision(_ r: CGRect) -> CGRect {
        CGRect(x: r.origin.x, y: 1 - r.origin.y - r.height, width: r.width, height: r.height)
    }
}
