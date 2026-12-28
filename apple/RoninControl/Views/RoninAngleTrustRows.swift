import SwiftUI

/// 보드가 잰 각도를 쓸지와 0 점 보정을 고르는 줄들입니다. RoninControl 과 Smart Control - RONIN 이 같이 씁니다.
struct RoninAngleTrustRows: View {
    @Binding var trust: RoninAngleTrust
    /// 홈에 간 뒤 보드가 잰 각도가 0 이 아니면 그 값입니다.
    let homeGap: RoninAngle?

    var body: some View {
        Toggle("멈춘 뒤 보드가 잰 각도로 맞추기", isOn: $trust.enabled)
        Text(trust.enabled
            ? "빠르게 움직이다 멈추면 2초쯤 각도를 확인한 뒤 패드와 저장이 다시 열립니다. 정지와 홈은 바로 됩니다."
            : "꺼져 있습니다. 빠르게 움직이다 멈춘 뒤 저장한 각도가 틀리거나, 다시 밀 때 갑자기 움직일 수 있습니다.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        if trust.enabled, let homeGap {
            Text("홈에서 보드가 잰 각도가 0 이 아닙니다. \(Self.text(homeGap))\n짐벌이 홈에 바로 서 있는지 눈으로 본 뒤에만 맞추세요.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("이 각도를 0 으로 맞추기") { trust.absorb(homeGap) }
        }
        if trust.isShifted {
            Button("0점 보정 지우기 · \(Self.text(RoninAngle(pan: trust.pan, tilt: trust.tilt, roll: trust.roll)))") {
                trust = RoninAngleTrust(enabled: trust.enabled)
            }
        }
    }

    static func text(_ angle: RoninAngle) -> String {
        func degree(_ value: Double) -> String { String(format: "%.1f°", value) }
        return "팬 \(degree(angle.pan)) 틸트 \(degree(angle.tilt)) 요 \(degree(angle.roll))"
    }
}
