import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// NDI Mobile Camera 호스트 UI — 가로·세로 목업(2026-12-08) 기준.
/// 가로: 미리보기 좌 + 우측 패널. 세로: 미리보기 위 + 아래 컨트롤.
/// LIVE·이름·해상도·오디오미터·격자. 헤더(상태바) 가림 금지.
struct NDIMobileCameraHostScreen: View {
    @StateObject private var session = PhoneCamSession()
    @StateObject private var lanProbe = PhoneCamLocalNetworkProbe()
    @StateObject private var audioMeter = PhoneCamAudioMeter()
    @State private var showMore = false
    @State private var ipIndex = 0
    @State private var currentIp = PhoneCamLocalAddress.preferred()
    @State private var showGrid = true

    private let panelBg = Color(red: 0.09, green: 0.09, blue: 0.10)
    private let cardBg = Color(red: 0.14, green: 0.14, blue: 0.16)
    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)
    private let accentBlue = Color(red: 0.23, green: 0.51, blue: 0.96)
    private let stopRed = Color(red: 0.90, green: 0.27, blue: 0.27)

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                Color.black.ignoresSafeArea()
                if landscape {
                    landscapeBody(safeTop: geo.safeAreaInsets.top)
                } else {
                    portraitBody(safeTop: geo.safeAreaInsets.top)
                }
                if session.wake.blackout {
                    Color.black.ignoresSafeArea()
                        .overlay(Text("화면 절전 · 길게 눌러 해제").foregroundStyle(.white.opacity(0.55)))
                        .onLongPressGesture {
                            session.setBlackout(false)
                            session.wake.setBlackout(false)
                        }
                }
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showMore) { moreSheet }
        .onAppear {
            refreshIp(advance: false)
            lanProbe.probe()
            session.ndi.setSendPortrait(false)
            audioMeter.start()
            if !session.hostMode {
                session.startHostMode(scanBle: false)
            } else if !session.ndi.sending {
                session.ndi.startSending()
            }
        }
        .onDisappear {
            lanProbe.stop()
            audioMeter.stop()
        }
    }

    // MARK: - Landscape (미리보기 좌 + 우측 패널)

    private func landscapeBody(safeTop: CGFloat) -> some View {
        HStack(spacing: 0) {
            previewStack(safeTop: safeTop, showSettingsGear: false)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            landscapePanel
                .frame(width: 300)
                .frame(maxHeight: .infinity)
                .background(panelBg)
        }
        .ignoresSafeArea(edges: .bottom)
    }

    private var landscapePanel: some View {
        VStack(spacing: 12) {
            statusCards(compact: false)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                orientTile
                stillTile
                sleepTile
                settingsTile
            }
            stopButton
            Spacer(minLength: 0)
        }
        .padding(14)
        .padding(.top, 8)
    }

    // MARK: - Portrait (미리보기 위 + 아래 컨트롤)

    private func portraitBody(safeTop: CGFloat) -> some View {
        VStack(spacing: 0) {
            previewStack(safeTop: safeTop, showSettingsGear: true)
                .frame(maxWidth: .infinity)
                .frame(maxHeight: .infinity)
            portraitPanel
                .background(panelBg)
        }
    }

    private var portraitPanel: some View {
        VStack(spacing: 12) {
            statusCards(compact: true)
            HStack(spacing: 10) {
                orientTile
                stillTile
                sleepTile
            }
            .frame(height: 88)
            HStack(spacing: 10) {
                stopButton
                settingsWideButton
                    .frame(width: 88)
            }
            .frame(height: 56)
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 18)
    }

    // MARK: - Preview

    private func previewStack(safeTop: CGFloat, showSettingsGear: Bool) -> some View {
        ZStack {
            previewLayer
            if showGrid {
                RuleOfThirdsGrid()
                    .stroke(style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
                    .foregroundStyle(.white.opacity(0.55))
                    .padding(2)
                    .allowsHitTesting(false)
            }
            HStack {
                Spacer(minLength: 0)
                AudioMeterBars(left: audioMeter.left, right: audioMeter.right)
                    .frame(width: 18, height: 140)
                    .padding(.trailing, 10)
            }
            VStack {
                HStack(alignment: .top, spacing: 10) {
                    liveHeader
                    Spacer(minLength: 0)
                    if showSettingsGear {
                        Button { showMore = true } label: {
                            Image(systemName: "gearshape.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(ink)
                                .frame(width: 40, height: 40)
                                .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, max(safeTop, 8) + 4)
                Spacer(minLength: 0)
            }
        }
        .clipped()
    }

    private var previewLayer: some View {
        Group {
            if let img = session.ndi.previewImage {
                let aspect = CGFloat(img.width) / max(CGFloat(img.height), 1)
                Image(decorative: img, scale: 1.0)
                    .resizable()
                    .aspectRatio(aspect, contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black)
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
        .background(Color.black)
    }

    private var liveHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(session.ndi.sending ? Color.red : Color.secondary)
                        .frame(width: 7, height: 7)
                    Text(session.ndi.sending ? "LIVE" : "OFF")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    (session.ndi.sending ? Color.red.opacity(0.92) : Color.white.opacity(0.18)),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                Text(displayCamName)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            Text(techLine)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.white.opacity(0.7))
        }
        .padding(10)
        .background(Color.black.opacity(0.42), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Status cards

    private func statusCards(compact: Bool) -> some View {
        VStack(spacing: 0) {
            statusRow(
                title: "네트워크 IP",
                value: currentIp,
                dot: Color(red: 0.30, green: 0.85, blue: 0.45),
                actionTitle: "IP 전환",
                systemImage: "arrow.left.arrow.right"
            ) {
                refreshIp(advance: true)
            }
            Divider().background(Color.white.opacity(0.08))
            statusRow(
                title: "오즈모 짐벌",
                value: osmoStatusLine,
                dot: osmoDotColor,
                actionTitle: session.ble.phase == .scanning ? "OM…" : "OM 스캔",
                systemImage: "antenna.radiowaves.left.and.right"
            ) {
                session.ble.showAllNearby = false
                session.ble.startScan()
            }
        }
        .background(cardBg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func statusRow(
        title: String,
        value: String,
        dot: Color,
        actionTitle: String,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Circle().fill(dot).frame(width: 7, height: 7)
                    Text(value)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(ink)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Button(action: action) {
                HStack(spacing: 4) {
                    Image(systemName: systemImage)
                        .font(.caption2.weight(.semibold))
                    Text(actionTitle)
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
    }

    // MARK: - Tiles / actions

    private var orientTile: some View {
        let portrait = session.ndi.sendPortrait
        return actionTile(
            title: portrait ? "세로 송출" : "가로 송출",
            systemImage: portrait ? "iphone" : "iphone.landscape",
            active: true
        ) {
            session.ndi.toggleSendOrientation()
        }
    }

    private var stillTile: some View {
        actionTile(title: "스틸", systemImage: "camera.aperture", active: false) {
            session.ndi.captureStillToPhotos()
        }
    }

    private var sleepTile: some View {
        actionTile(
            title: "화면 절전",
            systemImage: "moon.stars.fill",
            active: session.wake.blackout
        ) {
            let on = !session.wake.blackout
            session.setBlackout(on)
            session.wake.setBlackout(on)
        }
    }

    private var settingsTile: some View {
        actionTile(title: "설정", systemImage: "gearshape.fill", active: false) {
            showMore = true
        }
    }

    private var settingsWideButton: some View {
        Button { showMore = true } label: {
            VStack(spacing: 6) {
                Image(systemName: "gearshape.fill")
                    .font(.title3)
                Text("설정")
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(cardBg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func actionTile(
        title: String,
        systemImage: String,
        active: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.title2)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(active ? .white : ink)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 84)
            .background(
                active ? accentBlue : cardBg,
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    private var stopButton: some View {
        Button {
            if session.ndi.sending {
                session.ndi.stop()
            } else {
                session.ndi.startSending()
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: session.ndi.sending ? "stop.fill" : "play.fill")
                Text(session.ndi.sending ? "송출 중지" : "송출 시작")
                    .font(.headline.weight(.bold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(
                session.ndi.sending ? stopRed : accentBlue,
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - More sheet

    private var moreSheet: some View {
        NavigationStack {
            List {
                Section("NDI 이름") {
                    TextField("예: 아이폰 조준 / Cam1", text: Binding(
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
                Section("미리보기") {
                    Toggle("격자", isOn: $showGrid)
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
                    if !session.ndi.lastStillNote.isEmpty {
                        Text(session.ndi.lastStillNote)
                    }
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

    // MARK: - Derived

    private var displayCamName: String {
        let draft = session.ndi.customNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !draft.isEmpty {
            return PhoneCamNdiBridge.stripSourcePrefix(draft)
        }
        let stripped = PhoneCamNdiBridge.stripSourcePrefix(session.ndi.sourceName)
        if !stripped.isEmpty { return stripped }
        #if canImport(UIKit)
        return UIDevice.current.name
        #else
        return session.ndi.sourceName
        #endif
    }

    private var techLine: String {
        let res = prettyRes(session.ndi.resolutionText)
        let fps = session.ndi.fpsText.map { "\($0)fps" } ?? "—fps"
        return "\(res) · \(fps) · NDI"
    }

    private func prettyRes(_ raw: String?) -> String {
        guard let raw else { return "—" }
        let lower = raw.lowercased()
        if lower.contains("1920") || lower.contains("1080") { return "1080p" }
        if lower.contains("1280") || lower.contains("720") { return "720p" }
        if lower.contains("3840") || lower.contains("2160") { return "4K" }
        return raw
    }

    private var osmoStatusLine: String {
        if session.ble.isDriveReady {
            if let batt = session.battery {
                return "연결됨 · \(batt)%"
            }
            let name = session.ble.linkedName
            return name.isEmpty ? "연결됨" : "연결됨 · \(name)"
        }
        switch session.ble.phase {
        case .scanning: return "스캔 중…"
        case .connecting: return "연결 중…"
        case .failed: return "끊김"
        default:
            return session.ble.linkedName.isEmpty ? "끊김" : "끊김 · \(session.ble.linkedName)"
        }
    }

    private var osmoDotColor: Color {
        session.ble.isDriveReady
            ? Color(red: 0.30, green: 0.65, blue: 0.98)
            : Color.secondary
    }

    private func refreshIp(advance: Bool) {
        let list = PhoneCamLocalAddress.ipv4List()
        if list.isEmpty {
            currentIp = "IP 없음"
            return
        }
        if advance {
            ipIndex = (ipIndex + 1) % list.count
        }
        if ipIndex < 0 || ipIndex >= list.count { ipIndex = 0 }
        currentIp = list[ipIndex]
    }
}

// MARK: - Overlays

private struct RuleOfThirdsGrid: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let xs = [rect.minX + rect.width / 3, rect.minX + 2 * rect.width / 3]
        let ys = [rect.minY + rect.height / 3, rect.minY + 2 * rect.height / 3]
        for x in xs {
            p.move(to: CGPoint(x: x, y: rect.minY))
            p.addLine(to: CGPoint(x: x, y: rect.maxY))
        }
        for y in ys {
            p.move(to: CGPoint(x: rect.minX, y: y))
            p.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        return p
    }
}

private struct AudioMeterBars: View {
    var left: CGFloat
    var right: CGFloat

    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            meterColumn(left)
            meterColumn(right)
        }
        .padding(5)
        .background(Color.black.opacity(0.45), in: Capsule())
    }

    private func meterColumn(_ level: CGFloat) -> some View {
        GeometryReader { geo in
            let h = geo.size.height
            let filled = max(2, h * min(1, max(0, level)))
            ZStack(alignment: .bottom) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.25, green: 0.85, blue: 0.40),
                                Color(red: 0.95, green: 0.85, blue: 0.25),
                                Color(red: 0.95, green: 0.25, blue: 0.25)
                            ],
                            startPoint: .bottom,
                            endPoint: .top
                        )
                    )
                    .frame(height: filled)
            }
        }
        .frame(width: 5)
    }
}
