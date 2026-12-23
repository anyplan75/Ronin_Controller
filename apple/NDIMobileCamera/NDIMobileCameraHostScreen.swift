import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if os(iOS)
import AVFoundation
#endif

/// NDI Mobile Camera — 플랫 다크 팔레트.
/// 가로: 미리보기 전체화면(자르지 않음) + 위·옆 투명 오버레이(정보·버튼)
/// 세로: 헤더 → 미리보기 → 하단 카드·버튼
struct NDIMobileCameraHostScreen: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var session = PhoneCamSession()
    @StateObject private var lanProbe = PhoneCamLocalNetworkProbe()
    @StateObject private var audioMeter = PhoneCamAudioMeter()
    @StateObject private var intercom = PhoneCamIntercomSession()
    @State private var intercomDraft = PhoneCamIntercomStore.load()
    @State private var intercomPaste = ""
    @State private var showMore = false
    @State private var showOsmo = false
    @State private var showTrackTune = false
    /// 수동 기종(4/5/6/7)은 칩을 눌렀을 때만.
    @State private var showModelPick = false
    @State private var confirmCalibrate = false
    @State private var calibNote = ""
    @State private var ipIndex = 0
    @State private var currentIp = PhoneCamLocalAddress.preferred()
    @State private var showGrid = true
    /// Osmo 장착·BLE 뒤 캡처 사망 감시(OM4/6/7 공통).
    @State private var previewWatchdog: Timer?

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
            .onChange(of: landscape) { _ in
                session.ndi.refreshPreviewOrientationForDevice()
            }
            #if os(iOS)
            .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
                // 가로↔가로(좌·우)는 landscape bool이 안 바뀌어 Geometry만으로는 놓침.
                let o = UIDevice.current.orientation
                guard o.isPortrait || o.isLandscape else { return }
                session.ndi.refreshPreviewOrientationForDevice()
            }
            #endif
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showMore, onDismiss: {
            intercomDraft = intercom.settings
        }) { moreSheet }
        .onChange(of: showMore) { open in
            if open { intercomDraft = intercom.settings }
        }
        .onChange(of: intercom.settings.display) { display in
            intercomDraft.display = display
        }
        .sheet(isPresented: $showOsmo, onDismiss: {
            // Osmo 시트·짐벌 장착 후 프리뷰 복구(OM4/6/7 공통).
            session.ndi.refreshPreviewOrientationForDevice()
            session.ndi.kickSendIfStalled()
            ensureSendAlwaysOn()
        }) { osmoSheet }
        .sheet(isPresented: $showTrackTune) { trackTuneSheet }
        .onAppear {
            #if os(iOS)
            UIDevice.current.beginGeneratingDeviceOrientationNotifications()
            #endif
            PhoneCamMediaPermissions.requestEarlyIfNeeded()
            refreshIp()
            lanProbe.probe()
            session.ndi.setSendPortrait(false)
            session.ndi.refreshPreviewOrientationForDevice()
            ensureSendAlwaysOn()
            startPreviewWatchdog()
            intercom.surface = .camera
            intercom.startIfNeeded()
        }
        .onChange(of: scenePhase) { phase in
            // 백그라운드 복귀 시 송출 재개 — 목록에서 아이폰 사라짐 방지.
            if phase == .active {
                session.ndi.refreshPreviewOrientationForDevice()
                ensureSendAlwaysOn()
                session.ndi.kickSendIfStalled()
            }
        }
        .onChange(of: session.ndi.sending) { sending in
            // 송출은 항상 ON. 끊기면 짧게 쉬고 재시작(REC와 무관 · 권한거부 루프 완화).
            if !sending {
                audioMeter.stop()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    ensureSendAlwaysOn()
                }
            }
        }
        .onChange(of: session.ble.handshakeDone) { done in
            guard done else { return }
            session.ndi.ensureCaptureRunning()
            session.ndi.kickSendIfStalled()
        }
        .onDisappear {
            #if os(iOS)
            UIDevice.current.endGeneratingDeviceOrientationNotifications()
            #endif
            previewWatchdog?.invalidate()
            previewWatchdog = nil
            lanProbe.stop()
            audioMeter.stop()
            intercom.stop()
        }
    }

    // MARK: Portrait — 목업: 헤더 바로 아래 미리보기 · 카드·3버튼·중지+설정

    private func portraitBody(safe: EdgeInsets) -> some View {
        VStack(spacing: 0) {
            portraitHeader
                .padding(.horizontal, 14)
                .padding(.top, max(safe.top, 8))
                .padding(.bottom, 10)

            // 남는 세로 공간 채움. 영상=원비율 채움(scaledToFill·늘어남 금지).
            previewPane(
                fill: true,
                imageFill: true,
                showHud: false,
                showSettingsGear: false,
                safeTop: 0
            )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)

            // 미리보기 우선 — 버튼 높이↓ · IP/Osmo만 · 자주 안 쓰는 절전은 설정으로.
            VStack(spacing: 6) {
                statusCards
                HStack(spacing: 8) {
                    iconTile(
                        title: session.ndi.sendPortrait ? "세로" : "가로",
                        systemImage: session.ndi.sendPortrait ? "iphone" : "iphone.landscape",
                        active: true,
                        compact: true
                    ) { toggleSendOrientation() }
                    iconTile(title: "스틸", systemImage: "camera.aperture", active: false, compact: true) {
                        session.ndi.captureStillToPhotos(playSound: PhoneCamProto.shutterSoundEnabled)
                    }
                    iconTile(title: "설정", systemImage: "gearshape.fill", active: false, compact: true) {
                        showMore = true
                    }
                }
                .frame(height: 56)
                stopButton
                    .frame(height: 44)
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, max(safe.bottom, 8))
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
        // 가로: 왼쪽 IP/Osmo · 중앙 REC+PHOTO 가로붙여 중앙 · 오른쪽 송출+설정 가로붙여 우측.
        let leftW = min(200, max(140, width * 0.26))
        // 준: 가로 버튼 ~30% 키움(52→68).
        let sq: CGFloat = 68
        return ZStack {
            previewPane(
                fill: true,
                imageFill: true,
                showHud: true,
                showSettingsGear: false,
                safeTop: max(safe.top, 8)
            )
            .frame(width: width, height: height)

            VStack(spacing: 0) {
                Spacer(minLength: 0)
                HStack(alignment: .bottom, spacing: 8) {
                    VStack(alignment: .leading, spacing: 0) {
                        landscapeFloatingStatus
                    }
                    .frame(width: leftW, alignment: .leading)
                    .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    Spacer(minLength: 4)

                    // REC · PHOTO — 둥근 정사각, 가로로 붙여 중앙.
                    HStack(spacing: 6) {
                        landscapeSquareTile(
                            title: session.ndi.recording ? "STOP" : "REC",
                            systemImage: session.ndi.recording ? "stop.fill" : "record.circle",
                            bg: session.ndi.recording ? red : blue,
                            side: sq
                        ) {
                            ensureSendAlwaysOn()
                            session.ndi.toggleLocalRecording()
                            if session.ndi.recording {
                                audioMeter.start(requestIfNeeded: true)
                            }
                        }
                        landscapeSquareTile(
                            title: "PHOTO",
                            systemImage: "camera.aperture",
                            bg: tile,
                            side: sq
                        ) {
                            session.ndi.captureStillToPhotos(playSound: PhoneCamProto.shutterSoundEnabled)
                        }
                    }

                    Spacer(minLength: 4)

                    // 가로/세로송출 · 설정 — 둥근 정사각, 가로로 붙여 오른쪽.
                    HStack(spacing: 6) {
                        landscapeSquareTile(
                            title: session.ndi.sendPortrait ? "세로" : "가로",
                            systemImage: session.ndi.sendPortrait ? "iphone" : "iphone.landscape",
                            bg: blue,
                            side: sq
                        ) { toggleSendOrientation() }
                        landscapeSquareTile(
                            title: "설정",
                            systemImage: "gearshape.fill",
                            bg: tile,
                            side: sq
                        ) { showMore = true }
                    }
                }
                .padding(.leading, max(safe.leading, 8))
                .padding(.trailing, max(safe.trailing, 8))
                .padding(.bottom, max(safe.bottom, 6))
            }
        }
        .frame(width: width, height: height)
        .background(Color.black)
    }

    /// 송출 가로↔세로 + Osmo 클램프도 같은 방향으로.
    private func toggleSendOrientation() {
        session.ndi.toggleSendOrientation()
        session.ble.setPhonePortrait(session.ndi.sendPortrait)
    }

    /// 가로 하단용 둥근 정사각(아이콘+라벨). Galaxy와 동일 규격.
    private func landscapeSquareTile(
        title: String,
        systemImage: String,
        bg: Color,
        side: CGFloat,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 18, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(bg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    /// 가로 왼쪽 플로팅 IP/Osmo — 넓게·세로 나열·글자 전체 표시.
    private var landscapeFloatingStatus: some View {
        VStack(alignment: .leading, spacing: 0) {
            landscapeStatusBlock(
                title: "IP",
                value: currentIp.isEmpty ? "—" : currentIp,
                dot: green,
                actionTitle: "",
                actionImage: "arrow.clockwise"
            ) { refreshIp() }
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
            landscapeStatusBlock(
                title: "Osmo",
                value: osmoStatusLine,
                dot: session.ble.isDriveReady ? blue : muted,
                actionTitle: session.ble.isDriveReady ? "기종" : "검색",
                actionImage: "antenna.radiowaves.left.and.right"
            ) { showOsmo = true }
        }
    }

    private func landscapeStatusBlock(
        title: String,
        value: String,
        dot: Color,
        actionTitle: String,
        actionImage: String,
        onTap: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(muted)
                Spacer(minLength: 0)
                Button(action: onTap) {
                    HStack(spacing: 3) {
                        Image(systemName: actionImage).font(.system(size: 11, weight: .semibold))
                        if !actionTitle.isEmpty {
                            Text(actionTitle).font(.system(size: 12, weight: .semibold))
                        }
                    }
                    .foregroundStyle(ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(panel, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            HStack(alignment: .top, spacing: 6) {
                Circle().fill(dot).frame(width: 7, height: 7).padding(.top, 4)
                Text(value)
                    .font(.system(size: 15, weight: .semibold).monospacedDigit())
                    .foregroundStyle(ink)
                    .lineLimit(4)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    // MARK: Viewfinder + HUD (목업)

    /// 미리보기 패널. fill=레이아웃 채움 · imageFill=영상 scaledToFill(격자 맞춤).
    private func previewPane(
        fill: Bool,
        imageFill: Bool = false,
        showHud: Bool,
        showSettingsGear: Bool,
        safeTop: CGFloat
    ) -> some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                #if os(iOS)
                if let capture = session.ndi.captureSession {
                    // 로컬 라이브뷰 = 시스템 카메라 미리보기 레이어(방향은 AVFoundation이 화면 기준으로 맞춤).
                    // UIViewRepresentable이 ZStack 위 터치를 가로채던 문제(준 TF80: 박스·움직임 없음) → 히트 끔.
                    PhoneCamCapturePreview(
                        session: capture,
                        fill: imageFill,
                        interfaceAngle: session.ndi.interfaceAngle,
                        onPreviewAngle: { angle in
                            session.ndi.notePreviewRotationAngle(angle)
                        }
                    )
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .allowsHitTesting(false)
                } else {
                    Text(session.ndi.sending ? "송출 준비…" : "미리보기 대기")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .allowsHitTesting(false)
                }
                #else
                Text("미리보기는 iOS만")
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .allowsHitTesting(false)
                #endif
                if showGrid {
                    PreviewRuleGrid()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .allowsHitTesting(false)
                }
                SubjectTrackOverlay(
                    output: session.subjectTracker.output,
                    settings: session.subjectTracker.settings,
                    showDeadzone: session.subjectTracker.showDeadzoneGuide,
                    showDebug: session.subjectTracker.showDebugOverlay,
                    // 세로: LIVE 헤더 아래. 가로: LIVE와 겹침 → 우상단(준 TF90).
                    debugTop: safeTop + (showHud ? 62 : 12),
                    landscape: geo.size.width > geo.size.height,
                    bleName: session.ble.linkedName.isEmpty ? "—" : session.ble.linkedName,
                    model: session.ble.linkedKind.title,
                    speedTierLabel: "—",
                    modelMul: OsmoModelGain.trackMultiplier(for: session.ble.linkedKind),
                    frameAspect: session.subjectTracker.visionFrameAspect
                )
                .frame(width: geo.size.width, height: geo.size.height)
                .allowsHitTesting(false)
                // 추적 ON 탭 레이어. highPriority로 드래그 유실 줄임(준 TF85: 탭→LOCKED 실패).
                if session.subjectTracking {
                    Color.clear
                        .contentShape(Rectangle())
                        .highPriorityGesture(
                            DragGesture(minimumDistance: 0)
                                .onEnded { value in
                                    let content = fillContentRect(
                                        view: geo.size,
                                        imageAspect: session.subjectTracker.visionFrameAspect
                                    )
                                    let p = CGPoint(
                                        x: min(1, max(0, (value.location.x - content.minX) / max(content.width, 1))),
                                        y: min(1, max(0, (value.location.y - content.minY) / max(content.height, 1)))
                                    )
                                    session.subjectTrackTap(at: p)
                                }
                        )
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .overlay(alignment: .trailing) {
                AudioMeterBars(left: audioMeter.left, right: audioMeter.right, green: green, red: red)
                    .frame(width: 16, height: min(120, geo.size.height * 0.35))
                    .padding(.trailing, 10)
                    .allowsHitTesting(false)
            }
            // 가로: IP(좌)·송출/설정(우하)와 겹치지 않게 우하단·바 위(준 TF88·TF90).
            .overlay(alignment: geo.size.width > geo.size.height ? .bottomTrailing : .bottomLeading) {
                HStack(spacing: 8) {
                    trackToggleChip
                    Button { showTrackTune = true } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(ink)
                            .frame(width: 40, height: 40)
                            .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("추적 튜닝")
                    modelKindChip
                }
                .padding(.horizontal, 12)
                // 가로: 하단 타일(68) + 여유. 세로는 기존.
                .padding(.bottom, showHud && geo.size.width > geo.size.height ? 96 : 14)
                .padding(.trailing, geo.size.width > geo.size.height ? 10 : 0)
            }
            .overlay(alignment: .top) {
                if showHud {
                    HStack(alignment: .top, spacing: 10) {
                        hudBadge
                        Spacer(minLength: 0).allowsHitTesting(false)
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
                }
            }
            // 지시·탈리는 미리보기 위 플로팅. 조작 버튼·미리보기를 가리거나 자르지 않음.
            .overlay(alignment: .top) {
                PhoneCamIntercomOverlay(
                    intercom: intercom,
                    topPad: safeTop + (showHud ? 62 : 10)
                )
            }
            .phoneCamIntercomTallyBorder(
                intercom.tally,
                enabled: intercom.settings.enabled && intercom.showsOnThisSurface && intercom.joined
            )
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
        // IP·Osmo만 유지. 진단 덤프는 설정/Osmo 시트로(메인 미리보기 우선).
        VStack(spacing: 0) {
            statusRow(
                title: "IP",
                value: currentIp,
                dot: green,
                actionTitle: "",
                actionImage: "arrow.clockwise"
            ) { refreshIp() }
            Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)
            statusRow(
                title: "Osmo",
                value: osmoStatusLine,
                dot: session.ble.isDriveReady ? blue : muted,
                actionTitle: session.ble.isDriveReady ? "기종" : "검색",
                actionImage: "antenna.radiowaves.left.and.right"
            ) {
                showOsmo = true
            }
        }
        .background(tile, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func statusRow(
        title: String,
        value: String,
        dot: Color,
        actionTitle: String,
        actionImage: String,
        onTap: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 10, weight: .semibold)).foregroundStyle(muted)
                HStack(spacing: 5) {
                    Circle().fill(dot).frame(width: 6, height: 6)
                    Text(value)
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(ink)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Button(action: onTap) {
                HStack(spacing: 3) {
                    Image(systemName: actionImage).font(.system(size: 10, weight: .semibold))
                    if !actionTitle.isEmpty {
                        Text(actionTitle).font(.system(size: 11, weight: .semibold))
                    }
                }
                .foregroundStyle(ink)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(panel, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    private func iconTile(
        title: String,
        systemImage: String,
        active: Bool,
        compact: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: compact ? 4 : 8) {
                Image(systemName: systemImage)
                    .font(compact ? .body : .title3)
                Text(title)
                    .font(.system(size: compact ? 10 : 12, weight: .semibold))
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                active ? blue : tile,
                in: RoundedRectangle(cornerRadius: compact ? 10 : 14, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    /// REC/STOP = 앨범 저장만. NDI 송출은 항상 ON(끄면 Control 목록에서 사라짐).
    private var stopButton: some View {
        Button {
            ensureSendAlwaysOn()
            session.ndi.toggleLocalRecording()
            if session.ndi.recording {
                audioMeter.start(requestIfNeeded: true)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: session.ndi.recording ? "stop.fill" : "record.circle")
                Text(session.ndi.recording ? "STOP" : "REC")
                    .font(.system(size: 15, weight: .bold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                session.ndi.recording ? red : blue,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    private func ensureSendAlwaysOn() {
        if !session.hostMode {
            session.startHostMode(scanBle: false)
        }
        if !session.ndi.sending {
            session.ndi.startSending()
        } else {
            session.ndi.kickSendIfStalled()
        }
    }

    private func startPreviewWatchdog() {
        previewWatchdog?.invalidate()
        previewWatchdog = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { _ in
            Task { @MainActor in
                session.ndi.refreshPreviewOrientationForDevice()
                session.ndi.kickSendIfStalled()
                if !session.ndi.sending {
                    ensureSendAlwaysOn()
                }
            }
        }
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
                Section("스마트인터컴") {
                    Toggle("연동 켜기", isOn: $intercomDraft.enabled)
                    Text("각자 이름·전화번호·비밀번호로 로그인합니다. 처음이면 계정이 만들어집니다. 역할·채널은 선택.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    TextField("이름", text: $intercomDraft.nickname)
                    TextField("전화번호", text: $intercomDraft.phone)
                        #if os(iOS)
                        .keyboardType(.phonePad)
                        #endif
                    SecureField("비밀번호", text: $intercomDraft.password)
                    if !intercom.overlapRooms.isEmpty {
                        Picker("열린 방", selection: $intercomDraft.roomId) {
                            Text("고르세요").tag("")
                            ForEach(Array(intercom.overlapRooms.enumerated()), id: \.element) { index, room in
                                Text("방 \(index + 1)").tag(room)
                            }
                        }
                    }
                    Picker("역할 그룹", selection: $intercomDraft.role) {
                        ForEach(PhoneCamIntercomStore.roleChoices, id: \.id) { item in
                            Text(item.label).tag(item.id)
                        }
                    }
                    Picker("채널", selection: $intercomDraft.channel) {
                        ForEach(PhoneCamIntercomStore.channelChoices, id: \.id) { item in
                            Text(item.label).tag(item.id)
                        }
                    }
                    Picker("지시 표시", selection: $intercomDraft.display) {
                        ForEach(PhoneCamIntercomStore.displayChoices, id: \.id) { item in
                            Text(item.label).tag(item.id)
                        }
                    }
                    Text("컨트롤만: 카메라 화면에는 안 띄움. 카메라에도: 카메라에도 탈리와 지시가 같이 보임. 같은 인터컴 방이면 다른 앱 설정도 같이 바뀝니다.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    TextField("연결 링크 붙여넣기", text: $intercomPaste)
                    Button("연결 링크 적용") {
                        let parsed = PhoneCamIntercomInviteLink.parse(intercomPaste)
                        if let url = parsed.signalingURL, !url.isEmpty {
                            intercomDraft.signalingUrl = url
                            PhoneCamIntercomStore.persistSignalingURL(url)
                        }
                    }
                    if PhoneCamIntercomStore.defaultSignalingUrl().isEmpty
                        && intercomDraft.signalingUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("연결 설정이 없습니다. 앱을 다시 설치해 주세요.")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                    if !intercom.status.isEmpty {
                        Text(intercom.status)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Button("저장·입장") {
                        intercom.applySettings(intercomDraft)
                    }
                    Button("연결 끊기") {
                        intercomDraft.enabled = false
                        intercom.applySettings(intercomDraft)
                    }
                }
                Section("피사체 추적") {
                    Toggle("추적 ON", isOn: Binding(
                        get: { session.subjectTracking },
                        set: { session.setSubjectTracking($0) }
                    ))
                    Toggle("데드존 가이드", isOn: Binding(
                        get: { session.subjectTracker.showDeadzoneGuide },
                        set: { session.subjectTracker.showDeadzoneGuide = $0 }
                    ))
                    Toggle("디버그(Yaw/Pitch)", isOn: Binding(
                        get: { session.subjectTracker.showDebugOverlay },
                        set: { session.subjectTracker.showDebugOverlay = $0 }
                    ))
                    Button("튜닝…") { showTrackTune = true }
                }
                Section("저장 품질") {
                    Toggle("편집용 최고품질(기본)", isOn: Binding(
                        get: { session.ndi.editQuality },
                        set: { session.ndi.editQuality = $0 }
                    ))
                    Toggle("ProRes급(HEVC 고비트)", isOn: Binding(
                        get: { session.ndi.proResLike },
                        set: { session.ndi.proResLike = $0 }
                    ))
                    Text("스틸·로컬 저장 기본=최고품질. ProRes급은 설정에서만.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Section("소리") {
                    Toggle("셔터음", isOn: Binding(
                        get: { PhoneCamProto.shutterSoundEnabled },
                        set: { PhoneCamProto.shutterSoundEnabled = $0 }
                    ))
                    Text("끄면 이 폰에서 스틸 찍을 때 무음. 조용한 행사에 사용. Control도 설정에서 끌 수 있습니다.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Section("화면") {
                    Toggle("화면 절전", isOn: Binding(
                        get: { session.wake.blackout },
                        set: { on in
                            session.setBlackout(on)
                            session.wake.setBlackout(on)
                        }
                    ))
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

    /// 현재 기종 하나만. 탭하면 4/5/6/7 수동 선택(검색·페어링 없음).
    private var modelKindChip: some View {
        HStack(spacing: 4) {
            Button {
                showModelPick.toggle()
            } label: {
                Text(currentModelChipTitle)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("현재 기종 \(currentModelChipTitle)")
            if showModelPick {
                ForEach([OsmoMobileKind.om4, .om5, .om6, .om7], id: \.self) { kind in
                    Button {
                        session.ble.forceKind(kind)
                        showModelPick = false
                    } label: {
                        Text(kind.title)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 6)
                            .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var currentModelChipTitle: String {
        switch session.ble.linkedKind {
        case .om4, .om5, .om6, .om7: return session.ble.linkedKind.title
        default: return "기종"
        }
    }

    private var trackToggleChip: some View {
        Button {
            session.toggleSubjectTracking()
        } label: {
            let locked = session.subjectTracker.isStickArmed
            Text(locked ? "잠금" : (session.subjectTracking ? "추적 ON" : "추적"))
                .font(.caption.weight(.bold))
                .foregroundStyle(session.subjectTracking ? Color.white : ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    locked ? Color(hex: 0x22C55E)
                        : (session.subjectTracking ? Color.orange.opacity(0.9) : Color.black.opacity(0.45)),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
        }
        .buttonStyle(.plain)
    }

    private var trackTuneSheet: some View {
        NavigationStack {
            Form {
                Section("추적 영역") {
                    Picker("영역", selection: Binding(
                        get: { session.subjectTracker.settings.region },
                        set: { session.subjectTracker.applyRegion($0) }
                    )) {
                        ForEach(SubjectTrackRegion.allCases, id: \.self) { r in
                            Text(r.titleKo).tag(r)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text("추적 ON 후 화면을 탭하면 박스가 잠깁니다. 영역을 바꾸면 가운데에 미리보기가 나옵니다.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Section("게인") {
                    Slider(value: Binding(
                        get: { Double(session.subjectTracker.settings.pGain) },
                        set: { session.subjectTracker.settings.pGain = Float($0) }
                    ), in: 0.4...3.0, step: 0.05) {
                        Text("P \(String(format: "%.2f", session.subjectTracker.settings.pGain))")
                    }
                    Slider(value: Binding(
                        get: { Double(session.subjectTracker.settings.deadzone) * 100 },
                        set: { session.subjectTracker.settings.deadzone = Float($0) / 100 }
                    ), in: 2...20, step: 1) {
                        Text("데드존 \(Int((session.subjectTracker.settings.deadzone * 100).rounded()))%")
                    }
                    Slider(value: Binding(
                        get: { Double(session.subjectTracker.settings.maxSpeed) },
                        set: { session.subjectTracker.settings.maxSpeed = Float($0) }
                    ), in: 0.15...1.0, step: 0.05) {
                        Text("최대 속도 \(String(format: "%.2f", session.subjectTracker.settings.maxSpeed))")
                    }
                }
                Section("축") {
                    Toggle("Invert X", isOn: Binding(
                        get: { session.subjectTracker.settings.invertX },
                        set: { session.subjectTracker.settings.invertX = $0 }
                    ))
                    Toggle("Invert Y", isOn: Binding(
                        get: { session.subjectTracker.settings.invertY },
                        set: { session.subjectTracker.settings.invertY = $0 }
                    ))
                }
            }
            .navigationTitle("추적 튜닝")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { showTrackTune = false }
                }
            }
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
                if session.ble.isDriveReady {
                    Section {
                        HStack {
                            Button("◀ 수평") {
                                session.ble.adjustRoll(step: -1)
                                calibNote = "수평 조정 ◀ 보냄"
                            }
                            .frame(maxWidth: .infinity)
                            Divider()
                            Button("수평 ▶") {
                                session.ble.adjustRoll(step: 1)
                                calibNote = "수평 조정 ▶ 보냄"
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderless)
                        Button("자동 캘리브레이션") { confirmCalibrate = true }
                            .disabled(session.ble.calibration?.running == true)
                        if let c = session.ble.calibration {
                            Text(c.text)
                                .font(.body.weight(.semibold).monospacedDigit())
                                .foregroundStyle(c.state == 0 ? green : (c.running ? blue : .orange))
                        } else {
                            Text(calibNote.isEmpty ? "수평 조정은 누를 때마다 한 칸" : calibNote)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("캘리브레이션")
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
            .alert("자동 캘리브레이션", isPresented: $confirmCalibrate) {
                Button("시작") { session.ble.autoCalibrate() }
                Button("취소", role: .cancel) {}
            } message: {
                Text("Osmo를 평평한 곳에 내려놓았나요? 끝날 때까지 손대지 마세요.")
            }
            .navigationTitle("Osmo")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { showOsmo = false }
                }
            }
            #if os(iOS)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            #endif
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
/// 바운딩 박스(잠금 초록 / 탐색 주황) + 선택 데드존 + 진단 오버레이.
private struct SubjectTrackOverlay: View {
    let output: SubjectTrackOutput
    let settings: SubjectTrackingSettings
    let showDeadzone: Bool
    let showDebug: Bool
    /// 세로: LIVE·해상도 헤더 아래(포인트).
    var debugTop: CGFloat = 72
    /// 가로: LIVE(좌상)와 디버그가 겹치지 않게 우상단.
    var landscape: Bool = false
    var bleName: String = "—"
    var model: String = "?"
    var speedTierLabel: String = "—"
    var modelMul: Float = 1
    /// 세운 추적 영상 가로/세로. 미리보기 FILL 칸에 박스를 맞춤.
    var frameAspect: CGFloat = 16.0 / 9.0

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                let content = fillContentRect(view: geo.size, imageAspect: frameAspect)
                if showDeadzone, output.phase != .idle {
                    let dz = CGFloat(settings.deadzone)
                    Rectangle()
                        .stroke(Color.white.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .frame(width: content.width * dz * 2, height: content.height * dz * 2)
                        .position(x: content.midX, y: content.midY)
                }
                if let t = output.target {
                    let r = CGRect(
                        x: content.minX + t.rect.origin.x * content.width,
                        y: content.minY + t.rect.origin.y * content.height,
                        width: t.rect.width * content.width,
                        height: t.rect.height * content.height
                    )
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(t.locked ? Color(hex: 0x22C55E) : Color.orange, lineWidth: 2)
                        .frame(width: max(8, r.width), height: max(8, r.height))
                        .position(x: r.midX, y: r.midY)
                }
                // STOPPING 글자는 화면에 그리지 않음. 정지 동작은 그대로.
                if showDebug, output.phase != .idle, output.phase != .stopping {
                    let mul = output.modelMul != 1 ? output.modelMul : modelMul
                    VStack(alignment: .leading, spacing: 2) {
                        Text(output.phase.rawValue.uppercased())
                        Text("BLE \(bleName) · \(model)")
                        Text(String(format: "단 %@ · 배율 %.2f", speedTierLabel, mul))
                        Text(String(format: "중심 %.2f/%.2f", output.centerX, output.centerY))
                        Text(String(format: "dX %.3f dY %.3f", output.errX, output.errY))
                        Text(String(format: "yaw %.2f pitch %.2f", output.yaw, output.pitch))
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(8)
                    .background(Color.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: landscape ? .topTrailing : .topLeading)
                    .padding(.leading, landscape ? 0 : 12)
                    .padding(.trailing, landscape ? 12 : 0)
                    .padding(.top, landscape ? max(10, debugTop - 40) : debugTop)
                }
            }
        }
    }
}

/// 미리보기 resizeAspectFill과 같이, 영상이 뷰를 채우는 칸. 잘린 쪽은 음수 원점. 박스는 이 칸 기준.
private func fillContentRect(view: CGSize, imageAspect: CGFloat) -> CGRect {
    let vw = max(view.width, 1)
    let vh = max(view.height, 1)
    let aspect = max(imageAspect, 0.01)
    let viewAspect = vw / vh
    let drawW: CGFloat
    let drawH: CGFloat
    if viewAspect > aspect {
        // 뷰가 더 넓음 → 가로를 채우고 위아래가 잘림
        drawW = vw
        drawH = vw / aspect
    } else {
        // 뷰가 더 김 → 세로를 채우고 좌우가 잘림
        drawH = vh
        drawW = vh * aspect
    }
    return CGRect(x: (vw - drawW) * 0.5, y: (vh - drawH) * 0.5, width: drawW, height: drawH)
}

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

#if os(iOS)
/// 로컬 라이브뷰: `AVCaptureVideoPreviewLayer`. 세로·가로·반대 가로 모두 눈에 보이는 장면 그대로.
/// iOS 17+는 RotationCoordinator가 화면 기준 각도를 줌. 그 전은 화면 방향 → 각도 표.
struct PhoneCamCapturePreview: UIViewRepresentable {
    let session: AVCaptureSession
    let fill: Bool
    /// 값이 바뀌면 updateUIView가 불려 각도를 다시 맞춤(가로↔반대 가로는 크기 변화가 없음).
    let interfaceAngle: CGFloat
    /// 미리보기 레이어가 적용한 각도. 추적 버퍼가 같은 기준을 쓰게 알림. 레이어 회전 식은 그대로.
    var onPreviewAngle: ((CGFloat) -> Void)? = nil

    func makeUIView(context: Context) -> Container {
        let c = Container()
        c.backgroundColor = .black
        PreviewView.shared.onPreviewAngle = onPreviewAngle
        c.adopt(session: session, fill: fill)
        return c
    }

    func updateUIView(_ c: Container, context: Context) {
        PreviewView.shared.onPreviewAngle = onPreviewAngle
        c.adopt(session: session, fill: fill)
    }

    /// 세로·가로 레이아웃이 서로 다른 뷰 트리라 회전마다 컨테이너가 새로 생김.
    /// 미리보기 레이어를 새로 만들면 세션 그래프가 재구성되어 멈춤·검정이 남 →
    /// 레이어(PreviewView)는 하나만 두고 가장 최근 컨테이너로 옮겨 붙임.
    final class Container: UIView {
        private static var latestId = 0
        private let id: Int

        override init(frame: CGRect) {
            Container.latestId += 1
            id = Container.latestId
            super.init(frame: frame)
            clipsToBounds = true
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

        func adopt(session: AVCaptureSession, fill: Bool) {
            let v = PreviewView.shared
            v.attach(session)
            v.setFill(fill)
            guard id == Container.latestId else { return }
            if v.superview !== self {
                v.frame = bounds
                v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                addSubview(v)
            }
            v.applyRotation()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, id == Container.latestId else { return }
            let v = PreviewView.shared
            if v.superview !== self {
                v.frame = bounds
                v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                addSubview(v)
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let v = PreviewView.shared
            if v.superview === self, v.frame != bounds { v.frame = bounds }
        }
    }

    final class PreviewView: UIView {
        static let shared: PreviewView = {
            let v = PreviewView()
            v.backgroundColor = .black
            return v
        }()

        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        private var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        private var rotationCoordinator: AnyObject?
        private var rotationObservation: NSKeyValueObservation?
        var onPreviewAngle: ((CGFloat) -> Void)?

        func attach(_ session: AVCaptureSession) {
            guard previewLayer.session !== session else { return }
            previewLayer.session = session
            rotationCoordinator = nil
            rotationObservation = nil
            setNeedsLayout()
        }

        func setFill(_ fill: Bool) {
            let g: AVLayerVideoGravity = fill ? .resizeAspectFill : .resizeAspect
            if previewLayer.videoGravity != g { previewLayer.videoGravity = g }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            applyRotation()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            applyRotation()
        }

        func applyRotation() {
            guard let conn = previewLayer.connection else { return }
            if #available(iOS 17.0, *) {
                if rotationCoordinator == nil, window != nil, let device = captureDevice() {
                    let rc = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
                    rotationCoordinator = rc
                    rotationObservation = rc.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) { [weak self] rc, _ in
                        let angle = rc.videoRotationAngleForHorizonLevelPreview
                        DispatchQueue.main.async {
                            guard let self else { return }
                            self.setAngle(angle, on: self.previewLayer.connection)
                            self.onPreviewAngle?(angle)
                        }
                    }
                }
                if let rc = rotationCoordinator as? AVCaptureDevice.RotationCoordinator {
                    let angle = rc.videoRotationAngleForHorizonLevelPreview
                    setAngle(angle, on: conn)
                    onPreviewAngle?(angle)
                    return
                }
            }
            let fallback = Self.angle(for: window?.windowScene?.interfaceOrientation)
            setAngle(fallback, on: conn)
            onPreviewAngle?(fallback)
        }

        private func captureDevice() -> AVCaptureDevice? {
            previewLayer.session?.inputs
                .compactMap { ($0 as? AVCaptureDeviceInput)?.device }
                .first { $0.hasMediaType(.video) }
        }

        private func setAngle(_ angle: CGFloat, on conn: AVCaptureConnection?) {
            guard let conn else { return }
            if #available(iOS 17.0, *) {
                if conn.isVideoRotationAngleSupported(angle), abs(conn.videoRotationAngle - angle) > 0.5 {
                    conn.videoRotationAngle = angle
                }
                return
            }
            if conn.isVideoOrientationSupported {
                conn.videoOrientation = Self.orientation(forAngle: angle)
            }
        }

        private static func angle(for o: UIInterfaceOrientation?) -> CGFloat {
            switch o {
            case .landscapeRight: return 0
            case .landscapeLeft: return 180
            case .portraitUpsideDown: return 270
            default: return 90
            }
        }

        private static func orientation(forAngle angle: CGFloat) -> AVCaptureVideoOrientation {
            switch Int(angle.rounded()) {
            case 0: return .landscapeRight
            case 180: return .landscapeLeft
            case 270: return .portraitUpsideDown
            default: return .portrait
            }
        }
    }
}
#endif
