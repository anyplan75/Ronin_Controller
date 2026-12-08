import SwiftUI

/// 카메라 폰 전용 호스트 UI. 표시명 NDI Mobile Camera.
/// NDI 송출과 BLE(OM)는 분리. soft/hard 추측 없음.
struct NDIMobileCameraHostScreen: View {
    @StateObject private var session = PhoneCamSession()
    @StateObject private var lanProbe = PhoneCamLocalNetworkProbe()
    @State private var localIpLine = PhoneCamLocalAddress.summaryLine()
    private let panel = Color(red: 0.08, green: 0.09, blue: 0.11)
    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)

    var body: some View {
        CompatibleNavigation {
            ZStack {
                panel.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(PhoneCamNdiBridge.appDisplayName)
                            .font(.title2.weight(.bold))
                            .foregroundStyle(ink)
                        Text("카메라 폰 호스트 · NDI 송출과 BLE(OM)는 분리 · TCP :\(PhoneCamProto.controlPort)")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("이 폰 IP (Wi‑Fi/로컬)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(ink)
                                Text(localIpLine)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                            Spacer(minLength: 0)
                            Button("IP 새로고침") {
                                localIpLine = PhoneCamLocalAddress.summaryLine()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

                        nameCard

                        // 소스 화면비 유지. 고정높이 레터박스·스트레치 금지.
                        Group {
                            if let img = session.ndi.previewImage {
                                let aspect = CGFloat(img.width) / max(CGFloat(img.height), 1)
                                Image(decorative: img, scale: 1.0)
                                    .resizable()
                                    .aspectRatio(aspect, contentMode: .fit)
                                    .frame(maxWidth: .infinity)
                                    .background(Color.black)
                            } else {
                                ZStack {
                                    Color.black.opacity(0.55)
                                    Text(session.ndi.note)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .multilineTextAlignment(.center)
                                        .padding(8)
                                }
                                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                                .frame(maxWidth: .infinity)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 8))

                        HStack {
                            Button(session.ndi.sending ? "송출 중…" : "NDI 송출 시작") {
                                session.ndi.startSending()
                            }
                            .disabled(session.ndi.sending)
                            Button("NDI 송출 중지") { session.ndi.stop() }
                        }

                        // Multicast Y22WH76D9S Submitted면 UDP 멀티캐스트 NDI 경로가 막힐 수 있음.
                        // Bonjour `_ndi._tcp`는 로컬 네트워크 허용만으로도 가능 — 아래 프로브로 확인.
                        VStack(alignment: .leading, spacing: 4) {
                            Text("수신기 안 보이면 체크")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(ink)
                            Text("1) 같은 Wi‑Fi 2) 설정→앱→로컬 네트워크·카메라 허용 3) 송출 ON·이름 4) Multicast Y22WH76D9S 승인(UDP). 「된다」 금지.")
                                .font(.system(size: 10))
                                .foregroundStyle(Color(red: 0.95, green: 0.75, blue: 0.35))
                                .fixedSize(horizontal: false, vertical: true)
                            Button("로컬 네트워크·Bonjour 확인") { lanProbe.probe() }
                                .buttonStyle(.bordered)
                            Text(lanProbe.note)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

                        overlayCard

                        Toggle("제어 호스트(TCP 9091)", isOn: Binding(
                            get: { session.hostMode },
                            set: { on in
                                if on {
                                    session.startHostMode(scanBle: false)
                                } else {
                                    session.stopHostMode()
                                }
                            }
                        ))
                        .tint(Color(red: 0.93, green: 0.78, blue: 0.42))

                        // Osmo 인식은 카메라 폰 BLE(Control은 TCP로 상태만 봄).
                        VStack(alignment: .leading, spacing: 8) {
                            Text("오즈모 / OM BLE")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(ink)
                            Text("짐벌은 이 폰에서만 스캔·연결합니다. Control 앱은 TCP로 조종만.")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                            HStack {
                                Button(session.ble.phase == .scanning ? "스캔 중…" : "OM 스캔") {
                                    session.ble.showAllNearby = false
                                    session.ble.startScan()
                                }
                                .buttonStyle(.borderedProminent)
                                Button("근처 전부") {
                                    session.ble.showAllNearby = true
                                    session.ble.startScan()
                                }
                                .buttonStyle(.bordered)
                                Button("BLE 끊기") { session.ble.disconnect() }
                                    .buttonStyle(.bordered)
                            }
                            let list = session.ble.showAllNearby ? session.ble.rawNearby : session.ble.seen
                            if !list.isEmpty {
                                ForEach(list) { item in
                                    Button("\(item.kind.title) \(item.name) · \(item.rssi)dBm") {
                                        session.ble.connect(item)
                                    }
                                    .buttonStyle(.bordered)
                                }
                            } else if session.ble.phase == .scanning {
                                Text("목록 없음 · DJI/Osmo 앱 연결 해제 · 짐벌 전원 · 블루투스 권한")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Text(session.ble.note)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

                        Text(session.wake.note).font(.caption2).foregroundStyle(.secondary)
                        Text(session.ndi.note).font(.caption2).foregroundStyle(.secondary).lineLimit(3)
                        if !session.smokeNote.isEmpty {
                            Text(session.smokeNote).font(.caption2.weight(.semibold))
                        }
                    }
                    .padding(16)
                }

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
                localIpLine = PhoneCamLocalAddress.summaryLine()
                // 로컬 네트워크 알림을 먼저 띄움(Multicast와 별개).
                lanProbe.probe()
                // NDI 먼저. BLE 자동스캔 안 함.
                if !session.hostMode {
                    session.startHostMode(scanBle: false)
                } else if !session.ndi.sending {
                    session.ndi.startSending()
                }
            }
            .onDisappear { lanProbe.stop() }
        }
    }

    private var nameCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("이 폰 이름 (NDI에 보임)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(ink)
            TextField(
                "예: 무대왼쪽 / Cam1",
                text: Binding(
                    get: { session.ndi.customNameDraft },
                    set: { session.ndi.customNameDraft = $0 }
                )
            )
                .textFieldStyle(.roundedBorder)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                #endif
            HStack {
                Button("이름 저장·적용") {
                    let applied = session.ndi.applyCustomNameFromDraft()
                    session.lastCommandNote = "NDI 이름 \(applied)"
                    // 호스트 hello의 ndiName도 갱신되도록 재시작
                    if session.hostMode {
                        session.stopHostMode()
                        session.startHostMode(scanBle: false)
                    } else {
                        session.ndi.startSending()
                    }
                }
                .buttonStyle(.borderedProminent)
                Text("지금 \(session.ndi.sourceName)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text("비우면 기본 RoninPhoneCam-<id>. 저장은 이 기기에만.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    private var overlayCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("상태").font(.caption.weight(.semibold)).foregroundStyle(ink)
            Text("NDI \(session.ndi.sending ? "송출 ON" : "송출 OFF") · \(session.ndi.sourceName)")
            Text("해상도 \(session.ndi.resolutionText ?? "—") · \(session.ndi.fpsText ?? "—") fps\(session.ndi.sdkLinked ? "" : " · SDK미링크")")
            Text("제어 호스트 \(session.hostMode ? "ON" : "OFF") · 클라이언트 \(session.hostClients)")
            Text("BLE \(session.ble.linkedName.isEmpty ? "꺼짐/미연결 (NDI와 무관)" : session.ble.linkedName)")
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
