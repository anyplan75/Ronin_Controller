import SwiftUI

/// DJI Mimo 감각: 큰 미리보기 · 송출 상태 · 가로기본/세로버튼 · 연결 핵심만.
/// NDI 송출과 BLE(OM)는 분리. soft/hard 추측 없음.
struct NDIMobileCameraHostScreen: View {
    @StateObject private var session = PhoneCamSession()
    @StateObject private var lanProbe = PhoneCamLocalNetworkProbe()
    @State private var localIpLine = PhoneCamLocalAddress.summaryLine()
    @State private var showMore = false
    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)

    var body: some View {
        // 상단 제목/헤더가 미리보기를 가리지 않게: safe area는 바만, 본문은 아래.
        GeometryReader { geo in
            let topPad = min(max(geo.safeAreaInsets.top, 0), 8)
            let bottomPad = min(max(geo.safeAreaInsets.bottom, 0), 6)
            ZStack {
                Color.black
                previewLayer
                    .padding(.top, topPad + 36)
                    .padding(.bottom, bottomPad + 72)
                VStack(spacing: 0) {
                    topBar
                        .padding(.top, topPad)
                    Spacer(minLength: 0)
                    bottomBar
                        .padding(.bottom, bottomPad)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            if session.wake.blackout {
                Color.black
                    .overlay(Text("블랙아웃 · 길게 눌러 해제").foregroundStyle(.white.opacity(0.5)))
                    .onLongPressGesture {
                        session.setBlackout(false)
                        session.wake.setBlackout(false)
                    }
            }
        }
        .background(Color.black.ignoresSafeArea())
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        #if os(iOS)
        .statusBarHidden(true)
        #endif
        .sheet(isPresented: $showMore) { moreSheet }
        .onAppear {
            localIpLine = PhoneCamLocalAddress.summaryLine()
            lanProbe.probe()
            // 송출 기본 가로(1280×720). 화면 방향은 기기 돌림.
            session.ndi.setSendPortrait(false)
            if !session.hostMode {
                session.startHostMode(scanBle: false)
            } else if !session.ndi.sending {
                session.ndi.startSending()
            }
        }
        .onDisappear { lanProbe.stop() }
    }

    /// 소스 비율 유지(스트레치·레터박스 고정틀 금지).
    private var previewLayer: some View {
        Group {
            if let img = session.ndi.previewImage {
                let aspect = CGFloat(img.width) / max(CGFloat(img.height), 1)
                Image(decorative: img, scale: 1.0)
                    .resizable()
                    .aspectRatio(aspect, contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ZStack {
                    Color.black
                    VStack(spacing: 8) {
                        Text(session.ndi.sending ? "송출 준비…" : "미리보기 대기")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(ink.opacity(0.85))
                        Text(session.ndi.note)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var topBar: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(PhoneCamNdiBridge.appDisplayName)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(ink)
                    .lineLimit(1)
                Text(statusLine)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(session.ndi.sending
                        ? Color(red: 0.35, green: 0.85, blue: 0.45)
                        : Color.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            liveDot
            // UI 화면이 아니라 NDI 송출 가로/세로(1280×720 ↔ 720×1280).
            Button(session.ndi.sendPortrait ? "가로 송출" : "세로 송출") {
                session.ndi.toggleSendOrientation()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            Button("더보기") { showMore = true }
                .buttonStyle(.bordered)
                .controlSize(.mini)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .frame(height: 36)
        .background(Color.black.opacity(0.45))
    }

    private var liveDot: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(session.ndi.sending ? Color.red : Color.secondary)
                .frame(width: 8, height: 8)
            Text(session.ndi.sending ? "LIVE" : "OFF")
                .font(.caption2.weight(.bold))
                .foregroundStyle(ink)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.white.opacity(0.12), in: Capsule())
    }

    private var statusLine: String {
        let res = session.ndi.resolutionText ?? "—"
        let fps = session.ndi.fpsText.map { "\($0)fps" } ?? "—"
        return "\(session.ndi.sourceName) · \(res) · \(fps)"
    }

    private var bottomBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(localIpLine)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button("IP") { localIpLine = PhoneCamLocalAddress.summaryLine() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            HStack(spacing: 10) {
                Button(session.ndi.sending ? "송출 중" : "송출 시작") {
                    session.ndi.startSending()
                }
                .buttonStyle(.borderedProminent)
                .disabled(session.ndi.sending)
                Button("중지") { session.ndi.stop() }
                    .buttonStyle(.bordered)
                Button("스틸") { session.ndi.captureStillToPhotos() }
                    .buttonStyle(.bordered)
                Button(session.ble.phase == .scanning ? "OM…" : "OM 스캔") {
                    session.ble.showAllNearby = false
                    session.ble.startScan()
                }
                .buttonStyle(.bordered)
            }
            if !session.ndi.lastStillNote.isEmpty {
                Text(session.ndi.lastStillNote)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if !session.ble.linkedName.isEmpty || session.ble.phase == .scanning {
                Text(session.ble.linkedName.isEmpty ? session.ble.note : "오즈모 \(session.ble.linkedName)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.black.opacity(0.55))
    }

    private var moreSheet: some View {
        NavigationStack {
            List {
                Section("NDI 이름") {
                    TextField("예: 무대왼쪽 / Cam1", text: Binding(
                        get: { session.ndi.customNameDraft },
                        set: { session.ndi.customNameDraft = $0 }
                    ))
                    Button("이름 저장·적용") {
                        let applied = session.ndi.applyCustomNameFromDraft()
                        session.lastCommandNote = "NDI 이름 \(applied)"
                        if session.hostMode {
                            session.stopHostMode()
                            session.startHostMode(scanBle: false)
                        } else {
                            session.ndi.startSending()
                        }
                    }
                    Text("지금 \(session.ndi.sourceName)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                Section("연결") {
                    Toggle("제어 호스트(TCP 9091)", isOn: Binding(
                        get: { session.hostMode },
                        set: { on in
                            if on { session.startHostMode(scanBle: false) }
                            else { session.stopHostMode() }
                        }
                    ))
                    Text("클라이언트 \(session.hostClients)")
                    Button("로컬 네트워크·Bonjour 확인") { lanProbe.probe() }
                    Text(lanProbe.note).font(.caption2)
                    Text("Multicast Y22WH76D9S Submitted면 UDP 경로 한계 가능. Bonjour·같은 Wi‑Fi·로컬네트워크 허용 확인.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Section("오즈모 BLE") {
                    Button("근처 전부 스캔") {
                        session.ble.showAllNearby = true
                        session.ble.startScan()
                    }
                    Button("BLE 끊기") { session.ble.disconnect() }
                    let list = session.ble.showAllNearby ? session.ble.rawNearby : session.ble.seen
                    ForEach(list) { item in
                        Button("\(item.kind.title) \(item.name) · \(item.rssi)dBm") {
                            session.ble.connect(item)
                        }
                    }
                    Text(session.ble.note).font(.caption2)
                }
                Section("상태") {
                    Text("NDI \(session.ndi.sending ? "ON" : "OFF") · \(session.ndi.sourceName)")
                    Text("해상도 \(session.ndi.resolutionText ?? "—") · \(session.ndi.fpsText ?? "—") fps")
                    Text(session.wake.note)
                    if !session.smokeNote.isEmpty { Text(session.smokeNote) }
                }
            }
            .navigationTitle("설정·연결")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { showMore = false }
                }
            }
        }
    }
}
