import Foundation

/// C3 런타임 한계·속도(decideg·°/s·ms). 앱 기기세팅 ↔ WS getConfig/setConfig · UDP cfg.
struct RoninRuntimeConfig: Equatable {
    /// 홈 기준 soft/hard 스팬(decideg). UI는 °로 표시.
    var softPan: Double = 300
    var hardPan: Double = 350
    var softTilt: Double = 200
    var hardTilt: Double = 250
    var softRoll: Double = 250
    var hardRoll: Double = 300
    var ratePan: Double = 14
    var ratePitch: Double = 10
    var rateRoll: Double = 10
    var holdGapMs: Double = 200

    var maxSoftPan: Double = 300
    var maxHardPan: Double = 350
    var maxSoftTilt: Double = 200
    var maxHardTilt: Double = 250
    var maxSoftRoll: Double = 250
    var maxHardRoll: Double = 300
    var maxRatePan: Double = 14
    var maxRatePitch: Double = 10
    var maxRateRoll: Double = 10
    var minHoldGapMs: Double = 50
    var maxHoldGapMs: Double = 500

    static func defaults(for slot: C3Slot?) -> RoninRuntimeConfig {
        switch slot {
        case .rmsid:
            // TF124: rate 천장=빠름(하드웨어 최대). 틸트·요 hard는 하드웨어 최고치의 80%.
            return RoninRuntimeConfig(
                softPan: 800, hardPan: 900,
                softTilt: 400, hardTilt: 448,
                softRoll: 640, hardRoll: 704,
                ratePan: 48, ratePitch: 40, rateRoll: 40,
                holdGapMs: 100,
                maxSoftPan: 800, maxHardPan: 900,
                maxSoftTilt: 400, maxHardTilt: 448,
                maxSoftRoll: 640, maxHardRoll: 704,
                maxRatePan: 120, maxRatePitch: 100, maxRateRoll: 100
            )
        case .oled:
            // TF124: rate 천장=빠름(하드웨어 최대 ~120). 틸트·요 hard=최고치 80%.
            return RoninRuntimeConfig(
                softPan: 800, hardPan: 1100,
                softTilt: 400, hardTilt: 448,
                softRoll: 640, hardRoll: 704,
                ratePan: 48, ratePitch: 40, rateRoll: 40,
                holdGapMs: 120,
                maxSoftPan: 800, maxHardPan: 1100,
                maxSoftTilt: 400, maxHardTilt: 448,
                maxSoftRoll: 640, maxHardRoll: 704,
                maxRatePan: 120, maxRatePitch: 100, maxRateRoll: 100
            )
        case .s3, .none:
            return RoninRuntimeConfig()
        }
    }

    mutating func apply(json: [String: Any]) {
        func num(_ key: String) -> Double? {
            if let d = json[key] as? Double { return d }
            if let i = json[key] as? Int { return Double(i) }
            if let n = json[key] as? NSNumber { return n.doubleValue }
            return nil
        }
        if let v = num("softPan") { softPan = v }
        if let v = num("hardPan") { hardPan = v }
        if let v = num("softTilt") { softTilt = v }
        if let v = num("hardTilt") { hardTilt = v }
        if let v = num("softRoll") { softRoll = v }
        if let v = num("hardRoll") { hardRoll = v }
        if let v = num("ratePan") { ratePan = v }
        if let v = num("ratePitch") { ratePitch = v }
        if let v = num("rateRoll") { rateRoll = v }
        if let v = num("holdGapMs") { holdGapMs = v }
        if let v = num("maxSoftPan") { maxSoftPan = v }
        if let v = num("maxHardPan") { maxHardPan = v }
        if let v = num("maxSoftTilt") { maxSoftTilt = v }
        if let v = num("maxHardTilt") { maxHardTilt = v }
        if let v = num("maxSoftRoll") { maxSoftRoll = v }
        if let v = num("maxHardRoll") { maxHardRoll = v }
        if let v = num("maxRatePan") { maxRatePan = v }
        if let v = num("maxRatePitch") { maxRatePitch = v }
        if let v = num("maxRateRoll") { maxRateRoll = v }
        if let v = num("minHoldGapMs") { minHoldGapMs = v }
        if let v = num("maxHoldGapMs") { maxHoldGapMs = v }
        clampToCeilings()
    }

    mutating func clampToCeilings() {
        softPan = min(max(softPan, 50), maxSoftPan)
        hardPan = min(max(hardPan, softPan), maxHardPan)
        softTilt = min(max(softTilt, 50), maxSoftTilt)
        hardTilt = min(max(hardTilt, softTilt), maxHardTilt)
        softRoll = min(max(softRoll, 50), maxSoftRoll)
        hardRoll = min(max(hardRoll, softRoll), maxHardRoll)
        ratePan = min(max(ratePan, 2), maxRatePan)
        ratePitch = min(max(ratePitch, 2), maxRatePitch)
        rateRoll = min(max(rateRoll, 2), maxRateRoll)
        holdGapMs = min(max(holdGapMs, minHoldGapMs), maxHoldGapMs)
    }

    /// WS setConfig 페이로드(도는 softPanDeg 별칭 + decideg 키).
    func wsPayload(persist: Bool) -> [String: Any] {
        [
            "op": "ronin",
            "action": "setConfig",
            "persist": persist,
            "softPanDeg": softPan / 10.0,
            "hardPanDeg": hardPan / 10.0,
            "softTiltDeg": softTilt / 10.0,
            "hardTiltDeg": hardTilt / 10.0,
            "softRollDeg": softRoll / 10.0,
            "hardRollDeg": hardRoll / 10.0,
            "ratePan": ratePan,
            "ratePitch": ratePitch,
            "rateRoll": rateRoll,
            "holdGapMs": Int(holdGapMs.rounded()),
        ]
    }
}
