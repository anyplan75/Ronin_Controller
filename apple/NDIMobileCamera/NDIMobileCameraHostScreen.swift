import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// NDI Mobile Camera — 플랫 다크 팔레트.
/// 가로: 미리보기 전체화면(자르지 않음) + 위·옆 투명 오버레이(정보·버튼)
/// 세로: 헤더 → 미리보기 → 하단 카드·버튼
struct NDIMobileCameraHostScreen: View {
    @StateObject private var session = PhoneCamSession()
    @StateObject private var lanProbe = PhoneCamLocalNetworkProbe()
    @StateObject private var audioMeter = PhoneCamAudioMeter()
    @State private var showMore = false
    @State private var showOsmo = false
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
            let safe = geo.safeAreaInsets
            ZStack {
                bg.ignoresSafeArea()
                if landscape {
                    landscapeBody(
                        width: geo.size.width,
                        height: geo.size.height,
                        safe: safe
                    )
                } else {
                    portraitBody(safe: safe)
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
        .sheet(isPresented: $showOsmo) { osmoSheet }
        .onAppear {
            refreshIp()
            lanProbe.probe()
            session.ndi.setSendPortrait(false)
            // 오디오미터·마이크 권한은 사용자가 「송출 시작」할 때만.
            // 진입 시 AVAudioEngine/권한 시트가 격자·미리보기를 가리지 않게 함.
            if !session.hostMode {
                session.startHostMode(scanBle: false)
            } else if !session.ndi.sending {
                session.ndi.startSending()
            }
        }
        .onChange(of: session.ndi.sending) { sending in
            // 자동 송출(재진입)은 권한 시트 안 띄움. 미터는 수동 송출 버튼에서만 start(request:true).
            if !sending {
                audioMeter.stop()
            }
        }
        .onDisappear {
            lanProbe.stop()
            audioMeter.stop()
        }
    }

    // MARK: Portrait — 목업: 헤더 바로 아래 미리보기 · 카드·3버튼·중지+설정

    private func portraitBody(safe: EdgeInsets) -> some View {
        VStack(spacing: 0) {
            portraitHeader
                .padding(.horizontal, 14)
                .padding(.top, max(safe.top, 8))
                .padding(.bottom, 10)

            // 남는 세로 공간을 미리보기가 꽉 채움(16:9 레터박스 금지). 격자·영상은 이 안.
            previewPane(fill: true, showHud: false, showSettingsGear: false, safeTop: 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)

            VStack(spacing: 10) {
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
                .frame(height: 88)
                HStack(spacing: 10) {
                    stopButton
                    iconTile(title: "설정", systemImage: "gearshape.fill", active: false) {
                        showMore = true
                    }
                    .frame(width: 88)
                }
                .frame(height: 52)
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            // 홈 인디케이터·내비 버튼 밖으로
            .padding(.bottom, max(safe.bottom, 12))
        }
        .background(bg)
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

    // MARK: Landscape — 미리보기 전체화면 + 투명 오버레이(정보·버튼)

    private func landscapeBody(width: CGFloat, height: CGFloat, safe: EdgeInsets) -> some View {
        let sideW = min(300, max(160, width * 0.34))
        return ZStack {
            // 전체화면 미리보기 — scaledToFit(자르지 않음).
            previewPane(fill: true, showHud: true, showSettingsGear: false, safeTop: max(safe.top, 8))
                .frame(width: width, height: height)

            HStack(spacing: 0) {
                Spacer(minLength: 0)
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 12) {
                        statusCards
                            .background(Color.black.opacity(0.38), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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
                        .frame(minHeight: 180)
                        stopButton
                            .frame(height: 52)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                }
                .frame(width: sideW)
                .background(Color.black.opacity(0.28))
                .padding(.top, max(safe.top, 8))
                .padding(.bottom, max(safe.bottom, 8))
                .padding(.trailing, max(safe.trailing, 8))
            }
        }
        .frame(width: width, height: height)
        .background(Color.black)
    }

    // MARK: Viewfinder + HUD (목업)

    /// 미리보기 패널. fill=남는 공간을 꽉 채움 · 격자는 이 바운드 안에서만.
    private func previewPane(fill: Bool, showHud: Bool, showSettingsGear: Bool, safeTop: CGFloat) -> some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if let img = session.ndi.previewImage {
                    // scaledToFit — 비율 유지·자르지 않음(여백 OK).
                    Image(decorative: img, scale: 1.0)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    Text(session.ndi.sending ? "송출 준비…" : "미리보기 대기")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                }
                if showGrid {
                    PreviewRuleGrid()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .allowsHitTesting(false)
                }
                HStack {
                    Spacer(minLength: 0)
                    AudioMeterBars(left: audioMeter.left, right: audioMeter.right, green: green, red: red)
                        .frame(width: 16, height: min(120, geo.size.height * 0.35))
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
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .contentShape(Rectangle())
        }
        .frame(maxWidth: .infinity, maxHeight: fill ? .infinity : nil)
        .clipped()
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
                actionTitle: "새로고침",
                actionImage: "arrow.clockwise"
            ) { refreshIp() }
            Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)
            statusRow(
                title: "오즈모",
                value: osmoStatusLine,
                dot: session.ble.isDriveReady ? blue : muted,
                actionTitle: session.ble.isDriveReady ? "기종" : "검색",
                actionImage: "antenna.radiowaves.left.and.right"
            ) {
                showOsmo = true
            }
            // 패드 진단: 시트 안만이 아니라 메인에도 — Control 패드 테스트 중 바로 보임.
            if session.ble.isDriveReady || session.ble.diagLine != "dump · idle" {
                Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)
                VStack(alignment: .leading, spacing: 4) {
                    Text("패드 진단(덤프)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(blue)
                    Text(session.ble.diagLine)
                        .font(.caption2.monospaced())
                        .foregroundStyle(ink)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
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
            if session.ndi.sending {
                session.ndi.stop()
            } else {
                session.ndi.startSending()
                audioMeter.start(requestIfNeeded: true)
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: session.ndi.sending ? "stop.fill" : "play.fill")
                Text(session.ndi.sending ? "녹화 정지" : "녹화 시작")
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
                        // mDNS를 새 sourceName(커스텀-deviceId)에 맞춤 — Control 교차 방지.
                        session.refreshHostAdvertisement()
                        if session.hostMode {
                            session.stopHostMode()
                            session.startHostMode(scanBle: false)
                        } else {
                            session.ndi.startSending()
                        }
                    }
                    Text("이름 \(displayCamName)")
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
                Section("오즈모") {
                    Button(session.ble.isDriveReady
                           ? (session.ble.linkedName.isEmpty ? "Osmo" : session.ble.linkedName)
                           : "Osmo 검색·연결") {
                        showOsmo = true
                    }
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

    /// 화면에는 저장 이름만. Ronin·Localhost 광고명은 숨김.
    private var displayCamName: String {
        let draft = session.ndi.customNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !draft.isEmpty {
            return PhoneCamNdiBridge.stripSourcePrefix(draft)
        }
        if let saved = PhoneCamNdiBridge.loadSavedCustomName() {
            return PhoneCamNdiBridge.stripSourcePrefix(saved)
        }
        return PhoneCamNdiBridge.displayLabel(fromNdiName: session.ndi.sourceName, limit: 16)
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
            let kind = session.ble.linkedKind.title
            let name = session.ble.linkedName
            return name.isEmpty ? "연결됨 · \(kind)" : "연결됨 · \(kind) · \(name)"
        }
        switch session.ble.phase {
        case .scanning: return "검색 중…"
        case .connecting: return "연결 중…"
        default: return "미연결"
        }
    }

    /// 검색 → 목록 탭 → 연결. 선택 행 강조·기종명·연결됨 명확.
    private var osmoSheet: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(osmoHeaderTitle)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(session.ble.isDriveReady ? green : ink)
                        Text(osmoHeaderSub)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                    Button("검색") { session.ble.startScan() }
                        .font(.body.weight(.semibold))
                    if session.ble.isDriveReady || session.ble.phase == .connecting {
                        Button("끊기", role: .destructive) { session.ble.disconnect() }
                    }
                }
                Section {
                    Text(session.ble.diagLine)
                        .font(.footnote.monospaced())
                        .foregroundStyle(ink)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    #if os(iOS)
                    Button("진단 줄 복사") {
                        UIPasteboard.general.string = session.ble.diagLine
                    }
                    .font(.subheadline.weight(.semibold))
                    #endif
                } header: {
                    Text("패드 진단(덤프) · Control 패드 움직일 때 여기·메인 카드 갱신")
                }
                Section("목록") {
                    if session.ble.seen.isEmpty {
                        Text(session.ble.phase == .scanning ? "찾는 중…" : "검색을 누르세요")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(osmoListOrdered) { item in
                        let linked = isOsmoLinked(item)
                        Button {
                            if !session.ble.isDriveReady {
                                session.ble.connect(item)
                            }
                        } label: {
                            HStack(alignment: .center, spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.kind.title)
                                        .font(.headline.weight(.bold))
                                        .foregroundStyle(linked ? green : ink)
                                    Text(item.name.isEmpty ? "Osmo" : item.name)
                                        .font(.subheadline)
                                        .foregroundStyle(linked ? green.opacity(0.85) : muted)
                                }
                                Spacer(minLength: 8)
                                Text(linked ? "연결됨" : (session.ble.phase == .connecting && item.name == session.ble.linkedName ? "연결 중" : "선택"))
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(linked ? green : blue)
                            }
                            .padding(.vertical, 6)
                            .padding(.horizontal, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(linked ? green.opacity(0.18) : Color.clear)
                            )
                        }
                        .disabled(session.ble.isDriveReady && !linked)
                        .opacity(session.ble.isDriveReady && !linked ? 0.45 : 1)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Osmo")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { showOsmo = false }
                }
            }
            .onAppear {
                session.ble.seedConnectedOsmoIntoSeen()
                if session.ble.phase != .scanning, session.ble.phase != .connecting {
                    session.ble.startScan()
                }
            }
        }
    }

    private var osmoHeaderTitle: String {
        if session.ble.isDriveReady {
            return "연결됨 · \(session.ble.linkedKind.title)"
        }
        switch session.ble.phase {
        case .scanning: return "검색 중…"
        case .connecting: return "연결 중…"
        default: return "미연결"
        }
    }

    private var osmoHeaderSub: String {
        if session.ble.isDriveReady {
            let n = session.ble.linkedName
            return n.isEmpty ? "Osmo" : n
        }
        return session.ble.seen.isEmpty ? "목록에서 기기를 선택하세요" : "아래 목록에서 하나를 탭"
    }

    private func isOsmoLinked(_ item: PhoneCamBleGimbal.Seen) -> Bool {
        guard session.ble.isDriveReady else { return false }
        if let id = session.ble.linkedPeripheralId, item.id == id { return true }
        return !item.name.isEmpty && item.name == session.ble.linkedName
    }

    private var osmoListOrdered: [PhoneCamBleGimbal.Seen] {
        session.ble.seen.sorted { a, b in
            let la = isOsmoLinked(a)
            let lb = isOsmoLinked(b)
            if la != lb { return la && !lb }
            return a.name < b.name
        }
    }

    /// 활성 Wi‑Fi IPv4 하나만. NIC 순환 없음.
    private func refreshIp() {
        currentIp = PhoneCamLocalAddress.preferred()
        ipIndex = 0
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

/// Canvas로 자기 프레임 안에만 3×3 점선 격자(Shape+stroke 바운드 유출 방지).
private struct PreviewRuleGrid: View {
    var body: some View {
        Canvas { context, size in
            guard size.width > 1, size.height > 1 else { return }
            var path = Path()
            let xs: [CGFloat] = [size.width / 3, 2 * size.width / 3]
            let ys: [CGFloat] = [size.height / 3, 2 * size.height / 3]
            for x in xs {
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
            }
            for y in ys {
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(
                path,
                with: .color(Color.white.opacity(0.45)),
                style: StrokeStyle(lineWidth: 1, dash: [5, 5])
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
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
