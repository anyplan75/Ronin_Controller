import SwiftUI

/// PTZ식 간단 패드. 손 떼면 deadman. soft/hard 숫자는 추측하지 않음.
struct NdiControlPad: View {
    @ObservedObject var session: PhoneCamSession
    @State private var pan: Double = 0
    @State private var tilt: Double = 0
    @State private var speed: Float = 0.55

    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text("패드")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(ink)
                Spacer()
                Text("속도")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Slider(value: $speed, in: 0.2...1.0)
                    .frame(maxWidth: 120)
                Button("제자리") { session.recenter() }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
            }
            .padding(.horizontal, 10)

            GeometryReader { geo in
                let size = min(geo.size.width, geo.size.height) * 0.9
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color.black.opacity(0.45))
                    Circle()
                        .stroke(Color.white.opacity(0.15), lineWidth: 1)
                        .frame(width: size * 0.7, height: size * 0.7)
                    Circle()
                        .fill(Color.white.opacity(0.85))
                        .frame(width: 28, height: 28)
                        .offset(x: pan * size * 0.32, y: -tilt * size * 0.32)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    let nx = max(-1, min(1, value.translation.width / (size * 0.32)))
                                    let ny = max(-1, min(1, -value.translation.height / (size * 0.32)))
                                    pan = nx
                                    tilt = ny
                                    session.setStick(
                                        pan: Float(nx) * speed,
                                        tilt: Float(ny) * speed,
                                        roll: 0
                                    )
                                }
                                .onEnded { _ in
                                    pan = 0
                                    tilt = 0
                                    session.deadman()
                                }
                        )
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 4)

            HStack(spacing: 8) {
                modeButton(0, "Lock")
                modeButton(1, "Follow")
                modeButton(2, "FPV")
            }
            .padding(.bottom, 6)
        }
    }

    private func modeButton(_ mode: Int, _ title: String) -> some View {
        Button(title) { session.setMode(mode) }
            .font(.caption2.weight(.bold))
            .buttonStyle(.bordered)
            .tint(session.selectedMode == mode ? .accentColor : .gray)
    }
}
