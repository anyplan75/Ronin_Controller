import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// NDI Mobile Camera — media 목업(가로·세로) + 플랫 다크 팔레트.
/// 가로: 좌~68% 뷰파인더(HUD·격자·미터) + 우~32% 사이드바(IP·OM·2×2·중지)
/// 세로: 헤더(LIVE·이름·해상도·설정) 바로 아래 16:9 미리보기 · 카드·3버튼·중지+설정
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
                if landscape {
                    landscapeBody(width: geo.size.width, height: geo.size.height, safeTop: geo.safeAreaInsets.top)
                } else {
                    portraitBody(safeTop: geo.safeAreaInsets.top)
                }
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

    // MARK: Portrait — 목업: 헤더 바로 아래 미리보기 · 카드·3버튼·중지+설정

    private func portraitBody(safeTop: CGFloat) -> some View {
        VStack(spacing: 0) {
            portraitHeader
                .padding(.horizontal, 14)
                .padding(.top, max(safeTop, 8))
                .padding(.bottom, 10)

            viewfinder(showHud: false, showSettingsGear: false, safeTop: 0)
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .background(Color.black)

            VStack(spacing: 12) {
                statusCards
                HStack(spacing: 10) {
                    iconTile(
                        title: session.ndi.sendPortrait ? "세로 송출" : "가로 송출",
                        systemImage: session.ndi.sendPortrait ? "iphone" : "iphone.landscape",
                        active: true
                    ) { session.ndi.toggleSendOrientation() }
                    iconTile(title: "스틸", systemImage: "camera.aperture", active: false) {
                        session.ndi.captureStillToPhotos()
                    }
                    iconTile(
                        title: "화면 절전",
                        systemImage: "moon.stars.fill",
                        active: session.wake.blackout
                    ) {
                        let on = !session.wake.blackout
                        session.setBlackout(on)
                        session.wake.setBlackout(on)
                    }
                }
                .frame(height: 96)
                HStack(spacing: 10) {
                    stopButton
                    iconTile(title: "설정", systemImage: "gearshape.fill", active: false) {
                        showMore = true
                    }
                    .frame(width: 88)
                }
                .frame(height: 56)
            }
            .padding(14)
            Spacer(minLength: 0)
        }
        .background(bg)
        // 헤더가 safeTop을 쓰므로 시스템 상단 인셋은 한 번만 적용
        .ignoresSafeArea(edges: .top)
    }

    /// 세로 목업 헤더 — LIVE · 이름 · 해상도 · 우상단 설정. 미리보기와 분리.
    private var portraitHeader: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    liveBadge
                    Text(displayCamName)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                }
                Text(techLine)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(muted)
            }
            Spacer(minLength: 0)
            Button { showMore = true } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(ink)
                    .frame(width: 36, height: 36)
                    .background(tile, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Landscape — 목업: 뷰파인더+HUD / 사이드바 IP·OM·2×2·중지

    private func landscapeBody(width: CGFloat, height: CGFloat, safeTop: CGFloat) -> some View {
        let sideW = width * 0.32
        let leftW = width - sideW
        // 좌측 영역 안에 정확히 16:9 뷰파인더(잘림·레터박스 금지).
        let vfW: CGFloat
        let vfH: CGFloat
        if leftW / 16 * 9 <= height {
            vfW = leftW
            vfH = leftW / 16 * 9
        } else {
            vfH = height
            vfW = height / 9 * 16
        }
        return HStack(spacing: 0) {
            ZStack {
                Color.black
                viewfinder(showHud: true, showSettingsGear: false, safeTop: max(safeTop, 8))
                    .frame(width: vfW, height: vfH)
            }
            .frame(width: leftW, height: height)

            VStack(spacing: 12) {
                statusCards
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    iconTile(
                        title: session.ndi.sendPortrait ? "세로 송출" : "가로 송출",
                        systemImage: session.ndi.sendPortrait ? "iphone" : "iphone.landscape",
                        active: true
                    ) { session.ndi.toggleSendOrientation() }
                    iconTile(title: "스틸", systemImage: "camera.aperture", active: false) {
                        session.ndi.captureStillToPhotos()
                    }
                    iconTile(
                        title: "화면 절전",
                        systemImage: "moon.stars.fill",
                        active: session.wake.blackout
                    ) {
                        let on = !session.wake.blackout
                        session.setBlackout(on)
                        session.wake.setBlackout(on)
                    }
                    iconTile(title: "설정", systemImage: "gearshape.fill", active: false) {
                        showMore = true
                    }
                }
                stopButton
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(width: sideW, height: height, alignment: .top)
            .background(panel)
        }
        .ignoresSafeArea(edges: .bottom)
    }

    // MARK: Viewfinder + HUD (목업)

    private func viewfinder(showHud: Bool, showSettingsGear: Bool, safeTop: CGFloat) -> some View {
        ZStack {
            Color.black
            // 영상 + 격자는 같은 프레임·클립(미리보기 밖으로 격자 금지).
            GeometryReader { g in
                let box = videoDrawRect(in: g.size, image: session.ndi.previewImage)
                ZStack {
                    if let img = session.ndi.previewImage {
                        Image(decorative: img, scale: 1.0)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: box.width, height: box.height)
                    } else {
                        Color.black
                            .frame(width: box.width, height: box.height)
                        Text(session.ndi.sending ? "송출 준비…" : "미리보기 대기")
                            .font(.subheadline)
                            .foregroundStyle(muted)
                    }
                    if showGrid {
                        RuleOfThirdsGrid()
                            .stroke(
                                Color.white.opacity(0.45),
                                style: StrokeStyle(lineWidth: 1, dash: [5, 5])
                            )
                            .frame(width: box.width, height: box.height)
                            .allowsHitTesting(false)
                    }
                }
                .frame(width: box.width, height: box.height)
                .clipped()
                .position(x: box.midX, y: box.midY)
            }
            HStack {
                Spacer(minLength: 0)
                AudioMeterBars(left: audioMeter.left, right: audioMeter.right, green: green, red: red)
                    .frame(width: 16, height: 120)
                    .padding(.trailing, 10)
            }
            if showHud {
                VStack {
                    HStack(alignment: .top, spacing: 10) {
                        hudBadge
                        Spacer(minLength: 0)
                        if showSettingsGear {
                            Button { showMore = true } label: {
                                Image(systemName: "gearshape.fill")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(ink)
                                    .frame(width: 36, height: 36)
                                    .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, safeTop + 6)
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(Rectangle())
    }

    /// 뷰파인더 상자 안에서 영상(없으면 16:9) 그릴 사각형. 격자도 이 안에만.
    private func videoDrawRect(in size: CGSize, image: CGImage?) -> CGRect {
        let aspect: CGFloat
        if let image {
            aspect = CGFloat(image.width) / max(CGFloat(image.height), 1)
        } else {
            aspect = 16.0 / 9.0
        }
        let boxAspect = size.width / max(size.height, 1)
        let drawW: CGFloat
        let drawH: CGFloat
        if abs(aspect - boxAspect) < 0.02 {
            drawW = size.width
            drawH = size.height
        } else if aspect > boxAspect {
            drawW = size.width
            drawH = size.width / aspect
        } else {
            drawH = size.height
            drawW = size.height * aspect
        }
        return CGRect(
            x: (size.width - drawW) / 2,
            y: (size.height - drawH) / 2,
            width: drawW,
            height: drawH
        )
    }

    private var hudBadge: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                liveBadge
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
        .background(Color.black.opacity(0.42), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
        .background(session.ndi.sending ? red : tile, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    // MARK: Cards / tiles

    private var statusCards: some View {
        VStack(spacing: 0) {
            statusRow(
                title: "네트워크 IP",
                value: currentIp,
                dot: green,
                actionTitle: "IP 전환",
                actionImage: "arrow.left.arrow.right"
            ) { refreshIp(advance: true) }
            Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)
            statusRow(
                title: "오즈모 짐벌",
                value: osmoStatusLine,
                dot: session.ble.isDriveReady ? blue : muted,
                actionTitle: session.ble.phase == .scanning ? "OM…" : "OM 스캔",
                actionImage: "antenna.radiowaves.left.and.right"
            ) {
                session.ble.showAllNearby = false
                session.ble.startScan()
            }
        }
        .background(tile, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func statusRow(
        title: String,
        value: String,
        dot: Color,
        actionTitle: String,
        actionImage: String,
        onTap: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.caption2).foregroundStyle(muted)
                HStack(spacing: 6) {
                    Circle().fill(dot).frame(width: 7, height: 7)
                    Text(value)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(ink)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Button(action: onTap) {
                HStack(spacing: 4) {
                    Image(systemName: actionImage).font(.caption2.weight(.semibold))
                    Text(actionTitle).font(.caption.weight(.semibold))
                }
                .foregroundStyle(ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(panel, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
    }

    private func iconTile(
        title: String,
        systemImage: String,
        active: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.title3)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(active ? blue : tile, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var stopButton: some View {
        Button {
            if session.ndi.sending { session.ndi.stop() }
            else { session.ndi.startSending() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: session.ndi.sending ? "stop.fill" : "play.fill")
                Text(session.ndi.sending ? "송출 중지" : "송출 시작")
                    .font(.headline.weight(.bold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                session.ndi.sending ? red : blue,
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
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
                    Text("표시 \(displayCamName) · 광고 \(session.ndi.sourceName)")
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
                    Text("NDI \(session.ndi.sending ? "ON" : "OFF") · \(displayCamName)")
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

    // MARK: Derived

    private var displayCamName: String {
        let draft = session.ndi.customNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !draft.isEmpty {
            return PhoneCamNdiBridge.stripSourcePrefix(draft)
        }
        return PhoneCamNdiBridge.displayLabel(fromNdiName: session.ndi.sourceName, limit: 24)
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
        HStack(alignment: .bottom, spacing: 3) {
            col(left)
            col(right)
        }
        .padding(5)
        .background(Color.black.opacity(0.45), in: Capsule())
    }

    private func col(_ level: CGFloat) -> some View {
        GeometryReader { geo in
            let h = geo.size.height
            let filled = max(2, h * min(1, max(0, level)))
            ZStack(alignment: .bottom) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule()
                    .fill(LinearGradient(colors: [green, Color.yellow, red], startPoint: .bottom, endPoint: .top))
                    .frame(height: filled)
            }
        }
        .frame(width: 5)
    }
}
