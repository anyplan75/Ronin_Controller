import SwiftUI

/// 공통 조종 패드. Osmo BLE · Camera TCP · Visca PTZ 를 슬롯 driveKind로 라우팅.
struct NdiControlPad: View {
    @ObservedObject var slot: NdiControlSlotModel
    @State private var pan: Double = 0
    @State private var tilt: Double = 0
    @State private var roll: Double = 0

    private var session: PhoneCamSession { slot.session }
    private var speed: Float {
        switch slot.speedTier {
        case 0: return 0.28
        case 2: return 1.0
        default: return 0.55
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(slot.driveStatusTitle)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(slot.driveStatusReady
                                     ? Color(red: 0.35, green: 0.85, blue: 0.45)
                                     : .secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                speedTierBar
                Button("홈") { slot.recenter() }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                Button("정지") { slot.panicStop() }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .tint(.red)
            }
            .padding(.horizontal, 10)

            GeometryReader { geo in
                let size = min(geo.size.width, geo.size.height) * 0.96
                ZStack {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(Color.black.opacity(0.45))
                    Circle()
                        .stroke(Color.white.opacity(0.18), lineWidth: 1.5)
                        .frame(width: size * 0.78, height: size * 0.78)
                    Path { p in
                        p.move(to: CGPoint(x: geo.size.width / 2 - size * 0.36, y: geo.size.height / 2))
                        p.addLine(to: CGPoint(x: geo.size.width / 2 + size * 0.36, y: geo.size.height / 2))
                        p.move(to: CGPoint(x: geo.size.width / 2, y: geo.size.height / 2 - size * 0.36))
                        p.addLine(to: CGPoint(x: geo.size.width / 2, y: geo.size.height / 2 + size * 0.36))
                    }
                    .stroke(Color.white.opacity(0.1), lineWidth: 1)
                    Circle()
                        .fill(Color.white.opacity(0.92))
                        .frame(width: 34, height: 34)
                        .offset(x: pan * size * 0.36, y: -tilt * size * 0.36)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    let nx = max(-1, min(1, value.translation.width / (size * 0.36)))
                                    let ny = max(-1, min(1, -value.translation.height / (size * 0.36)))
                                    pan = nx
                                    tilt = ny
                                    slot.setStick(
                                        pan: Float(nx) * speed,
                                        tilt: Float(ny) * speed,
                                        roll: Float(roll) * speed
                                    )
                                }
                                .onEnded { _ in
                                    pan = 0
                                    tilt = 0
                                    if abs(roll) < 0.02 {
                                        slot.deadman()
                                    } else {
                                        slot.setStick(pan: 0, tilt: 0, roll: Float(roll) * speed)
                                    }
                                }
                        )
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .frame(minHeight: 200)
            .padding(.horizontal, 6)

            HStack(spacing: 8) {
                Text(slot.driveKind == .viscaPtz ? "줌" : "요")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Slider(value: $roll, in: -1...1)
                    .onChange(of: roll) { v in
                        slot.setStick(
                            pan: Float(pan) * speed,
                            tilt: Float(tilt) * speed,
                            roll: Float(v) * speed
                        )
                    }
                Button("0") {
                    roll = 0
                    slot.deadman()
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 10)

            if slot.driveKind == .osmoBle || slot.driveKind == .cameraTcp {
                HStack(spacing: 8) {
                    modeButton(0, "Lock")
                    modeButton(1, "Follow")
                    modeButton(2, "FPV")
                }
                .padding(.bottom, 8)
            } else {
                Text(slot.driveKind == .previewOnly
                     ? "NDI 미리보기만 · 조종 백엔드를 고르세요"
                     : "PTZ · 패드=팬/틸트 · 슬라이더=줌")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 8)
            }
        }
    }

    private var speedTierBar: some View {
        HStack(spacing: 0) {
            ForEach([(0, "느림"), (1, "보통"), (2, "빠름")], id: \.0) { tier, title in
                Button(title) { slot.setSpeedTier(tier) }
                    .font(.system(size: 10, weight: .bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(slot.speedTier == tier ? Color.white.opacity(0.22) : Color.clear)
            }
        }
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    private func modeButton(_ mode: Int, _ title: String) -> some View {
        Button(title) { slot.setMode(mode) }
            .font(.caption2.weight(.bold))
            .buttonStyle(.bordered)
            .tint(session.selectedMode == mode ? .accentColor : .gray)
            .controlSize(.small)
    }
}
