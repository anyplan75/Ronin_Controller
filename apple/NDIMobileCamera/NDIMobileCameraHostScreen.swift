import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// NDI Mobile Camera — Control과 동일 플랫 다크.
/// #0D0F12/#15181E/#262B35/#2F80ED/#E5484D/#22C55E · tabular-nums.
/// 영상 위 버튼 금지. 장식·겹침 제거.
struct NDIMobileCameraHostScreen: View {
    @StateObject private var session = PhoneCamSession()
    @StateObject private var lanProbe = PhoneCamLocalNetworkProbe()
    @StateObject private var audioMeter = PhoneCamAudioMeter()
    @State private var showMore = false
    @State private var ipIndex = 0
    @State private var currentIp = PhoneCamLocalAddress.preferred()
    @State private var showGrid = true

    private let bg = Color(hex: 0x0D0F12)
    private let panel = Color(hex: 0x15181E)
    private let tile = Color(hex: 0x262B35)
    private let blue = Color(hex: 0x2F80ED)
    private let red = Color(hex: 0xE5484D)
    private let green = Color(hex: 0x22C55E)
    private let ink = Color.white.opacity(0.92)
    private let muted = Color.white.opacity(0.55)

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                bg.ignoresSafeArea()
                if landscape { landscapeBody(width: geo.size.width, height: geo.size.height) }
                else { portraitBody(safeTop: geo.safeAreaInsets.top) }
                if session.wake.blackout {
                    Color.black.ignoresSafeArea()
                        .overlay(Text("화면 절전 · 길게 눌러 해제").foregroundStyle(.white.opacity(0.5)))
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

    // 세로: LIVE+이름+해상도 · 16:9+격자+미터 · IP·오즈모 · 송출/스틸/절전 · 중지+설정
    private func portraitBody(safeTop: CGFloat) -> some View {
        VStack(spacing: 0) {
            headerRow
                .padding(.horizontal, 14)
                .padding(.top, max(safeTop, 8))
                .padding(.bottom, 10)
            viewfinder
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .background(Color.black)
                .padding(.horizontal, 14)
            VStack(spacing: 10) {
                statusCards
                HStack(spacing: 8) {
                    actionTile(title: session.ndi.sendPortrait ? "세로 송출" : "가로 송출", active: true) {
                        session.ndi.toggleSendOrientation()
                    }
                    actionTile(title: "스틸", active: false) { session.ndi.captureStillToPhotos() }
                    actionTile(title: "절전", active: session.wake.blackout) {
                        let on = !session.wake.blackout
                        session.setBlackout(on)
                        session.wake.setBlackout(on)
                    }
                }
                .frame(height: 72)
                HStack(spacing: 8) {
                    stopButton
                    settingsButton.frame(width: 72)
                }
                .frame(height: 48)
            }
            .padding(14)
            Spacer(minLength: 0)
        }
        .background(bg)
    }

    // 가로: 좌~68% 뷰파인더 · 우~32% 사이드바
    private func landscapeBody(width: CGFloat, height: CGFloat) -> some View {
        let sideW = width * 0.32
        return HStack(spacing: 0) {
            ZStack {
                Color.black
                viewfinder
            }
            .frame(width: width - sideW, height: height)

            VStack(spacing: 10) {
                headerRowCompact
                statusCards
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    actionTile(title: session.ndi.sendPortrait ? "세로 송출" : "가로 송출", active: true) {
                        session.ndi.toggleSendOrientation()
                    }
                    actionTile(title: "스틸", active: false) { session.ndi.captureStillToPhotos() }
                    actionTile(title: "절전", active: session.wake.blackout) {
                        let on = !session.wake.blackout
                        session.setBlackout(on)
                        session.wake.setBlackout(on)
                    }
                    actionTile(title: "설정", active: false) { showMore = true }
                }
                stopButton
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(width: sideW, height: height, alignment: .top)
            .background(panel)
        }
        .ignoresSafeArea(edges: .bottom)
    }

    private var headerRow: some View {
        HStack(spacing: 10) {
            liveBadge
            VStack(alignment: .leading, spacing: 2) {
                Text(displayCamName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                    .lineLimit(1)
                Text(techLine)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    private var headerRowCompact: some View {
        VStack(alignment: .leading, spacing: 6) {
            liveBadge
            Text(displayCamName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
                .lineLimit(1)
            Text(techLine)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(muted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var liveBadge: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(session.ndi.sending ? Color.white : muted)
                .frame(width: 6, height: 6)
            Text(session.ndi.sending ? "LIVE" : "OFF")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(session.ndi.sending ? red : tile)
    }

    /// 격자·오디오미터만. 버튼 없음.
    private var viewfinder: some View {
        ZStack {
            if let img = session.ndi.previewImage {
                Image(decorative: img, scale: 1.0)
                    .resizable()
                    .scaledToFill()
            } else {
                bg
                Text(session.ndi.sending ? "송출 준비…" : "미리보기 대기")
                    .font(.subheadline)
                    .foregroundStyle(muted)
            }
            if showGrid {
                RuleOfThirdsGrid()
                    .stroke(Color.white.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .allowsHitTesting(false)
            }
            HStack {
                Spacer(minLength: 0)
                AudioMeterBars(left: audioMeter.left, right: audioMeter.right, green: green, red: red)
                    .frame(width: 14, height: 96)
                    .padding(.trailing, 8)
            }
        }
        .clipped()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var statusCards: some View {
        VStack(spacing: 0) {
            statusRow(title: "네트워크 IP", value: currentIp, dot: green, action: "IP 전환") {
                refreshIp(advance: true)
            }
            Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)
            statusRow(
                title: "오즈모 짐벌",
                value: osmoStatusLine,
                dot: session.ble.isDriveReady ? blue : muted,
                action: session.ble.phase == .scanning ? "OM…" : "OM 스캔"
            ) {
                session.ble.showAllNearby = false
                session.ble.startScan()
            }
        }
        .background(tile)
    }

    private func statusRow(
        title: String,
        value: String,
        dot: Color,
        action: String,
        onTap: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption2).foregroundStyle(muted)
                HStack(spacing: 6) {
                    Circle().fill(dot).frame(width: 6, height: 6)
                    Text(value)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(ink)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Button(action: onTap) {
                Text(action)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(panel)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func actionTile(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(active ? blue : tile)
        }
        .buttonStyle(.plain)
    }

    private var stopButton: some View {
        Button {
            if session.ndi.sending { session.ndi.stop() }
            else { session.ndi.startSending() }
        } label: {
            Text(session.ndi.sending ? "송출 중지" : "송출 시작")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(session.ndi.sending ? red : blue)
        }
        .buttonStyle(.plain)
    }

    private var settingsButton: some View {
        Button { showMore = true } label: {
            Text("설정")
                .font(.caption.weight(.semibold))
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(tile)
        }
        .buttonStyle(.plain)
    }

    private var moreSheet: some View {
        NavigationStack {
            List {
                Section("NDI 이름") {
                    TextField("예: 아이폰 조준", text: Binding(
                        get: { session.ndi.customNameDraft },
                        set: { session.ndi.customNameDraft = $0 }
                    ))
                    Button("이름 저장·적용") {
                        _ = session.ndi.applyCustomNameFromDraft()
                        if session.hostMode {
                            session.stopHostMode()
                            session.startHostMode(scanBle: false)
                        } else {
                            session.ndi.startSending()
                        }
                    }
                    Text("지금 \(session.ndi.sourceName)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Section("미리보기") { Toggle("격자", isOn: $showGrid) }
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
                        .font(.body.monospacedDigit())
                    Text("해상도 \(session.ndi.resolutionText ?? "—") · \(session.ndi.fpsText ?? "—") fps")
                        .font(.body.monospacedDigit())
                    Text(session.wake.note)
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

    private var displayCamName: String {
        let draft = session.ndi.customNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !draft.isEmpty { return PhoneCamNdiBridge.stripSourcePrefix(draft) }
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
            if let batt = session.battery { return "연결됨 · \(batt)%" }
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

    private func refreshIp(advance: Bool) {
        let list = PhoneCamLocalAddress.ipv4List()
        if list.isEmpty {
            currentIp = "IP 없음"
            return
        }
        if advance { ipIndex = (ipIndex + 1) % list.count }
        if ipIndex < 0 || ipIndex >= list.count { ipIndex = 0 }
        currentIp = list[ipIndex]
    }
}

private extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

private struct RuleOfThirdsGrid: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        for x in [rect.minX + rect.width / 3, rect.minX + 2 * rect.width / 3] {
            p.move(to: CGPoint(x: x, y: rect.minY))
            p.addLine(to: CGPoint(x: x, y: rect.maxY))
        }
        for y in [rect.minY + rect.height / 3, rect.minY + 2 * rect.height / 3] {
            p.move(to: CGPoint(x: rect.minX, y: y))
            p.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        return p
    }
}

private struct AudioMeterBars: View {
    var left: CGFloat
    var right: CGFloat
    var green: Color
    var red: Color

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            col(left)
            col(right)
        }
        .padding(3)
        .background(Color.black.opacity(0.5))
    }

    private func col(_ level: CGFloat) -> some View {
        GeometryReader { geo in
            let h = geo.size.height
            let filled = max(2, h * min(1, max(0, level)))
            ZStack(alignment: .bottom) {
                Rectangle().fill(Color.white.opacity(0.1))
                Rectangle()
                    .fill(LinearGradient(colors: [green, Color.yellow, red], startPoint: .bottom, endPoint: .top))
                    .frame(height: filled)
            }
        }
        .frame(width: 4)
    }
}
