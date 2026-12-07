import SwiftUI

/// 카메라 폰 전용 호스트 UI. 표시명 NDI Mobile Camera.
/// NDI SDK·soft/hard 추측 없음. BLE Write 40ms · 오버레이 · 패닉 수신은 Session/Host.
struct NDIMobileCameraHostScreen: View {
    @StateObject private var session = PhoneCamSession()
    private let panel = Color(red: 0.08, green: 0.09, blue: 0.11)
    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)

    var body: some View {
        CompatibleNavigation {
            ZStack {
                panel.ignoresSafeArea()
                VStack(alignment: .leading, spacing: 12) {
                    Text(PhoneCamNdiBridge.appDisplayName)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(ink)
                    Text("카메라 폰 호스트 · 제어 TCP :\(PhoneCamProto.controlPort) · NDI 송출 분리")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    ZStack {
                        Color.black.opacity(0.55)
                        if let img = session.ndi.previewImage {
                            Image(decorative: img, scale: 1.0)
                                .resizable()
                                .scaledToFit()
                        } else {
                            Text(session.ndi.note)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(8)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                    HStack {
                        Button(session.ndi.sending ? "송출 중…" : "NDI 송출") {
                            session.ndi.startSending()
                        }
                        .disabled(session.ndi.sending)
                        Button("송출 중지") { session.ndi.stop() }
                    }

                    overlayCard

                    Toggle("호스트 켜기", isOn: Binding(
                        get: { session.hostMode },
                        set: { on in
                            if on { session.startHostMode() } else { session.stopHostMode() }
                        }
                    ))
                    .tint(Color(red: 0.93, green: 0.78, blue: 0.42))

                    HStack {
                        Button(session.ble.phase == .scanning ? "스캔 중…" : "OM 스캔") {
                            session.ble.startScan()
                        }
                        Button("Heartbeat 스모크") { session.startHeartbeatSmoke() }
                            .disabled(session.smokeRunning)
                        Button("명령경로 스모크") { session.startCommandPathSmoke() }
                            .disabled(session.smokeRunning)
                    }

                    if !session.ble.seen.isEmpty {
                        ForEach(session.ble.seen) { item in
                            Button("\(item.kind.title) \(item.name) · \(item.rssi)dBm") {
                                session.ble.connect(item)
                            }
                        }
                    }

                    Text(session.ble.note).font(.caption2).foregroundStyle(.secondary)
                    Text(session.wake.note).font(.caption2).foregroundStyle(.secondary)
                    Text(session.ndi.note).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                    if !session.smokeNote.isEmpty {
                        Text(session.smokeNote).font(.caption2.weight(.semibold))
                    }
                    Spacer()
                }
                .padding(16)

                if session.wake.blackout {
                    Color.black.ignoresSafeArea()
                        .overlay(Text("블랙아웃 · 길게 눌러 해제").foregroundStyle(.white.opacity(0.5)))
                        .onLongPressGesture {
                            session.setBlackout(false)
                            session.wake.setBlackout(false)
                        }
                }
            }
            .navigationTitle(PhoneCamNdiBridge.appDisplayName)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .onAppear {
                if !session.hostMode {
                    session.startHostMode()
                }
            }
        }
    }

    private var overlayCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("오버레이").font(.caption.weight(.semibold)).foregroundStyle(ink)
            Text("모델 \(session.ble.linkedKind.title)\(session.ble.linkedName.isEmpty ? "" : " · \(session.ble.linkedName)")")
            Text("RSSI \(session.ble.linkedRssi.map { "\($0)dBm" } ?? "—")")
            Text("NDI \(session.ndi.resolutionText ?? "—") · \(session.ndi.fpsText ?? "—") fps\(session.ndi.sdkLinked ? "" : " · SDK미링크")")
            Text("제어 RTT \(session.rttMs.map { "\($0)ms" } ?? "—") · 클라이언트 \(session.hostClients)")
            if session.ble.handshakeDone {
                Text("핸드셰이크 OK · BLE Write 40ms")
                    .foregroundStyle(Color(red: 0.55, green: 0.85, blue: 0.55))
            }
        }
        .font(.caption2.monospacedDigit())
        .foregroundStyle(.secondary)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.black.opacity(0.4))
    }
}
