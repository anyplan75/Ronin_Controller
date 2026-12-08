import SwiftUI

/// DJI Mimo 감각: 팬/틸트·요·홈·모드·속도 3단.
/// 로컬 Osmo BLE(DUML) 또는 Camera TCP 경유.
struct NdiControlPad: View {
    @ObservedObject var session: PhoneCamSession
    @State private var pan: Double = 0
    @State private var tilt: Double = 0
    @State private var roll: Double = 0
    /// 0=느림 1=보통 2=빠름
    @State private var speedTier = 1

    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)
    private var speed: Float {
        switch speedTier {
        case 0: return 0.28
        case 2: return 1.0
        default: return 0.55
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(osmoStatusTitle)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(osmoStatusColor)
                    .lineLimit(1)
                Spacer(minLength: 0)
                speedTierBar
                Button("홈") { session.recenter() }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                Button("정지") { session.panicStop() }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .tint(.red)
            }
            .padding(.horizontal, 10)

            // 스틱 영역 크게(이전 maxHeight 168에 눌리던 것 해제).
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
                                    session.setStick(
                                        pan: Float(nx) * speed,
                                        tilt: Float(ny) * speed,
                                        roll: Float(roll) * speed
                                    )
                                }
                                .onEnded { _ in
                                    pan = 0
                                    tilt = 0
                                    if abs(roll) < 0.02 {
                                        session.deadman()
                                    } else {
                                        session.setStick(pan: 0, tilt: 0, roll: Float(roll) * speed)
                                    }
                                }
                        )
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .frame(minHeight: 200)
            .padding(.horizontal, 6)

            HStack(spacing: 8) {
                Text("요")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Slider(value: $roll, in: -1...1)
                    .onChange(of: roll) { v in
                        session.setStick(
                            pan: Float(pan) * speed,
                            tilt: Float(tilt) * speed,
                            roll: Float(v) * speed
                        )
                    }
                Button("0") {
                    roll = 0
                    session.deadman()
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 10)

            HStack(spacing: 8) {
                modeButton(0, "Lock")
                modeButton(1, "Follow")
                modeButton(2, "FPV")
            }
            .padding(.bottom, 8)
        }
    }

    private var speedTierBar: some View {
        HStack(spacing: 0) {
            ForEach([(0, "느림"), (1, "보통"), (2, "빠름")], id: \.0) { tier, title in
                Button(title) { speedTier = tier }
                    .font(.system(size: 10, weight: .bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(speedTier == tier ? Color.white.opacity(0.22) : Color.clear)
            }
        }
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    private var osmoStatusTitle: String {
        if session.ble.isDriveReady {
            let n = session.ble.linkedName.isEmpty ? session.ble.linkedKind.title : session.ble.linkedName
            return n
        }
        if session.linkState == .online { return "TCP" }
        return "Osmo"
    }

    private var osmoStatusColor: Color {
        if session.ble.isDriveReady {
            return Color(red: 0.35, green: 0.85, blue: 0.45)
        }
        if session.linkState == .online {
            return Color(red: 0.95, green: 0.78, blue: 0.28)
        }
        return .secondary
    }

    private func modeButton(_ mode: Int, _ title: String) -> some View {
        Button(title) { session.setMode(mode) }
            .font(.caption2.weight(.bold))
            .buttonStyle(.bordered)
            .tint(session.selectedMode == mode ? .accentColor : .gray)
            .controlSize(.small)
    }
}
