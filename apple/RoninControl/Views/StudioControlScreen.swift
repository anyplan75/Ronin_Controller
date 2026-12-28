import AVKit
import SwiftUI

/// 맥, 아이패드, 아이폰이 같이 여는 스튜디오 화면입니다. 위 제목·운송, 왼쪽 탭·기기(설정 작게), 가운데 평면도, 오른쪽 Music Bank, 아래는 탭별 미리보기 또는 조종판입니다.
struct StudioControlScreen: View {
    @EnvironmentObject private var studio: Studio
    @EnvironmentObject private var link: BoardSocket
    /// 앱이 넣는 것은 C3SocketBag 입니다. 예전 C3JobSocket EnvironmentObject는 없어 기동이 바로 죽었습니다.
    @EnvironmentObject private var c3Bag: C3SocketBag
    @State private var pick: DeskPick = .olimex
    @State private var sideTab: StudioSideTab = .ronin
    @State private var askC3Job = false
    @State private var fov = "와이드"
    @State private var yaw = 0.0
    @State private var pitch = 0.0
    /// 요(롤 모터). 팬(좌우)과 다른 축입니다.
    @State private var rollYaw = 0.0
    /// 로닌마다 마지막 각도와 그 각도를 아는지를 기억합니다. 위 세 값은 고른 로닌의 화면용 사본입니다.
    @State private var roninAngles: [UUID: RoninAngleKeeper] = [:]
    /// 로닌마다 보드가 잰 각도를 쓸지와 0 점 보정값입니다. 이 기기에 저장합니다.
    @State private var roninTrusts: [UUID: RoninAngleTrust] = [:]
    /// 패드가 실제로 움직이고 있는 로닌. 각도를 확인하느라 기다리는 동안은 비어 있습니다.
    @State private var roninDriving: UUID?
    @State private var roninWatch: [UUID: Task<Void, Never>] = [:]
    /// 정지를 누른 횟수. 홈을 보내는 도중에 정지를 누르면 남은 홈 명령을 보내지 않습니다.
    @State private var roninStopCount = 0
    /// 키: "보드UUID-칸index" — 울란지마다 밝기·색온도를 따로 둡니다.
    @State private var lightLevel: [String: Double] = [:]
    @State private var lightKelvin: [String: Double] = [:]
    @State private var lightOnByKey: [String: Bool] = [:]
    /// 카메라 자리입니다. x는 좌우 미터, y는 무대에서 객석 쪽 깊이 미터입니다.
    @State private var cameraMeters: [String: CGPoint] = [:]
    /// 울란지 대별 무대 자리(키: "보드UUID-칸index"). 보드 한 덩어리로 묶지 않습니다.
    @State private var lightMeters: [String: CGPoint] = [:]
    @State private var showJoin = false
    @State private var showPtz = false
    @State private var ptzHost = "192.168.10.203"
    @State private var ptzName = "PTZ"
    @State private var ptzOnvif = "2000"
    @State private var ptzVisca = "1259"
    @State private var ptzMac = "E4:77:D4:07:0A:5A"
    @State private var ptzUser = ""
    @State private var ptzPassword = ""
    @State private var ptzFound: [Onvif.Found] = []
    @State private var ptzSearching = false
    @State private var ptzPose: [UUID: PtzPose] = [:]
    @State private var ptzOnline: Set<UUID> = []
    @State private var ptzDrive: Task<Void, Never>?
    @State private var ptzSent = Date.distantPast
    /// 로닌 rate 전용 스로틀(PTZ ptzSent 와 분리 — 서로 잡아먹지 않음).
    @State private var roninRateSent = Date.distantPast
    /// soft/hard 접근 자동 절대홈 디바운스(연타 방지).
    @State private var roninAutoHomeAt = Date.distantPast
    @State private var roninAutoHomeBusy = false
    /// 줌 전용 스로틀(팬과 공유하지 않음 — 교차 대기로 첫 반응 늦어짐 방지).
    @State private var roninZoomSent = Date.distantPast
    /// 공용 속도 단(0느림·1보통·2빠름). 방향마다 두지 않고 한 줄 뱅크입니다.
    @State private var ptzSpeedTier = SpeedTier.normal.rawValue
    @State private var roninSpeedTier = SpeedTier.normal.rawValue
    @State private var ptzBankMode: MusicBankMode = .music
    @State private var roninBankMode: MusicBankMode = .music
    @State private var goproChoice: [Int: Int] = [:]
    @State private var osmoMode = 0x01
    @State private var liveReady: [String: URL] = [:]
    @State private var absoluteTask: Task<Void, Never>?
    @State private var absolutePending: (PtzRecord, Double, Double, Double)?
    /// 줌만 보낼 때 팬·틸트 절대각과 섞지 않습니다.
    @State private var zoomOnlyTask: Task<Void, Never>?
    @State private var zoomOnlyPending: (PtzRecord, Double)?
    @State private var roninTask: Task<Void, Never>?
    @State private var roninPending: (Double, Double)?
    @State private var askVenueSave = false
    @State private var venueNameDraft = ""
    @State private var askVenueRename: UUID?
    @State private var venueRenameDraft = ""
    @State private var lightSendTask: [String: Task<Void, Never>] = [:]
    @State private var didLaunchBoards = false
    @State private var zoomHolding = false
    @State private var zoomSentAt = Date.distantPast
    @State private var ptzTwoStep = true
    @State private var ptzSelectedScene: [UUID: Int] = [:]
    @State private var ptzSelectedSkill: [UUID: Int] = [:]
    @State private var ptzSelectedMove: [UUID: Int] = [:]
    @State private var ptzFocus: [UUID: Double] = [:]
    @State private var ptzIris: [UUID: Double] = [:]
    @State private var ptzSequenceTask: Task<Void, Never>?
    @State private var roninTwoStep = true
    @State private var roninSelectedScene = 1
    @State private var roninSelectedSkill: Int?
    @State private var roninSelectedMove: Int?
    @State private var roninFocus = 0.5
    @State private var roninIris = 0.5
    @State private var roninZoomSlider = 0.0
    /// 로닌용 앱 쪽 정지 프리셋(보드 장면과 별개).
    @State private var roninScenes: [PtzScene] = (1...9).map { PtzScene.empty($0) }
    /// 고정캠 녹화 중 표시(앱이 보낸 뒤 성공한 카메라 id). 기판이 대별 상태를 안 주면 이 표시를 씁니다.
    @State private var camRecording: Set<String> = []
    /// 일괄·개별 녹화 실패 id(부분 실패 표시).
    @State private var camRecordFailed: Set<String> = []
    /// 자원봉사자 잠금: 등록·삭제·IP 숨김, 패드·프리셋 호출만.
    @State private var volunteerLock = false
    /// 시뮬·목업 대조용: 목표 JPG와 같은 보드·장소·상태 표시.
    #if targetEnvironment(simulator)
    @State private var uiTargetMock = true
    #else
    @State private var uiTargetMock = false
    #endif
    @State private var showLayoutSettings = false
    @State private var padHeldDirection: Int? = nil
    @State private var padMoving = false
    @State private var padFailed = false
    @State private var bankRunning = false
    @State private var showTabDetails = false
    @State private var askSceneRenameNumber: Int?
    @State private var sceneRenameDraft = ""
    @State private var sceneRenameIsRonin = false

    private let ink = StudioPalette.ink
    private let panel = StudioPalette.panel
    private let canvas = StudioPalette.canvas
    private let line = StudioPalette.line
    private let record = StudioPalette.record

    /// 고른 C3(없으면 첫 보드) 소켓. 기존 c3Link 호출을 가방(C3SocketBag)에 맞게 이어 줍니다.
    private var c3Link: C3JobSocket {
        if case .c3(let id) = pick {
            return c3Bag.socket(for: id)
        }
        if let board = studio.profile.c3Boards.first(where: { $0.duty == .ronin }) {
            return c3Bag.socket(for: board.id)
        }
        if let board = studio.profile.c3Boards.first {
            return c3Bag.socket(for: board.id)
        }
        // 보드가 아직 없을 때도 EnvironmentObject 크래시 없이 빈 소켓을 돌려줍니다.
        return c3Bag.socket(for: StudioControlScreen.emptyC3Id)
    }

    private static let emptyC3Id = UUID(uuidString: "00000000-0000-0000-0000-0000000000C3")!

    var body: some View {
        // iPad 가로 3열. 세로 시뮬 프레임이면 내용을 -90° 돌려 목표 JPG와 같은 레이아웃을 찍는다.
        GeometryReader { root in
            let safe = root.safeAreaInsets
            let portraitFrame = root.size.height > root.size.width
            // 세로 프레임에서도 가로 비율(긴변×짧은변)로 그려 목표 JPG와 같은 3열을 채운다.
            let workW = max(640, portraitFrame ? root.size.height : root.size.width)
            let workH = max(320, portraitFrame ? root.size.width : root.size.height)
            // 목표 JPG 비율 고정: 좌20.51 / 중56.05 / 우23.44 · 상단7.62 · 상태4.11 · 무대:조작 57.97:42.03
            let topH = workH * TargetLayoutMetrics.topBarOfH
            let statusH = workH * TargetLayoutMetrics.statusBarOfH
            let bodyH = max(1, workH - topH - statusH)
            let stageH = bodyH * TargetLayoutMetrics.stageOfBody
            let padH = bodyH * TargetLayoutMetrics.padOfBody
            // 세로 구분선 2px을 뺀 뒤 좌/중/우 분수를 적용(합=1 유지).
            let colGap: CGFloat = 1
            let colsW = max(1, workW - colGap * 2)
            let leftW = colsW * TargetLayoutMetrics.leftColumn
            let centerW = colsW * TargetLayoutMetrics.centerColumn
            let rightW = colsW * TargetLayoutMetrics.rightColumn
            let board = VStack(spacing: 0) {
                transport
                    .frame(width: workW, height: topH)
                HStack(spacing: 0) {
                    tabRail
                        .frame(width: leftW, height: bodyH)
                    Rectangle().fill(StudioPalette.slate).frame(width: 1)
                    VStack(spacing: 0) {
                        floor
                            .frame(width: centerW, height: max(1, stageH - 0.5))
                            .clipped()
                        Rectangle().fill(StudioPalette.slate).frame(height: 1)
                        bottomStage
                            .frame(width: centerW, height: max(1, bodyH - max(1, stageH - 0.5) - 1))
                            .clipped()
                    }
                    .frame(width: centerW, height: bodyH)
                    Rectangle().fill(StudioPalette.slate).frame(width: 1)
                    inspector
                        .frame(width: max(1, rightW - 1), height: bodyH)
                }
                .frame(width: workW, height: bodyH)
                .background(StudioPalette.canvas)
                statusBar
                    .frame(width: workW, height: statusH)
            }
            .frame(width: workW, height: workH, alignment: .top)
            board
                .rotationEffect(.degrees(portraitFrame ? -90 : 0))
                .frame(width: portraitFrame ? workH : workW, height: portraitFrame ? workW : workH)
                .frame(width: root.size.width, height: root.size.height)
        }
        .background(canvas)
        .foregroundStyle(ink)
        .preferredColorScheme(.dark)
        .confirmationDialog("보드 자리", isPresented: $askC3Job, titleVisibility: .visible) {
            Button("OLED C3 · 로닌 RS2") {
                studio.registerBoardSlot(.oled)
                sideTab = .ronin
                if let board = studio.profile.c3Boards.first(where: { $0.boardSlot == .oled }) {
                    pick = .c3(board.id)
                }
            }
            Button("RMSID C3 · 로닌 SC") {
                studio.registerBoardSlot(.rmsid)
                sideTab = .ronin
                if let board = studio.profile.c3Boards.first(where: { $0.boardSlot == .rmsid }) {
                    pick = .c3(board.id)
                }
            }
            Button("S3 · 울란지 조명") {
                studio.registerBoardSlot(.s3)
                sideTab = .light
                if let board = studio.profile.c3Boards.first(where: { $0.boardSlot == .s3 }) {
                    pick = .c3(board.id)
                }
            }
            Button("자리 맞추기 (3대·중복 제거)") { studio.syncBoardRoles() }
            Button("취소", role: .cancel) {}
        } message: {
            Text("슬롯·MAC·주소로 구분합니다. 고프로·액션5=올리멕스, 로닌=OLED/RMSID, 조명=S3.")
        }
        .sheet(isPresented: $showJoin) {
            FirstJoinSheet { kind, host, port, radios, name in
                studio.adoptLan(kind, host: host, port: port, radios: radios, name: name)
            }
        }
        .onChange(of: link.wifiMac) { _ in
            studio.rememberOlimex(wifi: link.wifiMac, ethernet: link.ethMac, hotspot: link.apMac)
        }
        .onChange(of: link.ethMac) { _ in
            studio.rememberOlimex(wifi: link.wifiMac, ethernet: link.ethMac, hotspot: link.apMac)
        }
        .onReceive(c3Bag.objectWillChange) { _ in
            for board in studio.profile.c3Boards {
                let sock = c3Bag.socket(for: board.id)
                guard sock.state == .online else { continue }
                studio.applyBoardHello(boardId: board.id, slot: sock.lastSlot, wifi: sock.wifiMac, host: sock.lastHost)
                if !sock.wifiMac.isEmpty {
                    studio.rememberC3(board.id, wifi: sock.wifiMac, hotspot: sock.apMac)
                }
                if !sock.lastSlot.isEmpty {
                    studio.boardLanAlive[sock.lastSlot] = true
                }
            }
        }
        .task {
            guard !didLaunchBoards else { return }
            didLaunchBoards = true
            await studio.ensureBoardRolesOnLaunch()
            seedTargetLayoutIfNeeded()
            syncPickToTab(sideTab)
            if uiTargetMock, let board = selectedRoninBoard() {
                pick = .c3(board.id)
                sideTab = .ronin
            }
        }
        .sheet(isPresented: $showLayoutSettings) {
            NavigationStack {
                VStack(alignment: .leading, spacing: 12) {
                    Text("무대·객석·기기 자리는 평면도에서 끌어 옮깁니다.")
                        .font(.body)
                    Text("RS2·SC 두 짐벌이 보이면 가동 범위(화각)도 함께 그려집니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding()
                .navigationTitle("배치 설정")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("닫기") { showLayoutSettings = false }
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .onChange(of: pick) { next in
            if case .c3(let id) = next {
                // 이미 같은 보드 온라인이면 connect 가 바로 return — 불필요 재연결 없음.
                studio.reconnectC3(id)
            }
        }
        .onChange(of: sideTab) { tab in
            syncPickToTab(tab)
            ensureC3ForTab(tab)
        }
        .sheet(isPresented: $showPtz) {
            ptzSheet
        }
    }


    /// 고른 로닌 보드. 목업이면 RS2(OLED)를 기본으로 연다.
    private func selectedRoninBoard() -> C3BoardRecord? {
        if case .c3(let id) = pick,
           let board = studio.profile.c3Boards.first(where: { $0.id == id && $0.duty == .ronin }) {
            return board
        }
        if uiTargetMock {
            return studio.profile.c3Boards.first(where: { $0.boardSlot == .oled && $0.duty == .ronin })
                ?? studio.profile.c3Boards.first(where: { $0.duty == .ronin })
        }
        return nil
    }

    private func bottomStageHeight(_ total: CGFloat) -> CGFloat {
        // 헤더(~44)+탭(~36)+상태바(~28)+패딩 제외. 짧은 iPad에서 평면도가 안 사라지게.
        let usable = max(280, total - 120)
        switch sideTab {
        case .fixedCam:
            return liveReady.isEmpty ? 56 : min(180, max(120, usable * 0.28))
        case .ptz, .ronin:
            return min(300, max(210, usable * 0.42))
        case .light:
            return min(260, max(170, usable * 0.38))
        }
    }

    private func syncPickToTab(_ tab: StudioSideTab) {
        switch tab {
        case .ptz:
            if case .ptz = pick { return }
            if let first = studio.profile.ptzCameras.first {
                pick = .ptz(first.id)
            }
        case .fixedCam:
            switch pick {
            case .olimex, .camera: return
            default:
                pick = .olimex
            }
        case .ronin:
            if case .c3(let id) = pick,
               studio.profile.c3Boards.contains(where: { $0.id == id && $0.duty == .ronin }) {
                return
            }
            if let first = studio.profile.c3Boards.first(where: { $0.duty == .ronin }) {
                pick = .c3(first.id)
            }
        case .light:
            if case .c3(let id) = pick,
               studio.profile.c3Boards.contains(where: { $0.id == id && $0.duty == .light }) {
                return
            }
            if let first = studio.profile.c3Boards.first(where: { $0.duty == .light }) {
                pick = .c3(first.id)
            }
        }
    }

    /// 로닌·조명 탭으로 오면 해당 보드 소켓을 붙입니다. OLED·RMSID·S3 를 동시에 유지합니다.
    private func ensureC3ForTab(_ tab: StudioSideTab) {
        switch tab {
        case .ronin:
            for board in studio.profile.c3Boards where board.duty == .ronin && board.link.shoots {
                studio.reconnectC3(board.id)
            }
        case .light:
            for board in studio.profile.c3Boards where board.duty == .light && board.link.shoots {
                studio.reconnectC3(board.id)
            }
        default:
            break
        }
    }


    /// 목표 JPG 대조용 시드(시뮬). OLED=RS2 연결·RMSID=SC 대기 · 장소 사무실 · 로닌 탭.
    private func seedTargetLayoutIfNeeded() {
        guard uiTargetMock else { return }
        studio.registerBoardSlot(.oled)
        studio.registerBoardSlot(.rmsid)
        if studio.venues.currentName == "이름 없는 장소" {
            studio.saveVenue(named: "사무실")
        }
        volunteerLock = false
        roninBankMode = .music
        roninSelectedScene = 1
        if let idx = roninScenes.firstIndex(where: { $0.number == 1 }) {
            roninScenes[idx].saved = true
            roninScenes[idx].name = "로닌 1"
        }
        sideTab = .ronin
        // ensureBoardRoles 가 S3까지 넣은 뒤 RS2를 고른다.
        if let oled = studio.profile.c3Boards.first(where: { $0.boardSlot == .oled && $0.duty == .ronin }) {
            pick = .c3(oled.id)
        } else if let any = studio.profile.c3Boards.first(where: { $0.duty == .ronin }) {
            pick = .c3(any.id)
        }
        studio.note("목업 레이아웃 · 로닌 RS2 선택")
    }

    private func c3OnlineText(for board: C3BoardRecord) -> (label: String, online: Bool?) {
        switch c3Bag.state(for: board.id) {
        case .online: return ("온라인", true)
        case .connecting: return ("연결 중", nil)
        case .offline:
            if board.link == .lan, let slot = board.boardSlot, studio.boardLanAlive[slot.rawValue] == false {
                return ("망 무응답 \(board.socketHost)", false)
            }
            return ("오프라인", false)
        }
    }

    /// 상단 1줄: 제목 · PTZ/로닌/고정/조명 · 전체녹화/정지·A/B/C · 장소·설정·잠금.
    private var transport: some View {
        HStack(alignment: .center, spacing: 8) {
            Label("로닌 컨트롤", systemImage: "viewfinder")
                .font(.headline.weight(.bold))
                .foregroundStyle(ink)
                .labelStyle(.titleAndIcon)
                .symbolRenderingMode(.hierarchical)
                .lineLimit(1)
            StudioTabBar(tab: $sideTab, compact: true)
            if link.state == .online {
                Text(recordCount)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(record)
            }
            Spacer(minLength: 4)
            recordTransportCluster
            Spacer(minLength: 4)
            venueMenu
            if !volunteerLock {
                settingsGearMenu
            }
            Toggle("잠금", isOn: $volunteerLock)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                .accessibilityLabel("자원봉사자 잠금")
            Text("잠금")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(volunteerLock ? StudioPalette.warn : StudioPalette.muted)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudioPalette.canvas)
        .overlay(alignment: .bottom) { Rectangle().fill(StudioPalette.slate).frame(height: 1) }
        .alert("장소 이름", isPresented: $askVenueSave) {
            TextField("예: 본당, FOH", text: $venueNameDraft)
            Button("저장") { studio.saveVenue(named: venueNameDraft) }
            Button("취소", role: .cancel) {}
        } message: {
            Text("보드·무대·PTZ·카메라·로닌·시선 설정을 이 이름으로 저장합니다. 같은 Apple 계정 기기의 iCloud로 맞춥니다. 비밀번호는 넣지 않습니다.")
        }
        .alert("장소 이름 바꾸기", isPresented: Binding(
            get: { askVenueRename != nil },
            set: { if !$0 { askVenueRename = nil } }
        )) {
            TextField("새 이름", text: $venueRenameDraft)
            Button("바꾸기") {
                if let id = askVenueRename { studio.renameVenue(id, venueRenameDraft) }
                askVenueRename = nil
            }
            Button("취소", role: .cancel) { askVenueRename = nil }
        }
    }

    private var recordTransportCluster: some View {
        HStack(spacing: 6) {
            Button {
                Task { await batchRecord(group: "all", start: true) }
            } label: {
                Label("전체 녹화", systemImage: "record.circle.fill")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(DeskButtonStyle(tone: .record, fillHeader: true))
            .disabled(volunteerLock)
            Button {
                Task { await batchRecord(group: "all", start: false) }
            } label: {
                Label("정지", systemImage: "stop.fill")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(DeskButtonStyle(tone: .stop, fillHeader: true))
            HStack(spacing: 4) {
                ForEach(["A", "B", "C"], id: \.self) { name in
                    let count = studio.profile.cameraGroups[name]?.count ?? 0
                    let recCount = (studio.profile.cameraGroups[name] ?? []).filter { camRecording.contains($0) }.count
                    Button {
                        Task { await batchRecord(group: name, start: true) }
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(recCount > 0 ? record : (count > 0 ? StudioPalette.ok : Color.white.opacity(0.25)))
                                .frame(width: 7, height: 7)
                            Text(name)
                                .font(.caption.weight(.bold))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .fixedSize(horizontal: true, vertical: true)
                    }
                    .buttonStyle(.plain)
                    .background(
                        RoundedRectangle(cornerRadius: StudioPalette.buttonRadius)
                            .fill(count > 0 ? StudioPalette.panel : StudioPalette.canvas)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: StudioPalette.buttonRadius)
                            .stroke(StudioPalette.slate, lineWidth: 1)
                    )
                    .fixedSize(horizontal: true, vertical: true)
                    .disabled(volunteerLock)
                    .contextMenu {
                        Button("\(name) 묶음 정지") {
                            Task { await batchRecord(group: name, start: false) }
                        }
                    }
                    .accessibilityLabel("\(name) 묶음 녹화")
                }
            }
            .fixedSize(horizontal: true, vertical: true)
            .layoutPriority(2)
            .padding(3)
            .background(StudioPalette.canvas, in: RoundedRectangle(cornerRadius: StudioPalette.buttonRadius))
            if !camRecordFailed.isEmpty {
                Text("실패 \(camRecordFailed.count)")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(StudioPalette.fail)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(StudioPalette.panel, in: RoundedRectangle(cornerRadius: StudioPalette.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: StudioPalette.cardRadius).stroke(StudioPalette.slate, lineWidth: 1))
        .fixedSize(horizontal: true, vertical: false)
        .layoutPriority(1)
        .frame(maxHeight: .infinity)
    }

    private var venueMenu: some View {
        Menu {
            Text("지금 · \(studio.venues.currentName)")
            if !volunteerLock {
                Button("지금 장소 다시 저장") { studio.saveCurrentVenue() }
                Button("새 이름으로 저장…") {
                    venueNameDraft = studio.venues.currentName == "이름 없는 장소" ? "" : studio.venues.currentName
                    askVenueSave = true
                }
                Button("iCloud에서 맞추기") { studio.syncVenuesFromCloud(forceNote: true) }
            }
            if !studio.cloudSyncNote.isEmpty {
                Text(studio.cloudSyncNote)
            }
            if !studio.venues.places.isEmpty {
                Divider()
                ForEach(studio.venues.places) { place in
                    Button {
                        studio.loadVenue(place.id)
                    } label: {
                        HStack {
                            Text(place.name)
                            if studio.venues.currentId == place.id {
                                Text("✓")
                            }
                        }
                    }
                }
                if !volunteerLock {
                    Divider()
                    ForEach(studio.venues.places) { place in
                        Button("이름 바꾸기 · \(place.name)") {
                            askVenueRename = place.id
                            venueRenameDraft = place.name
                        }
                        Button("삭제 · \(place.name)", role: .destructive) {
                            studio.deleteVenue(place.id)
                        }
                    }
                }
            }
        } label: {
            Label(uiTargetMock ? "사무실" : studio.venues.currentName, systemImage: "mappin.and.ellipse")
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(StudioPalette.panel, in: RoundedRectangle(cornerRadius: StudioPalette.buttonRadius))
                .overlay(RoundedRectangle(cornerRadius: StudioPalette.buttonRadius).stroke(StudioPalette.slate, lineWidth: 1))
        }
        .accessibilityLabel("장소 \(uiTargetMock ? "사무실" : studio.venues.currentName)")
    }

    private var settingsGearMenu: some View {
        Menu {
            Button("올리멕스 · 고프로·액션5") {
                studio.registerOlimex()
                sideTab = .fixedCam
                pick = .olimex
            }
            Button("보드 (C3·S3)") { askC3Job = true }
            Button("PTZ 카메라") {
                sideTab = .ptz
                showPtz = true
            }
            Divider()
            Button("처음 연결") { showJoin = true }
            Toggle(showTabDetails ? "세부(IP·MAC) 숨기기" : "세부(IP·MAC) 보이기", isOn: $showTabDetails)
        } label: {
            Image(systemName: "gearshape.fill")
                .font(.body.weight(.semibold))
                .foregroundStyle(ink)
                .frame(width: 32, height: 28)
                .background(StudioPalette.panel, in: RoundedRectangle(cornerRadius: StudioPalette.buttonRadius))
                .overlay(RoundedRectangle(cornerRadius: StudioPalette.buttonRadius).stroke(StudioPalette.slate, lineWidth: 1))
        }
        .accessibilityLabel("설정")
    }

    /// 하단 상태바 — 최근 로그·연결 요약.
    private var statusBar: some View {
        HStack(spacing: 8) {
            statusSummaryChip
            Spacer(minLength: 0)
            Image(systemName: "sparkle")
                .font(.caption2.weight(.bold))
                .foregroundStyle(StudioPalette.dim)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(StudioPalette.panel)
        .overlay(Rectangle().stroke(StudioPalette.slate, lineWidth: 1))
    }

    private var statusSummaryChip: some View {
        let text: String = {
            switch sideTab {
            case .ronin:
                if uiTargetMock {
                    let host = studio.profile.c3Boards.first(where: { $0.boardSlot == .oled })?.socketHost ?? "192.168.10.152"
                    return "RS2 정상 작동 중 · \(host)"
                }
                if case .c3(let id) = pick,
                   let board = studio.profile.c3Boards.first(where: { $0.id == id }) {
                    if c3Bag.state(for: board.id) == .online {
                        let role = board.boardSlot == .oled ? "RS2" : (board.boardSlot == .rmsid ? "SC" : board.roleTitle)
                        return "\(role) 정상 작동 중 · \(board.socketHost)"
                    }
                    let ble = roninBlePadStatus(for: board).0
                    return "\(board.roleTitle) · \(ble) · \(board.socketHost)"
                }
                return "로닌 · 기기 선택 대기"
            case .ptz:
                if case .ptz(let id) = pick,
                   let cam = studio.profile.ptzCameras.first(where: { $0.id == id }) {
                    return "\(cam.name) · \(ptzOnline.contains(id) ? "연결됨" : "응답 없음") · \(cam.host)"
                }
                return "PTZ · 기기 선택 대기"
            case .fixedCam:
                return link.state == .online
                    ? "올리멕스 온라인 · 녹화 \(link.reportedRecording.map(String.init) ?? "?")"
                    : "올리멕스 오프라인"
            case .light:
                if case .c3(let id) = pick,
                   let board = studio.profile.c3Boards.first(where: { $0.id == id }) {
                    return "\(board.listTitle) · \(c3OnlineText(for: board).label) · \(board.socketHost)"
                }
                return "조명 · 기기 선택 대기"
            }
        }()
        return Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Color.white.opacity(0.78))
            .lineLimit(1)
    }

    /// 올리멕스 녹화 수(온라인일 때만 제목 옆에 짧게).
    private var recordCount: String {
        if let count = link.reportedRecording { return "녹화 \(count)" }
        return "온라인"
    }

    /// 왼쪽: 연결 기기 · 원점/시선 · 기기 검색. 탭·판 테두리는 바깥 서류철이 담당.
    private var tabRail: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("연결 기기")
                    .font(.subheadline.weight(.bold))
                Spacer(minLength: 0)
                Button {
                    refreshConnectedDevices()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(ink)
                        .frame(width: StudioPalette.buttonMinHeight, height: StudioPalette.buttonMinHeight)
                        .background(StudioPalette.panel, in: RoundedRectangle(cornerRadius: StudioPalette.buttonRadius))
                        .overlay(RoundedRectangle(cornerRadius: StudioPalette.buttonRadius).stroke(StudioPalette.slate, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("연결 기기 새로고침")
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    switch sideTab {
                    case .ptz:
                        ptzTabDevices
                    case .fixedCam:
                        fixedCamTabDevices
                    case .ronin:
                        roninTabDevices
                    case .light:
                        lightTabDevices
                    }
                }
                .padding(.bottom, 8)
            }
            leftQuickActions
            if !volunteerLock {
                deviceSearchButton
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// 원점 복귀 · 시선 고정 — 스크린샷과 같이 왼쪽 하단 고정.
    private var leftQuickActions: some View {
        HStack(spacing: 8) {
            Button {
                performOriginReturn()
            } label: {
                Label("원점 복귀", systemImage: "house.fill")
                    .font(.caption.weight(.bold))
                    .frame(maxWidth: .infinity, minHeight: StudioPalette.buttonMinHeight)
            }
            .buttonStyle(DeskButtonStyle(expand: true))
            .accessibilityLabel("원점 복귀")
            Button {
                performGazeLock()
            } label: {
                Label("시선 고정", systemImage: "scope")
                    .font(.caption.weight(.bold))
                    .frame(maxWidth: .infinity, minHeight: StudioPalette.buttonMinHeight)
            }
            .buttonStyle(DeskButtonStyle(expand: true))
            .disabled(volunteerLock && sideTab != .ptz && sideTab != .ronin)
            .accessibilityLabel("시선 고정. 지금 각을 기본으로 두고 제자리 복귀 기준으로 삼습니다.")
        }
    }

    private var deviceSearchButton: some View {
        Button {
            switch sideTab {
            case .ptz:
                showPtz = true
            case .fixedCam:
                if studio.profile.olimexRegistered {
                    showJoin = true
                } else {
                    studio.registerOlimex()
                    pick = .olimex
                }
            case .ronin:
                askC3Job = true
            case .light:
                studio.registerBoardSlot(.s3)
                if let board = studio.profile.c3Boards.first(where: { $0.boardSlot == .s3 }) {
                    pick = .c3(board.id)
                }
            }
        } label: {
            Text("+ 기기 검색")
                .font(.caption.weight(.bold))
                .foregroundStyle(StudioPalette.muted)
                .frame(maxWidth: .infinity, minHeight: StudioPalette.buttonMinHeight)
                .background(StudioPalette.panel, in: RoundedRectangle(cornerRadius: StudioPalette.buttonRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: StudioPalette.buttonRadius)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
                        .foregroundStyle(StudioPalette.slate)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("기기 검색")
    }

    private func refreshConnectedDevices() {
        switch sideTab {
        case .ptz:
            if case .ptz(let id) = pick,
               let camera = studio.profile.ptzCameras.first(where: { $0.id == id }) {
                Task { await refreshPtz(camera) }
            } else {
                for camera in studio.profile.ptzCameras {
                    Task { await refreshPtz(camera) }
                }
            }
        case .fixedCam:
            studio.reconnectOlimex()
        case .ronin:
            for board in studio.profile.c3Boards where board.duty == .ronin {
                studio.reconnectC3(board.id)
            }
        case .light:
            for board in studio.profile.c3Boards where board.duty == .light {
                studio.reconnectC3(board.id)
            }
        }
    }

    private func performOriginReturn() {
        switch sideTab {
        case .ptz:
            guard case .ptz(let id) = pick,
                  let camera = studio.profile.ptzCameras.first(where: { $0.id == id }) else {
                studio.note("원점 복귀 · PTZ를 먼저 고르세요")
                return
            }
            padMoving = true
            setPose(camera.id, yaw: 0, pitch: 0)
            sendAbsolute(camera)
            padMoving = false
            studio.note("원점 복귀 · 기본 시선")
        case .ronin:
            guard case .c3(let id) = pick,
                  let board = studio.profile.c3Boards.first(where: { $0.id == id && $0.duty == .ronin }) else {
                studio.note("원점 복귀 · 로닌을 먼저 고르세요")
                return
            }
            returnRoninAbsoluteHome(boardId: board.id, reason: "원점 복귀", unlockMotors: false)
        default:
            studio.note("원점 복귀는 PTZ·로닌 탭에서 씁니다")
        }
    }

    private func performGazeLock() {
        guard !volunteerLock else { return }
        switch sideTab {
        case .ptz:
            guard case .ptz(let id) = pick,
                  let camera = studio.profile.ptzCameras.first(where: { $0.id == id }) else {
                studio.note("시선 고정 · PTZ를 먼저 고르세요")
                return
            }
            let spot = studio.stageSpot(for: camera.id)
            let current = ptzPose[camera.id] ?? PtzPose()
            studio.setHomeAim(camera.id, yaw: wrapDegrees(spot.homeYaw + current.yaw), pitch: spot.homePitch + current.pitch)
            setPose(camera.id, yaw: 0, pitch: 0)
        case .ronin:
            guard case .c3(let id) = pick,
                  studio.profile.c3Boards.contains(where: { $0.id == id && $0.duty == .ronin }) else {
                studio.note("시선 고정 · 로닌을 먼저 고르세요")
                return
            }
            lockRoninGaze(id)
        default:
            studio.note("시선 고정은 PTZ·로닌 탭에서 씁니다")
        }
    }

    @ViewBuilder
    private var ptzTabDevices: some View {
        if studio.profile.ptzCameras.isEmpty {
            Text("등록한 PTZ만 목록에 나옵니다. 기본 IP는 192.168.10.203 입니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.vertical, 4)
        } else {
            ForEach(studio.profile.ptzCameras) { camera in
                VStack(alignment: .leading, spacing: 4) {
                    DeviceThumbCard(
                        title: camera.name,
                        subtitle: showTabDetails ? camera.host : "PTZ",
                        detail: showTabDetails
                            ? "ONVIF \(camera.onvifPort) · Visca \(camera.viscaPort)"
                            : (ptzOnline.contains(camera.id) ? "준비됨" : "응답 없음"),
                        symbol: "arrow.up.and.down.and.arrow.left.and.right",
                        online: ptzOnline.contains(camera.id),
                        selected: pick == .ptz(camera.id),
                        moving: padMoving && pick == .ptz(camera.id),
                        failed: padFailed && pick == .ptz(camera.id),
                        role: "PTZ",
                        roleTone: .ptz
                    ) {
                        pick = .ptz(camera.id)
                    }
                    .contextMenu {
                        if !volunteerLock {
                            Button("삭제", role: .destructive) { studio.deletePtz(camera.id) }
                        }
                    }
                    if pick == .ptz(camera.id) {
                        ptzCompactSettings(camera)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var fixedCamTabDevices: some View {
        if !studio.profile.olimexRegistered {
            Text("올리멕스를 등록하면 보드가 나타나고, 이후엔 온라인/오프라인만 표시합니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.vertical, 4)
            Text("고프로 5 블랙 등도 카메라 와이파이에 붙이지 않습니다. 올리멕스 BLE로만 붙습니다.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.bottom, 4)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                DeviceThumbCard(
                    title: studio.olimexTitle,
                    subtitle: "액션캠 허브",
                    detail: showTabDetails
                        ? "\(link.lane.title) · \(shownOlimexAddress) · 녹화 \(link.reportedRecording == nil ? "모름" : "\(link.reportedRecording!)대")"
                        : "녹화 \(link.reportedRecording == nil ? "모름" : "\(link.reportedRecording!)대")",
                    symbol: "server.rack",
                    online: link.state == .online,
                    selected: pick == .olimex,
                    recording: (link.reportedRecording ?? 0) > 0,
                    role: "액션캠",
                    roleTone: .actionCam
                ) {
                    pick = .olimex
                }
                if pick == .olimex {
                    olimexCompactSettings
                }
            }
            if link.state != .online {
                Text("보드가 오프라인이면 카메라 이름이 비습니다.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else if link.cameras.isEmpty {
                Text("붙어 있는 고프로·액션5가 아직 없습니다. 올리멕스 BLE를 확인하세요.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(link.cameras) { camera in
                    HStack(alignment: .top, spacing: 6) {
                        DeviceThumbCard(
                            title: camera.name,
                            subtitle: camera.kind.isEmpty ? "고정캠" : camera.kind,
                            detail: camRecording.contains(camera.id)
                                ? "녹화 중"
                                : (camRecordFailed.contains(camera.id) ? "명령 실패" : "대기"),
                            symbol: cameraSymbol(camera),
                            online: true,
                            selected: pick == .camera(camera.id),
                            recording: camRecording.contains(camera.id),
                            failed: camRecordFailed.contains(camera.id),
                            role: camera.kind.localizedCaseInsensitiveContains("osmo") || camera.kind.localizedCaseInsensitiveContains("action")
                                ? "액션5" : "고프로",
                            roleTone: .actionCam
                        ) {
                            pick = .camera(camera.id)
                        }
                        VStack(spacing: 4) {
                            Button("녹화") {
                                Task { await setCamRecording(camera, start: true) }
                            }
                            .buttonStyle(DeskButtonStyle(tone: .record))
                            Button("정지") {
                                Task { await setCamRecording(camera, start: false) }
                            }
                            .buttonStyle(DeskButtonStyle(tone: .stop))
                            if !volunteerLock {
                                ForEach(["A", "B", "C"], id: \.self) { name in
                                    Button(name) { studio.toggleCameraGroup(name, camera.id) }
                                        .buttonStyle(DeskButtonStyle(selected: studio.cameraInGroup(name, camera.id)))
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func setCamRecording(_ camera: BoardCamera, start: Bool) async {
        let ok = await studio.olimexCamera(camera, start: start)
        if ok {
            camRecordFailed.remove(camera.id)
            if start {
                camRecording.insert(camera.id)
            } else {
                camRecording.remove(camera.id)
            }
        } else {
            camRecordFailed.insert(camera.id)
        }
    }

    /// 일괄 녹화: 묶음은 대별로 보내 부분 실패를 이름까지 표시합니다. 「모두」는 기판 묶음 명령 후 점등만 맞춥니다.
    private func batchRecord(group: String, start: Bool) async {
        let ids = group == "all" ? link.cameras.map(\.id) : (studio.profile.cameraGroups[group] ?? [])
        guard link.state == .online else {
            for id in ids { camRecordFailed.insert(id) }
            await studio.fieldRecord(group: group, start: start)
            return
        }
        guard !ids.isEmpty else {
            await studio.fieldRecord(group: group, start: start)
            return
        }
        if group == "all" {
            await studio.fieldRecord(group: group, start: start)
            for id in ids {
                camRecordFailed.remove(id)
                if start { camRecording.insert(id) } else { camRecording.remove(id) }
            }
            return
        }
        var failNames: [String] = []
        var okCount = 0
        for id in ids {
            guard let camera = link.cameras.first(where: { $0.id == id }) else {
                camRecordFailed.insert(id)
                failNames.append(id)
                continue
            }
            let ok = await studio.olimexCamera(camera, start: start)
            if ok {
                camRecordFailed.remove(id)
                okCount += 1
                if start { camRecording.insert(id) } else { camRecording.remove(id) }
            } else {
                camRecordFailed.insert(id)
                failNames.append(camera.name)
            }
        }
        if !failNames.isEmpty {
            studio.note("\(group) 묶음 부분 실패 \(failNames.count)대: \(failNames.joined(separator: ", ")) · 성공 \(okCount)")
        }
    }

    @ViewBuilder
    private var roninTabDevices: some View {
        let boards = studio.profile.c3Boards.filter { $0.duty == .ronin }
        if boards.isEmpty {
            Text("OLED(RS2)·RMSID(SC)를 등록하면 보드가 나타납니다. 등록 후엔 온라인/오프라인만 봅니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.vertical, 4)
        } else {
            ForEach(boards) { board in
                let status = c3OnlineText(for: board)
                let isRS2 = board.boardSlot == .oled
                let mockOnline = uiTargetMock && isRS2
                let online: Bool? = mockOnline ? true : status.online
                let product = isRS2 ? "DJI RS 2" : "DJI RS SC"
                let detail: String = {
                    if showTabDetails {
                        return "\(board.socketHost) · \(board.wifiMac.isEmpty ? "MAC 없음" : board.wifiMac)"
                    }
                    if mockOnline || status.online == true {
                        return "\(product) · \(board.socketHost)"
                    }
                    return "\(product) · 연결 대기"
                }()
                VStack(alignment: .leading, spacing: 4) {
                    DeviceThumbCard(
                        title: board.roleTitle,
                        subtitle: (mockOnline || status.online == true) ? "연결됨" : "대기 중",
                        detail: detail,
                        symbol: "rotate.3d",
                        online: online == true ? true : false,
                        selected: pick == .c3(board.id),
                        moving: padMoving && pick == .c3(board.id),
                        failed: padFailed && pick == .c3(board.id),
                        role: isRS2 ? "RS2" : "SC",
                        roleTone: isRS2 ? .rs2 : .sc,
                        compact: true,
                        batteryText: mockOnline ? "82%" : nil
                    ) {
                        pick = .c3(board.id)
                    }
                    .contextMenu {
                        if !volunteerLock {
                            Button("삭제", role: .destructive) { studio.deleteC3(board.id) }
                        }
                    }
                    if showTabDetails, pick == .c3(board.id) {
                        roninCompactSettings(board)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var lightTabDevices: some View {
        let boards = studio.profile.c3Boards.filter { $0.duty == .light }
        if boards.isEmpty {
            Text("S3(울란지)를 등록하면 보드가 나타납니다. 등록 후엔 온라인/오프라인만 봅니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.vertical, 4)
        } else {
            ForEach(boards) { board in
                let status = c3OnlineText(for: board)
                VStack(alignment: .leading, spacing: 4) {
                    DeviceThumbCard(
                        title: board.listTitle,
                        subtitle: status.label,
                        detail: showTabDetails
                            ? "\(board.socketHost) · \(board.wifiMac.isEmpty ? "MAC 없음" : board.wifiMac)"
                            : "울란지",
                        symbol: "lightbulb.fill",
                        online: status.online,
                        selected: pick == .c3(board.id),
                        role: "울란지",
                        roleTone: .light
                    ) {
                        pick = .c3(board.id)
                    }
                    .contextMenu {
                        if !volunteerLock {
                            Button("삭제", role: .destructive) { studio.deleteC3(board.id) }
                        }
                    }
                    if pick == .c3(board.id) {
                        lightCompactSettings(board)
                    }
                }
            }
        }
    }

    /// 왼쪽 기기 박스 안 작은 설정(예전 오른쪽 설정 상세).
    private func ptzCompactSettings(_ camera: PtzRecord) -> some View {
        let pose = ptzPose[camera.id] ?? PtzPose()
        let spot = studio.stageSpot(for: camera.id)
        return VStack(alignment: .leading, spacing: 4) {
            if !volunteerLock {
                TextField("이름", text: Binding(get: { camera.name }, set: { studio.renamePtz(camera.id, $0) }))
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
            }
            Text("\(camera.host) · \(ptzOnline.contains(camera.id) ? "온라인" : "오프라인")")
                .font(.caption2.weight(.semibold))
            if showTabDetails {
                Text("MAC \(camera.mac.isEmpty ? "없음" : camera.mac)")
                    .font(.caption2.monospaced())
                    .textSelection(.enabled)
            }
            Text("시선 \(Int(wrapDegrees(spot.homeYaw + pose.yaw)))° · \(Int(pose.pitch))° · Z\(String(format: "%.2f", pose.zoom))")
                .font(.caption2)
            HStack(spacing: 4) {
                Button("상태") { Task { await refreshPtz(camera) } }
                    .buttonStyle(DeskButtonStyle())
                if !volunteerLock {
                    // 시선고정=리셋(지금 각을 기본 0으로). 이후 제자리는 그 위치로 복귀.
                    Button("시선고정·리셋") {
                        let current = ptzPose[camera.id] ?? PtzPose()
                        studio.setHomeAim(camera.id, yaw: wrapDegrees(spot.homeYaw + current.yaw), pitch: spot.homePitch + current.pitch)
                        setPose(camera.id, yaw: 0, pitch: 0)
                    }
                    .buttonStyle(DeskButtonStyle(selected: true))
                    .accessibilityLabel("시선고정 리셋. 지금 각을 기본으로 두고 제자리 복귀 기준으로 삼습니다.")
                }
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }

    private var olimexCompactSettings: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !volunteerLock {
                TextField("이름", text: Binding(get: { studio.profile.olimexName }, set: { studio.renameOlimex($0) }))
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                Picker("연결", selection: Binding(get: { link.lane }, set: { studio.chooseLane($0) })) {
                    ForEach(BoardLane.allCases) { lane in
                        Text(lane.title).tag(lane)
                    }
                }
                .labelsHidden()
            }
            Text(shownOlimexAddress)
                .font(.caption2.weight(.semibold))
                .textSelection(.enabled)
            if showTabDetails {
                Text(macBlock(wifi: studio.profile.olimexWifiMac.isEmpty ? link.wifiMac : studio.profile.olimexWifiMac, ethernet: studio.profile.olimexEthMac.isEmpty ? link.ethMac : studio.profile.olimexEthMac, hotspot: studio.profile.olimexApMac.isEmpty ? link.apMac : studio.profile.olimexApMac))
                    .font(.caption2.monospaced())
                    .textSelection(.enabled)
            }
            Button(link.state == .connecting ? "연결 중" : "지금 연결") {
                studio.reconnectOlimex()
            }
            .buttonStyle(DeskButtonStyle(selected: link.state == .online, expand: true))
            .disabled(link.state == .connecting || !studio.profile.olimexRegistered || !link.lane.shoots)
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }

    private func roninCompactSettings(_ board: C3BoardRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if !volunteerLock {
                TextField("이름", text: Binding(get: { board.name }, set: { studio.renameC3(board.id, $0) }))
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                Picker("연결", selection: Binding(get: { board.link }, set: { studio.chooseC3Mode(board.id, $0) })) {
                    ForEach(BoardLane.c3Choices) { lane in
                        Text(lane.title).tag(lane)
                    }
                }
                .labelsHidden()
            }
            Text("\(board.socketHost):82 · \(c3OnlineText(for: board).label)")
                .font(.caption2.weight(.semibold))
            Text(roninBlePadStatus(for: board).0)
                .font(.caption2.weight(.bold))
                .foregroundStyle(roninBlePadStatus(for: board).1 == .connected ? StudioPalette.ok : StudioPalette.fail)
            if showTabDetails {
                Text("MAC \(board.wifiMac.isEmpty ? "없음" : board.wifiMac)")
                    .font(.caption2.monospaced())
                    .textSelection(.enabled)
            }
            Button(c3Link.boardId == board.id && c3Link.state == .connecting ? "연결 중" : "지금 연결") {
                studio.reconnectC3(board.id)
            }
            .buttonStyle(DeskButtonStyle(selected: c3Link.boardId == board.id && c3Link.state == .online, expand: true))
            .disabled(c3Link.state == .connecting || !board.link.shoots)
            if !volunteerLock {
                Button("로닌 스캔") {
                    Task { await studio.scanRoninGimbals(board.id) }
                }
                .buttonStyle(DeskButtonStyle(expand: true))
                ForEach(c3Link.gimbals.prefix(4)) { gimbal in
                    Button("붙이기 · \(gimbal.name)") {
                        Task { await studio.pairRoninGimbal(name: gimbal.name, id: gimbal.id, boardId: board.id) }
                    }
                    .buttonStyle(DeskButtonStyle(selected: board.gimbalName == gimbal.name, expand: true))
                }
                // 시선고정=리셋(지금 각을 기본 0으로). 제자리는 그 위치 복귀.
                Button("시선고정·리셋") {
                    lockRoninGaze(board.id)
                }
                .buttonStyle(DeskButtonStyle(selected: true, expand: true))
                .accessibilityLabel("시선고정 리셋. 지금 각을 기본으로 두고 제자리 복귀 기준으로 삼습니다.")
            }
            Text("요 \(Int(rollYaw))°")
                .font(.caption2)
            Slider(value: Binding(get: { rollYaw }, set: { next in
                sendRoninRoll(next, board: board)
            }), in: -StageAxisLimits.softYawHalf()...StageAxisLimits.softYawHalf(), step: 1)
            // soft/hard UI — RS·SC·Osmo 공통 Store에 반영.
            if !volunteerLock {
                RoninDeviceSettingsPanel(studio: studio, board: board)
                RoninAngleTrustRows(trust: roninTrustBinding(board.id), homeGap: roninAngles[board.id]?.homeGap)
                    .font(.caption)
                    .buttonStyle(DeskButtonStyle(expand: true))
                BoardFirmwareRow(socket: c3Bag.socket(for: board.id), board: board) { studio.reconnectC3(board.id) }
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }

    private func lightCompactSettings(_ board: C3BoardRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if !volunteerLock {
                TextField("이름", text: Binding(get: { board.name }, set: { studio.renameC3(board.id, $0) }))
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
            }
            Text("\(board.socketHost):82 · \(c3OnlineText(for: board).label)")
                .font(.caption2.weight(.semibold))
            Button(c3Link.boardId == board.id && c3Link.state == .connecting ? "연결 중" : "지금 연결") {
                studio.reconnectC3(board.id)
            }
            .buttonStyle(DeskButtonStyle(selected: c3Link.boardId == board.id && c3Link.state == .online, expand: true))
            .disabled(c3Link.state == .connecting || !board.link.shoots)
            if !volunteerLock {
                BoardFirmwareRow(socket: c3Bag.socket(for: board.id), board: board) { studio.reconnectC3(board.id) }
            }
            Text("밝기·색은 아래 조종칸")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }

    /// 하단: 고정캠=미리보기, PTZ·로닌=조종판, 조명=울란지 제어. 스크롤 없음.
    private var bottomStage: some View {
        Group {
            switch sideTab {
            case .fixedCam:
                liveStrip
            case .ptz:
                Group {
                    if case .ptz(let id) = pick,
                       let camera = studio.profile.ptzCameras.first(where: { $0.id == id }) {
                        ptzControlStage(camera)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        Text("왼쪽에서 PTZ를 고르면 아래에 조종판이 열립니다.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(12)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
                .padding(1)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(panel)
                .overlay(alignment: .top) { Rectangle().fill(line).frame(height: 1) }
                .clipped()
            case .ronin:
                Group {
                    if let board = selectedRoninBoard() {
                        roninControlStage(board)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        Text("왼쪽에서 로닌 보드를 고르면 아래에 조종판이 열립니다.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(12)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
                .padding(1)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(panel)
                .overlay(alignment: .top) { Rectangle().fill(line).frame(height: 1) }
                .clipped()
            case .light:
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 8) {
                        if case .c3(let id) = pick,
                           let board = studio.profile.c3Boards.first(where: { $0.id == id && $0.duty == .light }) {
                            lightControlStage(board)
                        } else {
                            Text("왼쪽에서 조명 보드를 고르면 아래에 울란지 제어가 열립니다.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(12)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(panel)
                .overlay(alignment: .top) { Rectangle().fill(line).frame(height: 1) }
                .clipped()
            }
        }
    }

    private func padStatus(forOnline online: Bool) -> (String, PadStatusKind) {
        if padMoving { return ("이동 중", .moving) }
        if padFailed { return ("실패", .failed) }
        if online { return ("연결됨", .connected) }
        return ("오프라인", .idle)
    }

    /// 로닌 패드: C3 Wi‑Fi 와 짐벌 BLE 를 구분해 표시.
    /// BLE 붙음은 `bleLinked` 만 신뢰(pairedName/저장 이름만으로 오인 금지 — 링크점검 요지).
    /// OLED 1.0.101 `limitHome`/`limitHomeCool` → 칩 「한계→홈」(추정각 리셋은 sync에서).
    private func roninBlePadStatus(for board: C3BoardRecord) -> (String, PadStatusKind) {
        let sock = c3Bag.socket(for: board.id)
        let online = sock.state == .online
        if online, sock.limitHome || sock.limitHomeCool {
            let kind = sock.limitHomeKind == 2 ? "hard" : "soft"
            return ("한계→홈(\(kind))", .moving)
        }
        if padMoving { return ("이동 중", .moving) }
        if padFailed { return ("실패", .failed) }
        if online && sock.bleLinked {
            let bleName = sock.pairedName.isEmpty ? board.gimbalName : sock.pairedName
            let label = bleName.isEmpty ? "BLE 붙음" : "BLE \(bleName)"
            return (label, .connected)
        }
        if online {
            return ("Wi‑Fi만 · BLE 없음", .failed)
        }
        return ("오프라인", .idle)
    }

    /// FW softHome(limitHome/cool) 시 앱 추정각을 0으로(적분↔홈 불일치 방지).
    private func syncRoninLimitHomeEstimate(for board: C3BoardRecord) {
        let sock = c3Bag.socket(for: board.id)
        guard sock.limitHome || sock.limitHomeCool else { return }
        yaw = 0
        pitch = 0
        rollYaw = 0
        changeRoninAngle(board.id) { $0.autoReturnedHome() }
    }

    private func ptzControlStage(_ camera: PtzRecord) -> some View {
        let pose = ptzPose[camera.id] ?? PtzPose()
        let online = ptzOnline.contains(camera.id)
        let status = padStatus(forOnline: online)
        let scenes = Array(PtzScene.ten(camera.scenes).prefix(9))
        // 가로: 패드(+속도) 바로 옆에 고정 3×3 — 중열 그리드 비율 26.83%.
        return GeometryReader { geo in
            let gridW = geo.size.width * TargetLayoutMetrics.gridOfCenter
            let fanW = max(1, geo.size.width - gridW)
            HStack(alignment: .top, spacing: 0) {
                ptzPad(camera, status: status)
                    .frame(width: fanW, height: geo.size.height)
                FixedPresetBesidePad(
                    scenes: scenes,
                    selectedScene: ptzSelectedScene[camera.id],
                    twoStep: ptzTwoStep,
                    volunteerLock: volunteerLock,
                    enabled: true,
                    onSelectScene: { ptzSelectedScene[camera.id] = $0 },
                    onRecallScene: { recallPtzSelected(camera) },
                    onSaveScene: volunteerLock ? nil : {
                        let number = ptzSelectedScene[camera.id] ?? 1
                        let current = ptzPose[camera.id] ?? PtzPose()
                        Task { await studio.savePtzScene(camera.id, number: number, pan: current.yaw, tilt: current.pitch, zoom: current.zoom) }
                    },
                    onRenameScene: volunteerLock ? nil : { number, name in
                        sceneRenameIsRonin = false
                        askSceneRenameNumber = number
                        sceneRenameDraft = name
                    }
                )
                .frame(width: gridW, height: geo.size.height)
            }
        }
        .accessibilityLabel("PTZ 조종 \(camera.name) 팬 \(Int(pose.yaw)) 틸트 \(Int(pose.pitch))")
    }

    private func ptzPad(_ camera: PtzRecord, status: (String, PadStatusKind)) -> some View {
        // 준 피드백: PTZ는 기존 원형 패드 유지(부채 Force 방식은 느려서 비적합). 부채는 로닌만.
        PtzControlPad(
            title: "PTZ · \(camera.name)",
            speedTier: $ptzSpeedTier,
            zoom: Binding(
                get: { ptzPose[camera.id]?.zoom ?? 0 },
                set: { setPose(camera.id, zoom: $0) }
            ),
            focus: Binding(
                get: { ptzFocus[camera.id] ?? 0.5 },
                set: { ptzFocus[camera.id] = $0 }
            ),
            iris: Binding(
                get: { ptzIris[camera.id] ?? 0.5 },
                set: { ptzIris[camera.id] = $0 }
            ),
            statusText: status.0,
            statusKind: status.1,
            heldDirection: padHeldDirection,
            onNudge: { pan, tilt, speed in
                padHeldDirection = PadDir.allCases.first { $0.pan == pan && $0.tilt == tilt }?.rawValue
                padMoving = true
                padFailed = false
                steer(camera, pan: pan * speed, tilt: tilt * speed, zoom: 0)
            },
            onStop: {
                padHeldDirection = nil
                let wasMoving = padMoving
                padMoving = false
                stopBankMotion()
                halt(camera)
                if wasMoving {
                    persistPtzAimAfterStop(camera)
                }
            },
            onHome: {
                // 제자리=시선고정으로 둔 기본 위치 복귀(상대 0). 기계 홈/리셋 아님.
                padMoving = true
                setPose(camera.id, yaw: 0, pitch: 0)
                sendAbsolute(camera)
                padMoving = false
                studio.note("제자리 · 기본 시선으로 복귀")
            },
            onZoomChanged: { value in
                setPose(camera.id, zoom: value)
                sendZoomOnly(camera)
            },
            onZoomHold: { dir in
                padMoving = true
                padFailed = false
                let amount = (SpeedTier(rawValue: ptzSpeedTier) ?? .normal).amount
                steer(camera, pan: 0, tilt: 0, zoom: Double(dir) * amount)
            },
            onZoomStop: {
                padMoving = false
                halt(camera)
            },
            onFocusHold: { dir in
                Task { _ = await Visca.focus(host: camera.host, port: UInt16(camera.viscaPort), direction: dir) }
            },
            onFocusStop: {
                Task { _ = await Visca.focus(host: camera.host, port: UInt16(camera.viscaPort), direction: 0) }
            },
            onIrisStep: { dir in
                Task { _ = await Visca.iris(host: camera.host, port: UInt16(camera.viscaPort), direction: dir) }
            },
            onIrisAuto: {
                Task { _ = await Visca.iris(host: camera.host, port: UInt16(camera.viscaPort), direction: 0, auto: true) }
            },
            volunteerLock: volunteerLock
        )
        .onChange(of: studio.ptzRecallTick) { _ in
            guard let aim = studio.ptzLive[camera.id] else { return }
            setPose(camera.id, yaw: aim.pan, pitch: aim.tilt, zoom: aim.zoom)
        }
        .task(id: camera.id) {
            // 다음 시작=저장된 시선고정(상대 0 + homeZoom).
            let spot = studio.stageSpot(for: camera.id)
            setPose(camera.id, yaw: 0, pitch: 0, zoom: spot.homeZoom)
            sendAbsolute(camera)
            await refreshPtz(camera)
        }
    }

    private func roninControlStage(_ board: C3BoardRecord) -> some View {
        let status = roninBlePadStatus(for: board)
        return GeometryReader { geo in
            let gridW = geo.size.width * TargetLayoutMetrics.gridOfCenter
            let fanW = max(1, geo.size.width - gridW)
            HStack(alignment: .top, spacing: 0) {
            roninPad(board, status: status)
                .frame(width: fanW, height: geo.size.height)
            FixedPresetBesidePad(
                scenes: roninScenes,
                selectedScene: roninSelectedScene,
                twoStep: roninTwoStep,
                volunteerLock: volunteerLock,
                enabled: true,
                onSelectScene: { roninSelectedScene = $0 },
                onRecallScene: { recallRoninSelected() },
                onSaveScene: volunteerLock ? nil : {
                    saveRoninScene(board)
                },
                onRenameScene: volunteerLock ? nil : { number, name in
                    sceneRenameIsRonin = true
                    askSceneRenameNumber = number
                    sceneRenameDraft = name
                }
            )
            .frame(width: gridW, height: geo.size.height)
            }
        }
    }

    private func roninPad(_ board: C3BoardRecord, status: (String, PadStatusKind)) -> some View {
        // RS2=줌 있음, SC=줌 자리만(showZoom false). 부채+틸트는 공통.
        let canZoom = board.boardSlot == .oled && !volunteerLock
        return StageFanControl(
            title: "로닌 · \(board.listTitle)",
            speedTier: $roninSpeedTier,
            statusText: uiTargetMock ? "연결됨" : status.0,
            statusKind: uiTargetMock ? .connected : status.1,
            softPanHalfDegrees: StageAxisLimitsStore.shared.softPanHalf,
            softTiltUpDegrees: StageAxisLimitsStore.shared.softTiltUp,
            softTiltDownDegrees: StageAxisLimitsStore.shared.softTiltDown,
            showZoom: canZoom || uiTargetMock,
            compactChrome: true,
            angleReadout: roninAngleReadout(board.id),
            showFocus: false,
            showIris: false,
            volunteerLock: volunteerLock,
            onNudge: { pan, tilt, _ in
                padHeldDirection = nil
                padMoving = true
                padFailed = false
                steerRoninAbsolute(
                    panNorm: pan, tiltNorm: tilt, rollNorm: 0,
                    panActive: true, tiltActive: true, rollActive: false
                )
            },
            onAxes: { pan, tilt, roll, _, panActive, tiltActive, rollActive in
                // TF118: 사다리꼴=홈 기준 절대각. rate 적분 드리프트 금지.
                padHeldDirection = nil
                padMoving = true
                padFailed = false
                steerRoninAbsolute(
                    panNorm: pan, tiltNorm: tilt, rollNorm: roll,
                    panActive: panActive, tiltActive: tiltActive, rollActive: rollActive
                )
            },
            onYawHold: { sign in
                padHeldDirection = nil
                padMoving = true
                padFailed = false
                steerRoninAbsolute(
                    panNorm: 0, tiltNorm: 0, rollNorm: sign,
                    panActive: false, tiltActive: false, rollActive: true
                )
            },
            onStop: {
                padHeldDirection = nil
                let wasMoving = padMoving
                padMoving = false
                ptzSent = .distantPast
                roninRateSent = .distantPast
                roninZoomSent = .distantPast
                stopBankMotion()
                noteRoninStopped()
                let id = board.id
                Task { await studio.stopRonin(boardId: id, quiet: true) }
                if wasMoving {
                    keepRoninAngleAfterStop(board.id)
                }
            },
            onHome: {
                // 제자리=시선고정 기본 복귀. 기계 home 리셋·soft 홈 재설정 금지.
                returnRoninAbsoluteHome(boardId: board.id, reason: "제자리", unlockMotors: false)
            },
            onUnlock: {
                // 보조: 잠김 후 수동 prepare. 사다리꼴은 한계정지, 이 버튼만 홈.
                returnRoninAbsoluteHome(boardId: board.id, reason: "잠금 해제", unlockMotors: true)
            },
            onZoomHold: { dir in
                guard canZoom else { return }
                let now = Date()
                if now.timeIntervalSince(roninZoomSent) < roninZoomThrottle { return }
                roninZoomSent = now
                padMoving = true
                let tier = SpeedTier(rawValue: roninSpeedTier) ?? .normal
                // TF118: 줌 기본↑ · 속도단(amount) 배율 유지.
                let step = Int((Double(dir) * tier.zoomHoldBase * tier.amount / 0.5).rounded())
                Task(priority: .userInitiated) {
                    await studio.zoomRonin(speed: step, boardId: board.id, quiet: true)
                }
            },
            onZoomStop: {
                guard canZoom else { return }
                roninZoomSent = .distantPast
                Task(priority: .userInitiated) {
                    await studio.zoomRonin(speed: 0, boardId: board.id, quiet: true)
                }
            }
        )
        .task(id: board.id) {
            // prepare 는 60초 디바운스(매 등장 stop+prepare → BLE 끊김 방지).
            await studio.prepareRonin(boardId: board.id, quiet: true)
            await studio.refreshRoninBleStatus(boardId: board.id)
            await MainActor.run {
                // 다른 로닌을 보고 와도 이 로닌의 각도는 그대로입니다. 처음이면 0 에서 시작하되 「모름」입니다.
                showKeptRoninAngle(board.id)
                syncRoninLimitHomeEstimate(for: board)
            }
            await confirmRoninAngle(board.id)
            if roninKeeper(board.id).needsReport { watchRoninAngle(board.id) }
            // status: 평소 30s, 각도를 모르면 2s. 홀드/한계홈 때는 0.8s로 limitHome 동기화(폭주 금지).
            while !Task.isCancelled {
                let sock = c3Bag.socket(for: board.id)
                let hot = padMoving || sock.limitHome || sock.limitHomeCool
                try? await Task.sleep(nanoseconds: hot ? 800_000_000 : (roninNeedsReport(board.id) ? 2_000_000_000 : 30_000_000_000))
                if padMoving && !sock.limitHome && !sock.limitHomeCool {
                    // 홀드 중·한계 아니면 status 스킵(라디오 경쟁↓). 한계홈이면 폴링.
                    continue
                }
                await studio.refreshRoninBleStatus(boardId: board.id)
                await MainActor.run { syncRoninLimitHomeEstimate(for: board) }
                await confirmRoninAngle(board.id)
            }
        }
    }

    /// 하단 조명 조종: 울란지 2대면 옆으로 나란히.
    private func lightControlStage(_ board: C3BoardRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("울란지 · \(board.listTitle)")
                    .font(.subheadline.weight(.semibold))
                Text(c3OnlineText(for: board).label)
                    .font(.caption.weight(.semibold))
                Spacer(minLength: 0)
                Button("스캔") {
                    Task { await studio.scanUlanziLights(board.id) }
                }
                .buttonStyle(DeskButtonStyle())
            }
            Text("울란지마다 밝기·색·자리를 따로 둡니다. 묶음 조작은 없습니다.")
                .font(.caption2)
                .foregroundStyle(.secondary)
            if !c3Link.gimbals.isEmpty {
                HStack(spacing: 6) {
                    ForEach(c3Link.gimbals) { light in
                        Button("붙이기 · \(light.name)") {
                            Task { await studio.pairUlanziLight(board.id, name: light.name, id: light.id) }
                        }
                        .buttonStyle(DeskButtonStyle(selected: c3Link.savedLights.contains(where: { $0.name == light.name })))
                    }
                }
            }
            let lights = c3Bag.socket(for: board.id).savedLights
            if lights.isEmpty {
                Text("저장된 울란지가 없습니다. 스캔 후 붙이거나 보드가 예전에 저장한 2대를 기다리세요.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(lights) { light in
                        lightUnitPane(board.id, light)
                            .id(light.id)
                    }
                }
            }
        }
    }

    private func lightUnitPane(_ boardId: UUID, _ light: SavedLight) -> some View {
        // 칸 번호가 아니라 BLE id 로 상태를 나눠, 두 슬라이더가 같이 움직이지 않게 합니다.
        let key = lightKey(boardId, light)
        return VStack(alignment: .leading, spacing: 4) {
            Text("\(light.index + 1)번 · \(light.name)")
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            Text("밝기 \(Int(lightLevel[key] ?? 40))")
                .font(.caption2)
            Slider(value: Binding(
                get: { lightLevel[key] ?? 40 },
                set: { lightLevel[key] = $0; queueLight(boardId, light: light) }
            ), in: 0...100, step: 1)
            Text("색온도 \(Int(lightKelvin[key] ?? 4500))K")
                .font(.caption2)
            Slider(value: Binding(
                get: { lightKelvin[key] ?? 4500 },
                set: { lightKelvin[key] = $0; queueLight(boardId, light: light) }
            ), in: 2700...6500, step: 100)
            Toggle(isOn: Binding(
                get: { lightOnByKey[key] ?? true },
                set: { next in
                    lightOnByKey[key] = next
                    Task {
                        await studio.setLight(
                            boardId,
                            index: light.index,
                            lightId: light.id,
                            name: light.name,
                            brightness: Int(lightLevel[key] ?? 40),
                            kelvin: Int(lightKelvin[key] ?? 4500),
                            on: next
                        )
                    }
                }
            )) {
                Text(lightOnByKey[key] ?? true ? "켜짐" : "꺼짐")
                    .font(.caption2)
            }
            .toggleStyle(.switch)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    private var selectedMark: String? {
        switch pick {
        case .olimex: return nil
        case .c3(let id): return id.uuidString
        case .camera(let id): return id
        case .ptz(let id): return id.uuidString
        }
    }

    /// 무대에 그릴 울란지 대(저장 2대면 2개). 보드 자리 기준으로 옆으로 벌립니다.
    private var stageLightUnits: [(id: String, name: String, boardId: UUID, index: Int)] {
        var rows: [(id: String, name: String, boardId: UUID, index: Int)] = []
        for board in studio.profile.c3Boards where board.duty == .light {
            let lights = c3Bag.socket(for: board.id).savedLights
            if lights.isEmpty {
                rows.append((id: board.id.uuidString, name: board.name, boardId: board.id, index: 0))
            } else {
                for light in lights {
                    let unitId = light.id.isEmpty
                        ? "\(board.id.uuidString)-\(light.index)"
                        : "\(board.id.uuidString)-\(light.id.lowercased())"
                    rows.append((id: unitId, name: light.name, boardId: board.id, index: light.index))
                }
            }
        }
        return rows
    }

    private var floor: some View {
        FloorPlan(
            gimbal: studio.roninC3,
            gimbals: studio.profile.c3Boards.filter { $0.duty == .ronin },
            cameras: link.cameras,
            meters: cameraMeters,
            selected: selectedMark,
            lens: LensLook(name: fov),
            // 화각 부채 = 실기 시선. liveYaw는 홈 기준 상대각(패드와 동일 부호).
            liveYaw: yaw,
            livePitch: pitch,
            camerasOnline: link.state == .online,
            liveC3: c3Link.state == .online ? c3Link.boardId : nil,
            onMoveCamera: { id, x, y in cameraMeters[id] = CGPoint(x: x, y: y) },
            onMoveGimbal: { id, x, y in studio.moveStage(deviceId: id, x: x, y: y) },
            ptz: studio.profile.ptzCameras,
            ptzPose: ptzPose,
            ptzOnline: ptzOnline,
            onMovePtz: { id, x, y in studio.moveStage(deviceId: id, x: x, y: y) },
            onAim: { id, heading in aimOnStage(id, heading: heading) },
            camRecording: camRecording,
            lightUnits: stageLightUnits,
            lightMeters: lightMeters,
            onMoveLight: { id, x, y in lightMeters[id] = CGPoint(x: x, y: y) }
        )
        .overlay(alignment: .topLeading) {
            // slim 칩(H12 V8). 무대 아이콘·오프라인 라벨과 겹치지 않게 모서리만.
            Button {
                showLayoutSettings = true
            } label: {
                Label("배치 설정", systemImage: "gearshape")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(DeskButtonStyle(slim: true))
            .padding(.leading, 6)
            .padding(.top, 6)
            .accessibilityLabel("배치 설정")
        }
        .onChange(of: link.tallyNote) { note in
            if !note.isEmpty { studio.note(note) }
        }
        .background(canvas)
    }

    private var liveStrip: some View {
        // 선택 장치 1대 우선. 소스 없으면 정직하게 「없음」.
        let selectedId: String? = {
            if case .camera(let id) = pick { return id }
            return nil
        }()
        let focusCam = selectedId.flatMap { id in link.cameras.first(where: { $0.id == id }) }
        let playing = link.cameras.filter { liveReady[$0.id] != nil }
        return VStack(alignment: .leading, spacing: 8) {
            if link.state != .online {
                Text("올리멕스 미연결 · 미리보기 없음")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if let focusCam {
                if let url = liveReady[focusCam.id] {
                    LivePicture(title: focusCam.name, url: url, recording: camRecording.contains(focusCam.id))
                } else {
                    Text("\(focusCam.name) · 소스 없음(오프라인/미리보기 없음)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StudioPalette.fail)
                }
                if playing.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(playing.filter { $0.id != focusCam.id }) { camera in
                                if let url = liveReady[camera.id] {
                                    LivePicture(title: camera.name, url: url, recording: camRecording.contains(camera.id))
                                }
                            }
                        }
                    }
                }
            } else if playing.isEmpty {
                Text("실시간 그림 없음 · 선택 장치 미리보기 대기")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(playing) { camera in
                            if let url = liveReady[camera.id] {
                                LivePicture(title: camera.name, url: url, recording: camRecording.contains(camera.id))
                            }
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .frame(height: {
            if link.state != .online { return 44.0 }
            if let focusCam, liveReady[focusCam.id] != nil { return 360.0 }
            if focusCam != nil { return 56.0 }
            return playing.isEmpty ? 44.0 : 360.0
        }())
        .background(panel)
        .overlay(alignment: .top) { Rectangle().fill(line).frame(height: 1) }
        .task(id: link.cameras.map(\.id).joined(separator: ",")) { await probeLive() }
    }

    private func probeLive() async {
        var next: [String: URL] = [:]
        #if os(macOS)
        if link.state == .online {
            for camera in link.cameras {
                let safe = camera.id.replacingOccurrences(of: ":", with: "")
                let candidates = [camera.id, safe, camera.name.replacingOccurrences(of: " ", with: "")]
                for name in candidates {
                    guard let url = URL(string: "http://127.0.0.1:8888/\(name)/index.m3u8") else { continue }
                    var request = URLRequest(url: url)
                    request.timeoutInterval = 1.2
                    if let (_, response) = try? await URLSession.shared.data(for: request),
                       let http = response as? HTTPURLResponse, http.statusCode == 200 {
                        next[camera.id] = url
                        break
                    }
                }
            }
        }
        #endif
        liveReady = next
    }

    /// 오른쪽: 촬영기법(이동·뮤뱅). 고정9는 패드 옆. 설정은 왼쪽 기기 박스.
    private var inspector: some View {
        VStack(spacing: 0) {
            switch sideTab {
            case .ptz:
                if case .ptz(let id) = pick,
                   let camera = studio.profile.ptzCameras.first(where: { $0.id == id }) {
                    ptzMusicBank(camera)
                } else {
                    bankPlaceholder("왼쪽에서 PTZ를 고르세요.")
                }
            case .ronin:
                if let board = selectedRoninBoard() {
                    roninMusicBank(board)
                } else {
                    bankPlaceholder("왼쪽에서 로닌을 고르세요.")
                }
            case .fixedCam, .light:
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(sideTab == .fixedCam ? "고정캠" : "조명")
                            .font(.headline.weight(.bold))
                        Text("설정은 왼쪽 연결 기기 안입니다. 촬영기법은 PTZ·로닌 탭에서 씁니다.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if case .camera(let camId) = pick,
                           let camera = link.cameras.first(where: { $0.id == camId }) {
                            cameraInspector(camera)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        // 배경·테두리는 바깥 서류철 한 판이 담당합니다.
        .alert("장면 이름", isPresented: Binding(
            get: { askSceneRenameNumber != nil },
            set: { if !$0 { askSceneRenameNumber = nil } }
        )) {
            TextField("이름", text: $sceneRenameDraft)
            Button("저장") {
                guard let number = askSceneRenameNumber else { return }
                let name = sceneRenameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                if sceneRenameIsRonin {
                    if let idx = roninScenes.firstIndex(where: { $0.number == number }) {
                        roninScenes[idx].name = name.isEmpty ? "로닌 \(number)" : name
                    }
                } else if case .ptz(let id) = pick {
                    studio.renamePtzScene(id, number: number, name: name.isEmpty ? "장면 \(number)" : name)
                }
                askSceneRenameNumber = nil
            }
            Button("취소", role: .cancel) { askSceneRenameNumber = nil }
        }
    }

    private func bankPlaceholder(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("촬영 기법")
                .font(.headline.weight(.bold))
            Text("고정9는 패드 옆 · 오른쪽은 이동·뮤뱅")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            LogList()
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func ptzMusicBank(_ camera: PtzRecord) -> some View {
        VStack(spacing: 0) {
            MusicBankPanel(
                mode: $ptzBankMode,
                twoStep: $ptzTwoStep,
                skills: PtzWalkSkill.allCases.map(\.row),
                skillCaption: "PTZ · 소프트 워킹 \(PtzWalkSkill.allCases.count)",
                selectedSkill: ptzSelectedSkill[camera.id],
                selectedMove: ptzSelectedMove[camera.id],
                recalling: bankRunning,
                volunteerLock: volunteerLock,
                enabled: true,
                onSelectSkill: { ptzSelectedSkill[camera.id] = $0 },
                onRunSkill: { runPtzSkill(camera, skillId: $0) },
                onSelectMove: { ptzSelectedMove[camera.id] = $0 },
                onRunMove: { runPtzMove(camera, moveId: $0) },
                onStop: {
                    stopBankMotion()
                    halt(camera)
                }
            )
            LogList()
                .frame(maxHeight: 120)
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
        }
    }

    private func roninMusicBank(_ board: C3BoardRecord) -> some View {
        VStack(spacing: 0) {
            MusicBankPanel(
                mode: $roninBankMode,
                twoStep: $roninTwoStep,
                skills: RoninWalkSkill.allCases.map(\.row),
                skillCaption: "로닌 · MV \(RoninWalkSkill.allCases.count) · soft±45 · 연계",
                selectedSkill: roninSelectedSkill,
                selectedMove: roninSelectedMove,
                recalling: bankRunning,
                volunteerLock: volunteerLock,
                enabled: true,
                onSelectSkill: { roninSelectedSkill = $0 },
                onRunSkill: { runRoninSkill(board, skillId: $0) },
                onSelectMove: { roninSelectedMove = $0 },
                onRunMove: { runRoninMove(board, moveId: $0) },
                onStop: {
                    stopBankMotion()
                    noteRoninStopped()
                    yaw = 0
                    pitch = 0
                    // 정지=기본 시선 복귀. 기계 home 리셋은 쓰지 않음.
                    queueRonin(yaw: 0, pitch: 0, home: false)
                },
                hideChrome: true
            )
        }
    }

    private func stopBankMotion() {
        let wasRunning = bankRunning
        ptzSequenceTask?.cancel()
        bankRunning = false
        padMoving = false
        let boardId = selectedRoninId
        if wasRunning, let boardId { keepRoninAngleAfterStop(boardId) }
        Task {
            await studio.stopRonin(boardId: boardId, quiet: true)
            if let boardId {
                await studio.zoomRonin(speed: 0, boardId: boardId, quiet: true)
            }
        }
    }

    private func recallPtzSelected(_ camera: PtzRecord) {
        let number = ptzSelectedScene[camera.id] ?? 1
        let saved = PtzScene.ten(camera.scenes).first { $0.number == number }
        guard let saved, saved.saved else {
            studio.note("장면 \(number) 은 아직 저장되지 않았습니다.")
            return
        }
        setPose(camera.id, yaw: saved.pan, pitch: saved.tilt, zoom: saved.zoom)
        Task { _ = await studio.recallPtzScene(camera.id, number: number) }
    }

    private func recallRoninSelected() {
        let scene = roninScenes.first { $0.number == roninSelectedScene }
        guard let scene, scene.saved else {
            studio.note("로닌 장면 \(roninSelectedScene) 은 아직 저장되지 않았습니다.")
            return
        }
        if roninMustWait() { return }
        let clamped = StageAxisLimits.clampPose(pan: scene.pan, tilt: scene.tilt)
        if abs(clamped.pan - scene.pan) > 0.5 || abs(clamped.tilt - scene.tilt) > 0.5 {
            studio.note("고정 \(scene.number) · soft 한계로 잘라 호출")
        }
        yaw = clamped.pan
        pitch = clamped.tilt
        queueRonin(yaw: yaw, pitch: pitch)
    }

    private func runPtzSkill(_ camera: PtzRecord, skillId: Int) {
        guard let skill = PtzWalkSkill(rawValue: skillId) else { return }
        stopBankMotion()
        if skill.isHomeWide {
            setPose(camera.id, yaw: 0, pitch: 0, zoom: 0)
            sendAbsolute(camera)
            studio.note("PTZ 스킬 · \(skill.title)")
            return
        }
        if skill.isCloseLock {
            setPose(camera.id, zoom: 1)
            sendZoomOnly(camera)
            studio.note("PTZ 스킬 · \(skill.title)")
            return
        }
        bankRunning = true
        padMoving = true
        let start = ptzPose[camera.id] ?? PtzPose()
        ptzSequenceTask = Task {
            let end = Date().addingTimeInterval(skill.duration)
            let mid = Date().addingTimeInterval(skill.duration * 0.5)
            var flip = false
            let tickNs = UInt64(max(0.03, skill.tick) * 1_000_000_000)
            while Date() < end && !Task.isCancelled {
                let now = Date()
                if skill.isOrbit, now >= mid { flip = true }
                var pan = skill.pan
                if skill.reversesPanAtMid, now >= mid { pan = -pan }
                var tilt = skill.isOrbit && flip ? -skill.tilt : skill.tilt
                let pose = ptzPose[camera.id] ?? start
                // 시작각 기준 상대 한계 — 넘기기 직전 해당 축만 멈춥니다.
                let yawDelta = shortestYawDelta(from: start.yaw, to: pose.yaw)
                let pitchDelta = pose.pitch - start.pitch
                if pan > 0, yawDelta >= PtzWalkSkill.yawLimit { pan = 0 }
                if pan < 0, yawDelta <= -PtzWalkSkill.yawLimit { pan = 0 }
                if tilt > 0, pitchDelta >= PtzWalkSkill.pitchLimit { tilt = 0 }
                if tilt < 0, pitchDelta <= -PtzWalkSkill.pitchLimit { tilt = 0 }
                if pan == 0 && tilt == 0 && abs(skill.zoom) < 0.01 {
                    break
                }
                steer(camera, pan: pan, tilt: tilt, zoom: skill.zoom)
                try? await Task.sleep(nanoseconds: tickNs)
            }
            halt(camera)
            persistPtzAimAfterStop(camera)
            bankRunning = false
            padMoving = false
            studio.note("PTZ 스킬 끝 · \(skill.title)")
        }
    }

    private func runPtzMove(_ camera: PtzRecord, moveId: Int) {
        guard let move = StageMovePreset(rawValue: moveId) else { return }
        stopBankMotion()
        bankRunning = true
        padMoving = true
        ptzSequenceTask = Task {
            let end = Date().addingTimeInterval(move.duration)
            var flip = false
            while Date() < end && !Task.isCancelled {
                let tilt = move.isArc ? (flip ? -move.tilt : move.tilt) : move.tilt
                steer(camera, pan: move.pan, tilt: tilt, zoom: 0)
                if move.isArc { flip.toggle() }
                try? await Task.sleep(nanoseconds: move.isArc ? 350_000_000 : 90_000_000)
            }
            halt(camera)
            bankRunning = false
            padMoving = false
            studio.note("이동 끝 · \(move.title)")
        }
    }

    private func runRoninSkill(_ board: C3BoardRecord, skillId: Int) {
        guard let skill = RoninWalkSkill(rawValue: skillId) else { return }
        if !skill.isHomeWide, roninMustWait() { return }
        stopBankMotion()
        let canZoom = board.boardSlot == .oled
        if skill.needsFocusWheelZoom, !canZoom {
            studio.note("\(skill.title): SC 줌은 자리만 있습니다. 팬·틸트만 실행합니다.")
        }
        let panSoft = StageAxisLimits.softPanHalf()
        let tiltUp = StageAxisLimits.softTiltUp()
        let tiltDown = StageAxisLimits.softTiltDown()
        let panBlocked = (skill.panDps > 0 && yaw >= panSoft - 2) || (skill.panDps < 0 && yaw <= -(panSoft - 2))
        let tiltBlocked = (skill.tiltDps > 0 && pitch >= tiltUp - 2) || (skill.tiltDps < 0 && pitch <= -(tiltDown - 2))
        let zoomOnly = abs(skill.zoom) > 0.01 && abs(skill.panDps) < 0.01 && abs(skill.tiltDps) < 0.01
        if panBlocked && tiltBlocked && !zoomOnly && !skill.isHomeWide && !skill.isCloseLock {
            studio.note("\(skill.title) 스킵 · soft 한계(클램프)")
            return
        }
        bankRunning = true
        padMoving = true
        let boardId = board.id
        ptzSequenceTask = Task {
            let start = Date()
            let end = start.addingTimeInterval(skill.duration)
            let mid = start.addingTimeInterval(skill.duration * 0.5)
            let q1 = start.addingTimeInterval(skill.duration * 0.25)
            let q3 = start.addingTimeInterval(skill.duration * 0.75)
            var flip = false
            var zigFlip = false
            let tickNs = UInt64(max(0.04, skill.tick) * 1_000_000_000)
            var zoomSentAt = Date.distantPast
            let zoomKeepalive: TimeInterval = 0.40
            var homedForLimit = false

            func zoomSpeedNow() -> Int {
                let factor: Double
                if skill.reversesZoomAtMid {
                    factor = Date() >= mid ? -skill.zoom : skill.zoom
                } else if let pulsed = skill.zoomAfterHalf, Date() >= mid {
                    factor = pulsed
                } else if skill.isHomeWide {
                    factor = -0.85
                } else if skill.isCloseLock {
                    factor = 0.85
                } else {
                    factor = skill.zoom
                }
                return Int((factor * 700).rounded())
            }

            func keepZoom(force: Bool = false) async {
                guard canZoom else { return }
                let speed = zoomSpeedNow()
                guard speed != 0 else { return }
                let now = Date()
                if force || now.timeIntervalSince(zoomSentAt) >= zoomKeepalive {
                    zoomSentAt = now
                    await studio.zoomRonin(speed: speed, boardId: boardId, quiet: true)
                }
            }

            /// soft 근접 → 해당 스킬 정지(한계 정지). 사다리꼴과 같이 자동홈 강제 안 함.
            @MainActor func stopAtLimit(_ reason: String) async {
                guard !homedForLimit else { return }
                homedForLimit = true
                await studio.stopRonin(boardId: boardId, quiet: true)
                if canZoom { await studio.zoomRonin(speed: 0, boardId: boardId, quiet: true) }
                if !Task.isCancelled { keepRoninAngleAfterStop(boardId) }
                await studio.note("한계 정지 (\(reason))")
            }

            if skill.isHomeWide {
                yaw = 0
                pitch = 0
                rollYaw = 0
                await studio.stopRonin(boardId: boardId, quiet: true)
                queueRonin(yaw: 0, pitch: 0, home: false)
            }

            await keepZoom(force: true)
            await studio.note("로닌 스킬 · \(skill.title)\(canZoom && skill.needsFocusWheelZoom ? " · 포커스휠 줌" : "")")

            while Date() < end && !Task.isCancelled {
                let now = Date()
                if skill.isOrbit, now >= mid { flip = true }
                if skill.zigzagPan {
                    if now >= q3 { zigFlip = true }
                    else if now >= mid { zigFlip = false }
                    else if now >= q1 { zigFlip = true }
                }
                var panRate = skill.panDps
                if skill.reversesPanAtMid, now >= mid { panRate = -panRate }
                if skill.zigzagPan, zigFlip { panRate = -panRate }
                var pitchRate = skill.isOrbit && flip ? -skill.tiltDps : skill.tiltDps
                // 정지해도 각도를 기억하므로 한계 근처에서 시작할 수 있습니다. 안쪽으로 가는 동작은 막지 않습니다.
                if StageAxisLimits.pushesPastSoft(pan: yaw, tilt: pitch, panRate: panRate, tiltRate: pitchRate) {
                    await stopAtLimit(skill.title)
                    break
                }
                if panRate > 0, yaw >= panSoft - 2 { panRate = 0 }
                if panRate < 0, yaw <= -(panSoft - 2) { panRate = 0 }
                if pitchRate > 0, pitch >= tiltUp - 2 { pitchRate = 0 }
                if pitchRate < 0, pitch <= -(tiltDown - 2) { pitchRate = 0 }
                if !skill.isHomeWide, !skill.isCloseLock {
                    if abs(panRate) < 0.01 && abs(pitchRate) < 0.01 && abs(skill.zoom) < 0.01 {
                        break
                    }
                    if abs(panRate) > 0.01 || abs(pitchRate) > 0.01 {
                        steerRoninSkillRate(panDps: panRate, pitchDps: pitchRate, boardId: boardId)
                    }
                }
                await keepZoom()
                try? await Task.sleep(nanoseconds: tickNs)
            }
            await studio.stopRonin(boardId: boardId, quiet: true)
            if canZoom, skill.needsFocusWheelZoom {
                await studio.zoomRonin(speed: 0, boardId: boardId, quiet: true)
            }
            if !homedForLimit {
                if !Task.isCancelled { keepRoninAngleAfterStop(boardId) }
            }
            bankRunning = false
            padMoving = false
            await studio.note(homedForLimit ? "로닌 스킬 중단 · 한계정지" : "로닌 스킬 끝 · \(skill.title)")
        }
    }

    private func runRoninMove(_ board: C3BoardRecord, moveId: Int) {
        guard let move = StageMovePreset(rawValue: moveId) else { return }
        if roninMustWait() { return }
        stopBankMotion()
        let panSoft = StageAxisLimits.softPanHalf()
        let tiltUp = StageAxisLimits.softTiltUp()
        let tiltDown = StageAxisLimits.softTiltDown()
        let panBlocked = (move.pan > 0 && yaw >= panSoft - 2) || (move.pan < 0 && yaw <= -(panSoft - 2))
        let tiltBlocked = (move.tilt > 0 && pitch >= tiltUp - 2) || (move.tilt < 0 && pitch <= -(tiltDown - 2))
        if panBlocked && (abs(move.tilt) < 0.01 || tiltBlocked) {
            studio.note("\(move.title) 스킵 · soft 한계")
            return
        }
        bankRunning = true
        padMoving = true
        let boardId = board.id
        ptzSequenceTask = Task {
            let end = Date().addingTimeInterval(min(move.duration, 4.0))
            var flip = false
            var homedForLimit = false
            while Date() < end && !Task.isCancelled {
                let tiltFrac = move.isArc ? (flip ? -move.tilt : move.tilt) : move.tilt
                if StageAxisLimits.pushesPastSoft(pan: yaw, tilt: pitch, panRate: move.pan, tiltRate: tiltFrac) {
                    await studio.stopRonin(boardId: boardId, quiet: true)
                    if !Task.isCancelled { keepRoninAngleAfterStop(boardId) }
                    homedForLimit = true
                    await studio.note("이동 한계 정지")
                    break
                }
                var panDps = move.pan * 28
                var pitchDps = tiltFrac * 28
                if panDps > 0, yaw >= panSoft - 2 { panDps = 0 }
                if panDps < 0, yaw <= -(panSoft - 2) { panDps = 0 }
                if pitchDps > 0, pitch >= tiltUp - 2 { pitchDps = 0 }
                if pitchDps < 0, pitch <= -(tiltDown - 2) { pitchDps = 0 }
                if abs(panDps) < 0.01 && abs(pitchDps) < 0.01 { break }
                steerRoninSkillRate(panDps: panDps, pitchDps: pitchDps, boardId: boardId)
                if move.isArc { flip.toggle() }
                try? await Task.sleep(nanoseconds: move.isArc ? 350_000_000 : 40_000_000)
            }
            await studio.stopRonin(boardId: boardId, quiet: true)
            if !homedForLimit {
                if !Task.isCancelled { keepRoninAngleAfterStop(boardId) }
            }
            bankRunning = false
            padMoving = false
            await studio.note(homedForLimit ? "이동 중단 · 한계정지" : "이동 끝 · \(move.title)")
        }
    }

    private var olimexInspector: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("올리멕스 · 고프로·액션5", systemImage: "server.rack")
                .font(.headline)
            Text("역할 고프로·액션5")
                .font(.caption.weight(.semibold))
            TextField("기판 이름", text: Binding(get: { studio.profile.olimexName }, set: { studio.renameOlimex($0) }))
                .textFieldStyle(.roundedBorder)
            Text(studio.profile.olimexRegistered ? (link.state == .online ? "온라인" : "오프라인") : "등록 전")
                .font(.caption.weight(.semibold))
            Text("연결 방식 \(link.lane.title)")
            Text("주소 \(shownOlimexAddress)")
                .textSelection(.enabled)
            Text(macBlock(wifi: studio.profile.olimexWifiMac.isEmpty ? link.wifiMac : studio.profile.olimexWifiMac, ethernet: studio.profile.olimexEthMac.isEmpty ? link.ethMac : studio.profile.olimexEthMac, hotspot: studio.profile.olimexApMac.isEmpty ? link.apMac : studio.profile.olimexApMac))
                .font(.caption.monospaced())
                .textSelection(.enabled)
            Text("공유기에서 고정 주소를 예약할 때 이 MAC을 적습니다. 와이파이는 와이파이 MAC, 랜 케이블은 이더넷 MAC 입니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("고프로·액션5만 이 기판입니다. 로닌은 OLED/RMSID C3, 울란지 조명은 S3 입니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("고프로 5 블랙 포함: 카메라 자체 와이파이에 붙이지 않습니다. 올리멕스 블루투스로만 붙습니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func cameraSymbol(_ camera: BoardCamera) -> String {
        let text = (camera.kind + " " + camera.name).lowercased()
        if text.contains("insta") || camera.ble == "CE80" { return "pano" }
        if text.contains("osmo") || camera.ble == "FFF0" { return "video.fill" }
        return "camera.fill"
    }

    private var shownOlimexAddress: String {
        if link.state == .online { return link.endpoint }
        if !studio.profile.olimexLanHost.isEmpty { return "\(studio.profile.olimexLanHost):81" }
        return link.lane.detail
    }

    private func macBlock(wifi: String, ethernet: String, hotspot: String) -> String {
        let wifiText = wifi.isEmpty ? "아직 없음" : wifi
        let ethText = ethernet.isEmpty ? "아직 없음" : ethernet
        let apText = hotspot.isEmpty ? "아직 없음" : hotspot
        return "와이파이 MAC \(wifiText)\n이더넷 MAC \(ethText)\n핫스팟 MAC \(apText)"
    }

    private func c3Inspector(_ board: C3BoardRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(board.listTitle, systemImage: board.duty == .light ? "lightbulb.fill" : "rotate.3d")
                .font(.headline)
            Text("역할 \(board.roleTitle)")
                .font(.caption.weight(.semibold))
            TextField("기판 이름", text: Binding(get: { board.name }, set: { studio.renameC3(board.id, $0) }))
                .textFieldStyle(.roundedBorder)
            Text(board.boardSlot.map { "슬롯 \($0.rawValue) · \($0.boardTitle)" } ?? "슬롯 미정 · \(board.duty.title)")
                .font(.caption)
            Text("\(board.link.title) · \(c3OnlineText(for: board).label) · \(board.socketHost):82")
                .font(.caption.weight(.semibold))
                .textSelection(.enabled)
            Text("와이파이 MAC \(board.wifiMac.isEmpty ? "아직 없음" : board.wifiMac)")
                .font(.caption.monospaced())
                .textSelection(.enabled)
            Text("공유기 고정 주소는 이 와이파이 MAC으로 예약합니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(board.link.c3Detail)
                .font(.caption)
                .foregroundStyle(.secondary)
            Picker("연결", selection: Binding(get: { board.link }, set: { studio.chooseC3Mode(board.id, $0) })) {
                ForEach(BoardLane.c3Choices) { lane in
                    Text(lane.title).tag(lane)
                }
            }
            Button(c3Link.boardId == board.id && c3Link.state == .connecting ? "연결 중" : "지금 연결") {
                studio.reconnectC3(board.id)
            }
            .buttonStyle(DeskButtonStyle(selected: c3Link.boardId == board.id && c3Link.state == .online, expand: true))
            .disabled(c3Link.state == .connecting || !board.link.shoots)
            if board.duty == .ronin {
                let spot = studio.stageSpot(for: board.id)
                Text("로닌 설정 · 프리셋")
                    .font(.subheadline.weight(.semibold))
                Text("로닌은 C3 블루투스로 붙입니다. CAN 배선이 아닙니다. 조종판은 아래 칸입니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(board.gimbalName.isEmpty
                     ? (c3Link.pairedName.isEmpty ? "아직 붙인 로닌 이름이 없습니다." : "붙음 \(c3Link.pairedName)")
                     : "붙일 이름 \(board.gimbalName)\(c3Link.pairedName.isEmpty ? "" : " · 지금 \(c3Link.pairedName)")")
                    .font(.caption.weight(.semibold))
                Button("로닌 블루투스 스캔") {
                    Task { await studio.scanRoninGimbals(board.id) }
                }
                .buttonStyle(DeskButtonStyle(expand: true))
                if c3Link.gimbals.isEmpty {
                    Text("스캔하면 RS·SC 등 로닌 이름이 나옵니다. 오프라인이면 붙인 뒤 바로 스캔합니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(c3Link.gimbals) { gimbal in
                        Button("붙이기 · \(gimbal.name)") {
                            Task { await studio.pairRoninGimbal(name: gimbal.name, id: gimbal.id, boardId: board.id) }
                        }
                        .buttonStyle(DeskButtonStyle(selected: board.gimbalName == gimbal.name || c3Link.pairedName == gimbal.name, expand: true))
                    }
                }
                if !board.gimbalName.isEmpty {
                    Button("저장 이름으로 다시 붙이기") {
                        Task { await studio.pairRoninGimbal(name: board.gimbalName, boardId: board.id) }
                    }
                    .buttonStyle(DeskButtonStyle(expand: true))
                }
                Text("기본 시선 팬 \(Int(spot.homeYaw))°, 틸트 \(Int(spot.homePitch))° · 팬 \(Int(wrapDegrees(spot.homeYaw + yaw)))° · 틸트 \(Int(spot.homePitch + pitch))°")
                    .font(.caption.weight(.semibold))
                Text("요 \(Int(rollYaw))° (롤·팬과 다름)")
                Slider(value: Binding(get: { rollYaw }, set: { next in
                    sendRoninRoll(next, board: board)
                }), in: -30...30, step: 1)
                Text("프리셋")
                    .font(.caption.weight(.semibold))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 6)], spacing: 6) {
                    ForEach(roninScenes) { scene in
                        Button {
                            roninSelectedScene = scene.number
                        } label: {
                            VStack(spacing: 2) {
                                Text("\(scene.number)").font(.caption.weight(.bold))
                                Text(scene.saved ? (scene.name.isEmpty ? "저장됨" : scene.name) : "빈칸")
                                    .font(.caption2)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(6)
                        }
                        .buttonStyle(DeskButtonStyle(selected: roninSelectedScene == scene.number, expand: true))
                    }
                }
                Toggle("2단 조작", isOn: $roninTwoStep)
                    .font(.caption)
                Button("지금 각을 장면 \(roninSelectedScene) 에 저장") {
                    saveRoninScene(board)
                }
                .buttonStyle(DeskButtonStyle(selected: true, expand: true))
                if board.boardSlot == .rmsid {
                    Text("SC 줌은 아직 없습니다. UI·프로토콜 자리만 두었고, 나중에 켭니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button("시선고정·리셋") {
                    lockRoninGaze(board.id)
                }
                .buttonStyle(DeskButtonStyle(selected: true, expand: true))
            } else {
                Text("조명 제어는 아래 칸입니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func lightInspector(_ board: C3BoardRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(board.listTitle, systemImage: "lightbulb.fill")
                .font(.headline)
            Text("역할 \(board.roleTitle)")
                .font(.caption.weight(.semibold))
            TextField("기판 이름", text: Binding(get: { board.name }, set: { studio.renameC3(board.id, $0) }))
                .textFieldStyle(.roundedBorder)
            Text("\(board.link.title) · \(c3OnlineText(for: board).label) · \(board.socketHost):82")
                .font(.caption.weight(.semibold))
                .textSelection(.enabled)
            Text("와이파이 MAC \(board.wifiMac.isEmpty ? "아직 없음" : board.wifiMac)")
                .font(.caption.monospaced())
                .textSelection(.enabled)
            Picker("연결", selection: Binding(get: { board.link }, set: { studio.chooseC3Mode(board.id, $0) })) {
                ForEach(BoardLane.c3Choices) { lane in
                    Text(lane.title).tag(lane)
                }
            }
            Button(c3Link.boardId == board.id && c3Link.state == .connecting ? "연결 중" : "지금 연결") {
                studio.reconnectC3(board.id)
            }
            .buttonStyle(DeskButtonStyle(selected: c3Link.boardId == board.id && c3Link.state == .online, expand: true))
            .disabled(c3Link.state == .connecting || !board.link.shoots)
            Text("울란지 VL120BI·VL200BI 입니다. 밝기·색온도·켜기/끄기는 아래 칸에서 조작합니다. ack true 일 때만 성공입니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if !c3Link.savedLights.isEmpty {
                Text("저장 \(c3Link.savedLights.count)대 · \(c3Link.savedLights.map(\.name).joined(separator: ", "))")
                    .font(.caption.weight(.semibold))
            }
        }
    }

    private func cameraInspector(_ camera: BoardCamera) -> some View {
        let osmo = camera.ble == "FFF0" || camera.kind == "osmo"
        return VStack(alignment: .leading, spacing: 8) {
            Text(camera.name).font(.headline)
            Text(osmo ? "오즈모 액션 · 블루투스 리모컨 FFF0" : "오픈 고프로 · FEA6")
                .font(.caption)
                .foregroundStyle(.secondary)
            if osmo {
                Text("쓸 수 있는 것은 모드입니다. 해상도·프레임·흔들림 보정은 이 명령으로 바꾸지 않습니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("모드", selection: $osmoMode) {
                    ForEach(OsmoCatalog.actionModes, id: \.0) { item in
                        Text(item.1).tag(item.0)
                    }
                }
                Button("모드 보내기") {
                    Task {
                        await studio.sendCameraSetting(id: camera.id, name: camera.name, kind: camera.kind, ble: camera.ble, setting: "mode", value: String(osmoMode))
                    }
                }
                .buttonStyle(DeskButtonStyle(selected: true, expand: true))
            } else {
                Text("오픈 고프로에 공개된 설정 번호입니다. 카메라가 거절하면 로그에 상태 0이 아니라고 남습니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(GoProCatalog.settings) { spec in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(spec.title).font(.caption.weight(.semibold))
                        HStack {
                            Picker(spec.title, selection: Binding(
                                get: { goproChoice[spec.id] ?? spec.options[0].value },
                                set: { goproChoice[spec.id] = $0 }
                            )) {
                                ForEach(spec.options) { option in
                                    Text(option.label).tag(option.value)
                                }
                            }
                            .labelsHidden()
                            Button("보내기") {
                                let value = goproChoice[spec.id] ?? spec.options[0].value
                                Task {
                                    await studio.sendCameraSetting(id: camera.id, name: camera.name, kind: camera.kind, ble: camera.ble, setting: String(spec.id), value: String(value))
                                }
                            }
                            .buttonStyle(DeskButtonStyle())
                        }
                    }
                }
            }
            HStack {
                Button("녹화") { Task { await setCamRecording(camera, start: true) } }
                    .buttonStyle(DeskButtonStyle(tone: .record))
                Button("정지") { Task { await setCamRecording(camera, start: false) } }
                    .buttonStyle(DeskButtonStyle(tone: .stop))
            }
            if camRecording.contains(camera.id) {
                Text("녹화 중 · 빨간 테두리")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(record)
            }
            HStack {
                Button("탈리 켜기") { Task { await studio.tally(camera, on: true) } }
                    .buttonStyle(DeskButtonStyle())
                Button("탈리 끄기") { Task { await studio.tally(camera, on: false) } }
                    .buttonStyle(DeskButtonStyle(tone: .stop))
            }
            Text(osmo
                 ? "액션 5 전면 탈리 명령은 없습니다. 앱도 전면 켜짐을 확인하지 못합니다. 빨간 테두리는 녹화가 시작될 때만 카메라가 켭니다. 울란지 조명과는 별개입니다."
                 : "고프로 탈리는 LED 설정 91입니다. 기판이 상태 0으로 답하기 전에는 켜졌다고 하지 않습니다. 전면 화면 글자는 그리지 않고, 앱도 전면 표시를 보지 못합니다. 울란지 조명과는 별개입니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func setPose(_ id: UUID, yaw: Double? = nil, pitch: Double? = nil, zoom: Double? = nil) {
        var pose = ptzPose[id] ?? PtzPose()
        if let yaw { pose.yaw = yaw }
        if let pitch { pose.pitch = pitch }
        if let zoom { pose.zoom = zoom }
        ptzPose[id] = pose
        studio.rememberPtzAim(id, pan: pose.yaw, tilt: pose.pitch, zoom: pose.zoom)
    }

    private func ptzInspector(_ camera: PtzRecord) -> some View {
        let pose = ptzPose[camera.id] ?? PtzPose()
        let spot = studio.stageSpot(for: camera.id)
        let scenes = Array(PtzScene.ten(camera.scenes).prefix(9))
        return VStack(alignment: .leading, spacing: 8) {
            Label("PTZ 설정 · 프리셋", systemImage: "arrow.up.and.down.and.arrow.left.and.right")
                .font(.headline)
            TextField("카메라 이름", text: Binding(get: { camera.name }, set: { studio.renamePtz(camera.id, $0) }))
                .textFieldStyle(.roundedBorder)
            Text("\(camera.host) · ONVIF \(camera.onvifPort) · Visca \(camera.viscaPort)")
                .font(.caption.weight(.semibold))
            Text(ptzOnline.contains(camera.id) ? "온라인" : "오프라인")
                .font(.caption.weight(.bold))
                .foregroundStyle(ptzOnline.contains(camera.id)
                                 ? StudioPalette.ok
                                 : Color.white.opacity(0.55))
            Text("MAC \(camera.mac.isEmpty ? "아직 없음" : camera.mac)")
                .font(.caption.monospaced())
                .textSelection(.enabled)
            Text(camera.endpoint.isEmpty ? "ONVIF 주소를 찾는 중입니다." : camera.endpoint)
                .font(.caption)
                .textSelection(.enabled)
            Text("기본 시선 \(Int(spot.homeYaw))° · 팬 \(Int(wrapDegrees(spot.homeYaw + pose.yaw)))° · 틸트 \(Int(pose.pitch))° · 줌 \(String(format: "%.2f", pose.zoom))")
                .font(.caption.weight(.semibold))
            Text("조종판은 아래 칸입니다. 여기서는 설정과 장면 저장만 합니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("프리셋")
                .font(.caption.weight(.semibold))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 6)], spacing: 6) {
                ForEach(scenes) { scene in
                    Button {
                        ptzSelectedScene[camera.id] = scene.number
                    } label: {
                        VStack(spacing: 2) {
                            Text("\(scene.number)").font(.caption.weight(.bold))
                            Text(scene.saved ? (scene.name.isEmpty ? "저장됨" : scene.name) : "빈칸")
                                .font(.caption2)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(6)
                    }
                    .buttonStyle(DeskButtonStyle(selected: ptzSelectedScene[camera.id] == scene.number, expand: true))
                }
            }
            Toggle("2단 조작", isOn: $ptzTwoStep)
                .font(.caption)
            Button("지금 각을 장면 \(ptzSelectedScene[camera.id] ?? 1) 에 저장") {
                let number = ptzSelectedScene[camera.id] ?? 1
                let current = ptzPose[camera.id] ?? PtzPose()
                Task { await studio.savePtzScene(camera.id, number: number, pan: current.yaw, tilt: current.pitch, zoom: current.zoom) }
            }
            .buttonStyle(DeskButtonStyle(selected: true, expand: true))
            Button("시선고정·리셋") {
                let current = ptzPose[camera.id] ?? PtzPose()
                studio.setHomeAim(camera.id, yaw: wrapDegrees(spot.homeYaw + current.yaw), pitch: spot.homePitch + current.pitch)
                setPose(camera.id, yaw: 0, pitch: 0)
            }
            .buttonStyle(DeskButtonStyle(selected: true, expand: true))
            Button("상태 확인") {
                Task { await refreshPtz(camera) }
            }
            .buttonStyle(DeskButtonStyle(expand: true))
        }
        .task(id: camera.id) { await refreshPtz(camera) }
    }

    private func wrapDegrees(_ value: Double) -> Double {
        var next = value
        while next > 180 { next -= 360 }
        while next < -180 { next += 360 }
        return next
    }

    /// 두 각 사이 최단 상대각(도). PTZ 스킬 한계 판정용.
    private func shortestYawDelta(from: Double, to: Double) -> Double {
        wrapDegrees(to - from)
    }

    private func aimOnStage(_ id: String, heading: Double) {
        guard let uuid = UUID(uuidString: id) else { return }
        let spot = studio.stageSpot(for: uuid)
        // TF122: 화각·패드와 같은 부호(실기 기준). TF121 추가 반전 제거.
        let relative = wrapDegrees(heading - spot.homeYaw)
        if let camera = studio.profile.ptzCameras.first(where: { $0.id == uuid }) {
            setPose(uuid, yaw: relative)
            sendAbsolute(camera)
            return
        }
        // 선택 로닌(RS·SC) 모두 — roninC3 한 대만 보면 SC aim이 빠짐.
        if studio.profile.c3Boards.contains(where: { $0.id == uuid && $0.duty == .ronin }) {
            if roninMustWait() { return }
            yaw = relative
            let clamped = StageAxisLimits.clampPose(pan: yaw, tilt: pitch)
            yaw = clamped.pan
            pitch = clamped.tilt
            queueRonin(yaw: yaw, pitch: pitch)
        }
    }

    private func sendAbsolute(_ camera: PtzRecord) {
        let pose = ptzPose[camera.id] ?? PtzPose()
        absolutePending = (camera, pose.yaw, pose.pitch, pose.zoom)
        guard absoluteTask == nil else { return }
        absoluteTask = Task {
            while let next = absolutePending {
                absolutePending = nil
                let password = FieldSecret.load(account: next.0.id.uuidString)
                let result = await Onvif.move(
                    host: next.0.host,
                    endpoint: next.0.endpoint,
                    user: next.0.username,
                    password: password,
                    pan: next.1,
                    tilt: next.2,
                    zoom: next.3,
                    viscaPort: next.0.viscaPort
                )
                if !result.1.isEmpty { studio.rememberPtzEndpoint(next.0.id, result.1) }
                if result.0.contains("받았습니다") {
                    ptzOnline.insert(next.0.id)
                } else {
                    ptzOnline.remove(next.0.id)
                    studio.note(result.0)
                }
                try? await Task.sleep(nanoseconds: 220_000_000)
            }
            absoluteTask = nil
            if absolutePending != nil, let pending = absolutePending {
                sendAbsolute(pending.0)
            }
        }
    }

    /// 지금 팬·틸트 각을 유지한 채 줌만 보냅니다.
    private func sendZoomOnly(_ camera: PtzRecord) {
        let pose = ptzPose[camera.id] ?? PtzPose()
        zoomOnlyPending = (camera, pose.zoom)
        guard zoomOnlyTask == nil else { return }
        zoomOnlyTask = Task {
            while let next = zoomOnlyPending {
                zoomOnlyPending = nil
                let password = FieldSecret.load(account: next.0.id.uuidString)
                let result = await Onvif.zoomOnly(
                    host: next.0.host,
                    endpoint: next.0.endpoint,
                    user: next.0.username,
                    password: password,
                    zoom: next.1,
                    viscaPort: next.0.viscaPort
                )
                if !result.1.isEmpty { studio.rememberPtzEndpoint(next.0.id, result.1) }
                if result.0.contains("받았습니다") {
                    ptzOnline.insert(next.0.id)
                } else {
                    ptzOnline.remove(next.0.id)
                    studio.note(result.0)
                }
                try? await Task.sleep(nanoseconds: 180_000_000)
            }
            zoomOnlyTask = nil
            if let pending = zoomOnlyPending {
                sendZoomOnly(pending.0)
            }
        }
    }

    private var selectedRoninId: UUID? {
        if case .c3(let id) = pick,
           let board = studio.profile.c3Boards.first(where: { $0.id == id && $0.duty == .ronin }) {
            return board.id
        }
        return studio.roninC3?.id
    }

    /// C3 BLE write gap≈40ms. 20ms 폭주는 Wi‑Fi/BLE 공존을 깨 끊김.
    private let roninPadThrottle: TimeInterval = 0.04
    /// Assist 줌 04/2f ≈50ms.
    private let roninZoomThrottle: TimeInterval = 0.05

    /// 수동 「제자리」·「잠금 해제」용. 사다리꼴 한계 접근은 자동홈 하지 않음(한계 정지).
    private func returnRoninAbsoluteHome(boardId: UUID?, reason: String, unlockMotors: Bool) {
        if roninAutoHomeBusy { return }
        if !unlockMotors, Date().timeIntervalSince(roninAutoHomeAt) < 1.2 { return }
        roninAutoHomeBusy = true
        roninAutoHomeAt = Date()
        yaw = 0
        pitch = 0
        rollYaw = 0
        padMoving = false
        padHeldDirection = nil
        roninRateSent = .distantPast
        let id = boardId ?? selectedRoninId
        roninDriving = nil
        let stops = roninStopCount
        Task {
            await studio.stopRonin(boardId: id, quiet: true)
            if unlockMotors {
                // C3 prepare = follow·soft 저장·잠김 해제(강제).
                await studio.prepareRonin(boardId: id, quiet: false, force: true)
            }
            guard stops == roninStopCount else {
                roninAutoHomeBusy = false
                return
            }
            await studio.nudgeRonin(yaw: 0, pitch: 0, quiet: true, home: false, boardId: id)
            await MainActor.run {
                if let id {
                    // 연결이 없어 못 보냈으면 마지막 각도를 다시 보여 줍니다.
                    keepSentRoninAngle(id) { $0.returnedHome() }
                    if stops != roninStopCount { changeRoninAngle(id) { $0.stopped(moveSeconds: roninMoveSeconds(id)) } }
                    showKeptRoninAngle(id)
                    watchRoninAngle(id)
                }
                roninAutoHomeBusy = false
                studio.note("\(reason) · 시선고정 제자리")
            }
        }
    }

    /// 사다리꼴 패드: 홈(시선고정)=0 기준 **절대각**.
    /// 손가락 위치 → soft 창 안 목표각. 속도단=그 목표로 가는 슬루(°/s).
    /// rate 개루프 적분 금지(빠른 입력 드리프트). soft/hard 클램프 · 한계 정지 · 자동홈 금지.
    private func steerRoninAbsolute(
        panNorm: Double,
        tiltNorm: Double,
        rollNorm: Double,
        panActive: Bool,
        tiltActive: Bool,
        rollActive: Bool
    ) {
        if roninAutoHomeBusy { return }
        if let id = selectedRoninId {
            let sock = c3Bag.socket(for: id)
            // FW softHome 직후: 추정각만 홈에 맞추고, cool이 끝나면 다시 패드 입력 받음(SC 끊김 방지).
            if sock.limitHome {
                if abs(yaw) > 0.01 || abs(pitch) > 0.01 || abs(rollYaw) > 0.01 {
                    yaw = 0
                    pitch = 0
                    rollYaw = 0
                }
                changeRoninAngle(id) { $0.autoReturnedHome() }
                return
            }
            if sock.limitHomeCool {
                // 쿨다운 중에도 안쪽(홈 방향) 입력은 받아 soft 끝단에서 영구 정지하지 않음.
                let inwardPan = (panActive && abs(panNorm) > 0.001 && ((yaw > 0 && panNorm < 0) || (yaw < 0 && panNorm > 0) || abs(yaw) < 1))
                let inwardTilt = (tiltActive && abs(tiltNorm) > 0.001 && ((pitch > 0 && tiltNorm < 0) || (pitch < 0 && tiltNorm > 0) || abs(pitch) < 1))
                let inwardRoll = (rollActive && abs(rollNorm) > 0.001 && ((rollYaw > 0 && rollNorm < 0) || (rollYaw < 0 && rollNorm > 0) || abs(rollYaw) < 1))
                if !(inwardPan || inwardTilt || inwardRoll) {
                    return
                }
            }
        }
        if let id = selectedRoninId {
            // SC 보드의 펌웨어 버전을 모르면 요의 방향을 정할 수 없습니다. 보내지 못할 요를 간 것으로 셈하지 않습니다.
            if rollActive, !roninRollCanSend(id) { return }
            if !roninPadCanStart(id, roll: rollActive) { return }
        }
        let now = Date()
        if now.timeIntervalSince(roninRateSent) < roninPadThrottle { return }
        let dt: TimeInterval
        if roninRateSent == .distantPast {
            dt = roninPadThrottle
        } else {
            dt = min(0.08, max(roninPadThrottle, now.timeIntervalSince(roninRateSent)))
        }
        roninRateSent = now
        roninDriving = selectedRoninId
        roninAutoHomeAt = .distantPast
        let tier = SpeedTier(rawValue: roninSpeedTier) ?? .normal
        // RS·SC·Osmo 공통 soft 절대각 슬루.
        let next = RoninSoftAbsolute.step(
            current: .init(yaw: yaw, pitch: pitch, roll: rollYaw),
            panNorm: panNorm,
            tiltNorm: tiltNorm,
            rollNorm: rollNorm,
            panActive: panActive,
            tiltActive: tiltActive,
            rollActive: rollActive,
            panDps: tier.panDpsAtFull,
            tiltDps: tier.tiltDpsAtFull,
            yawDps: tier.yawDpsAtFull,
            dt: dt
        )
        yaw = next.yaw
        pitch = next.pitch
        rollYaw = next.roll

        let boardId = selectedRoninId
        let absYaw = yaw
        let absPitch = pitch
        let absRoll = rollYaw
        if let boardId {
            keepSentRoninAngle(boardId) { $0.commanded(pan: absYaw, tilt: absPitch, roll: absRoll) }
        }
        Task(priority: .userInitiated) {
            // 절대각 명령(홈 기준). rate 적분 경로 사용 안 함 → 위치 추정=보낸 절대값.
            await studio.nudgeRonin(
                yaw: absYaw,
                pitch: absPitch,
                quiet: true,
                home: false,
                boardId: boardId,
                roll: absRoll
            )
        }
    }

    /// 호환: 팬+틸트만(절대).
    private func steerRoninPad(pan: Double, tilt: Double) {
        steerRoninAbsolute(
            panNorm: pan, tiltNorm: tilt, rollNorm: 0,
            panActive: true, tiltActive: true, rollActive: false
        )
    }

    private func steerRoninYaw(sign: Double) {
        steerRoninAbsolute(
            panNorm: 0, tiltNorm: 0, rollNorm: sign,
            panActive: false, tiltActive: false, rollActive: true
        )
    }

    /// 구 rate API 호환(뮤뱅 등). 사다리꼴 패드는 steerRoninAbsolute 사용.
    private func steerRoninAxes(pan: Double, tilt: Double, roll: Double) {
        steerRoninAbsolute(
            panNorm: pan, tiltNorm: tilt, rollNorm: roll,
            panActive: abs(pan) > 0.001, tiltActive: abs(tilt) > 0.001, rollActive: abs(roll) > 0.001
        )
    }

    /// 뮤뱅·이동 프리셋용. soft 근처 감속 후 정지(하드스톱 금지). 자동홈 안 함.
    private func steerRoninSkillRate(panDps: Double, pitchDps: Double, boardId: UUID?) {
        let now = Date()
        if now.timeIntervalSince(roninRateSent) < roninPadThrottle { return }
        let dt: TimeInterval
        if roninRateSent == .distantPast {
            dt = roninPadThrottle
        } else {
            dt = min(0.08, max(roninPadThrottle, now.timeIntervalSince(roninRateSent)))
        }
        roninRateSent = now
        let panSoft = StageAxisLimits.softPanHalf()
        let tiltUp = StageAxisLimits.softTiltUp()
        let tiltDown = StageAxisLimits.softTiltDown()
        let margin = max(4.0, StageAxisLimits.softApproachMargin * 2.5)
        var pan = max(-22, min(22, panDps))
        var pitchRate = max(-18, min(18, pitchDps))
        // soft 경계로 나갈수록 배율↓(최소 8%). 확 0으로 끊지 않음.
        if pan > 0 {
            let room = panSoft - yaw
            pan *= room <= 0 ? 0 : (room >= margin ? 1 : max(0.08, room / margin))
        } else if pan < 0 {
            let room = yaw + panSoft
            pan *= room <= 0 ? 0 : (room >= margin ? 1 : max(0.08, room / margin))
        }
        if pitchRate > 0 {
            let room = tiltUp - pitch
            pitchRate *= room <= 0 ? 0 : (room >= margin ? 1 : max(0.08, room / margin))
        } else if pitchRate < 0 {
            let room = pitch + tiltDown
            pitchRate *= room <= 0 ? 0 : (room >= margin ? 1 : max(0.08, room / margin))
        }
        yaw = min(panSoft, max(-panSoft, yaw + pan * dt))
        self.pitch = min(tiltUp, max(-tiltDown, self.pitch + pitchRate * dt))
        let clamped = StageAxisLimits.clampPose(pan: yaw, tilt: self.pitch)
        yaw = clamped.pan
        self.pitch = clamped.tilt
        if let boardId {
            let reached = (pan: yaw, tilt: self.pitch)
            keepSentRoninAngle(boardId) { $0.drifted(pan: reached.pan, tilt: reached.tilt) }
        }
        Task(priority: .userInitiated) {
            await studio.holdRoninRate(panDps: pan, pitchDps: pitchRate, boardId: boardId)
        }
    }

    /// 절대각(제자리·장면 호출). 패드 홀드와 섞지 않음.
    private func steerRonin(pan: Double, tilt: Double, absolute: Bool = false) {
        if absolute {
            yaw = pan
            pitch = tilt
        } else {
            yaw = wrapDegrees(yaw + pan * 8)
            pitch = min(90, max(-56, pitch + tilt * 4))
        }
        queueRonin(yaw: yaw, pitch: pitch)
    }

    private func holdZoom(speed: Int, boardId: UUID) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { _ in
                let now = Date()
                if !zoomHolding {
                    zoomHolding = true
                    zoomSentAt = now
                    Task { await studio.zoomRonin(speed: speed, boardId: boardId, quiet: true) }
                } else if now.timeIntervalSince(zoomSentAt) >= 0.45 {
                    zoomSentAt = now
                    Task { await studio.zoomRonin(speed: speed, boardId: boardId, quiet: true) }
                }
            }
            .onEnded { _ in
                zoomHolding = false
                Task { await studio.zoomRonin(speed: 0, boardId: boardId, quiet: true) }
            }
    }

    private func queueRonin(yaw: Double, pitch: Double, home: Bool = false) {
        roninPending = (yaw, pitch)
        let sendHome = home
        let boardId = selectedRoninId
        if let boardId {
            keepSentRoninAngle(boardId) { $0.commanded(pan: yaw, tilt: pitch) }
            roninAutoHomeAt = .distantPast
            watchRoninAngle(boardId)
        }
        guard roninTask == nil else { return }
        roninTask = Task {
            while let next = roninPending {
                roninPending = nil
                await studio.nudgeRonin(yaw: next.0, pitch: next.1, quiet: true, home: sendHome && next.0 == 0 && next.1 == 0, boardId: boardId)
                // 최신값 덮어쓰기와 맞춤 — 큐 대기 최소화.
                try? await Task.sleep(nanoseconds: 8_000_000)
            }
            roninTask = nil
            if let pending = roninPending {
                queueRonin(yaw: pending.0, pitch: pending.1)
            }
        }
    }

    private func lightKey(_ boardId: UUID, _ light: SavedLight) -> String {
        let ble = light.id.trimmingCharacters(in: .whitespacesAndNewlines)
        if ble.isEmpty {
            return "\(boardId.uuidString)-\(light.index)"
        }
        return "\(boardId.uuidString)-\(ble.lowercased())"
    }

    /// 대별 슬라이더: 최신값만 남기고 바로 보냅니다(짧은 간격으로 펌웨어 덮어쓰기와 맞춤).
    private func queueLight(_ boardId: UUID, light: SavedLight) {
        let key = lightKey(boardId, light)
        lightSendTask[key]?.cancel()
        lightSendTask[key] = Task {
            try? await Task.sleep(nanoseconds: 20_000_000)
            guard !Task.isCancelled else { return }
            let brightness = Int(lightLevel[key] ?? 40)
            let kelvin = Int(lightKelvin[key] ?? 4500)
            let on = lightOnByKey[key] ?? true
            await studio.setLight(
                boardId,
                index: light.index,
                lightId: light.id,
                name: light.name,
                brightness: brightness,
                kelvin: kelvin,
                on: on,
                quiet: true
            )
        }
    }

    private func steer(_ camera: PtzRecord, pan: Double, tilt: Double, zoom: Double) {
        let now = Date()
        // 연속 홀드는 짧게 합치고, 첫 입력은 바로 나갑니다.
        if now.timeIntervalSince(ptzSent) < 0.06 { return }
        ptzSent = now
        // 무대 화각이 따라가도록 앱 쪽 추정 각·줌을 갱신합니다(연속 구동은 절대각을 안 줍니다).
        var pose = ptzPose[camera.id] ?? PtzPose()
        if abs(pan) > 0.01 || abs(tilt) > 0.01 {
            pose.yaw = wrapDegrees(pose.yaw + pan * 8)
            pose.pitch = min(90, max(-90, pose.pitch + tilt * 4))
        }
        if abs(zoom) > 0.01 {
            pose.zoom = min(1, max(0, pose.zoom + zoom * 0.04))
        }
        ptzPose[camera.id] = pose
        studio.rememberPtzAim(camera.id, pan: pose.yaw, tilt: pose.pitch, zoom: pose.zoom)
        ptzDrive?.cancel()
        ptzDrive = Task {
            let password = FieldSecret.load(account: camera.id.uuidString)
            let result = await Onvif.drive(
                host: camera.host,
                endpoint: camera.endpoint,
                user: camera.username,
                password: password,
                pan: pan,
                tilt: tilt,
                zoom: zoom,
                viscaPort: camera.viscaPort
            )
            if Task.isCancelled { return }
            if !result.1.isEmpty { studio.rememberPtzEndpoint(camera.id, result.1) }
            if result.0.contains("받았습니다") {
                ptzOnline.insert(camera.id)
                padFailed = false
            } else {
                ptzOnline.remove(camera.id)
                padFailed = true
                studio.note(result.0)
            }
        }
    }

    private func halt(_ camera: PtzRecord) {
        ptzDrive?.cancel()
        Task {
            let password = FieldSecret.load(account: camera.id.uuidString)
            let note = await Onvif.stop(host: camera.host, endpoint: camera.endpoint, user: camera.username, password: password, viscaPort: camera.viscaPort)
            if note.contains("받았습니다") { ptzOnline.insert(camera.id) }
            studio.note(note)
        }
    }

    /// 움직임 정지 후 현재 절대 자세를 시선고정으로 저장. 상대각은 0으로(이미 그 자리).
    private func persistPtzAimAfterStop(_ camera: PtzRecord) {
        let pose = ptzPose[camera.id] ?? PtzPose()
        let spot = studio.stageSpot(for: camera.id)
        let absYaw = wrapDegrees(spot.homeYaw + pose.yaw)
        let absPitch = spot.homePitch + pose.pitch
        studio.persistAimAfterMotion(deviceId: camera.id, absoluteYaw: absYaw, absolutePitch: absPitch, zoom: pose.zoom)
        setPose(camera.id, yaw: 0, pitch: 0, zoom: pose.zoom)
    }

    // MARK: - 로닌 각도 기억

    private func roninTrust(_ boardId: UUID) -> RoninAngleTrust {
        roninTrusts[boardId] ?? RoninAngleTrust.load(boardId)
    }

    private func roninKeeper(_ boardId: UUID) -> RoninAngleKeeper {
        if let kept = roninAngles[boardId] { return kept }
        var fresh = RoninAngleKeeper()
        fresh.follows = roninTrust(boardId).enabled
        return fresh
    }

    private func changeRoninAngle(_ boardId: UUID, _ change: (inout RoninAngleKeeper) -> Void) {
        var next = roninKeeper(boardId)
        change(&next)
        if next != roninAngles[boardId] { roninAngles[boardId] = next }
    }

    private func roninTrustBinding(_ boardId: UUID) -> Binding<RoninAngleTrust> {
        Binding(get: { roninTrust(boardId) }, set: { next in
            let turnedOn = next.enabled && !roninTrust(boardId).enabled
            roninTrusts[boardId] = next
            next.save(boardId)
            changeRoninAngle(boardId) {
                $0.follows = next.enabled
                // 켜기 전까지 셈한 값은 틀렸을 수 있어, 보드가 잰 값으로 처음부터 다시 맞춥니다.
                if turnedOn { $0.forget() }
                $0.recalibrated()
            }
            watchRoninAngle(boardId)
        })
    }

    /// 명령이 짐벌까지 갈 수 있을 때만 각도를 고칩니다. 끊긴 동안 패드를 밀어도 짐벌은 그대로이기 때문입니다.
    private func keepSentRoninAngle(_ boardId: UUID, _ change: (inout RoninAngleKeeper) -> Void) {
        let sock = c3Bag.socket(for: boardId)
        guard sock.state == .online, sock.bleLinked else { return }
        changeRoninAngle(boardId, change)
    }

    private func showKeptRoninAngle(_ boardId: UUID) {
        guard boardId == selectedRoninId else { return }
        let kept = roninKeeper(boardId).estimate
        yaw = kept.pan
        pitch = kept.tilt
        rollYaw = kept.roll
    }

    private func roninMoveSeconds(_ boardId: UUID) -> Double {
        BoardFirmware.moveSeconds(c3Bag.socket(for: boardId).firmware)
    }

    /// 정지 단추나 패드에서 손을 뗀 때입니다. 정지는 각도를 확인하는 중에도 바로 나갑니다.
    private func noteRoninStopped() {
        roninDriving = nil
        roninPending = nil
        roninStopCount += 1
        roninAutoHomeAt = .distantPast
    }

    /// 정지해도 각도와 기본 시선은 그대로 둡니다. 보드의 0° 는 정지로 바뀌지 않으므로,
    /// 화면만 0 으로 돌리면 다음 패드 입력과 프리셋 저장이 실제 각도와 어긋납니다.
    /// 마지막 이동이 덜 끝났을 수 있으면, 실제로 멈춘 각도를 확인할 때까지 저장과 패드를 막습니다.
    private func keepRoninAngleAfterStop(_ boardId: UUID) {
        changeRoninAngle(boardId) { $0.stopped(moveSeconds: roninMoveSeconds(boardId)) }
        showKeptRoninAngle(boardId)
        watchRoninAngle(boardId)
    }

    private func roninIsMoving(_ boardId: UUID) -> Bool {
        roninDriving == boardId || (bankRunning && boardId == selectedRoninId)
    }

    private func roninNeedsReport(_ boardId: UUID) -> Bool {
        let kept = roninKeeper(boardId)
        return kept.follows && kept.needsReport
    }

    /// 각도를 확인할 때까지 0.3초마다, 확인한 뒤에도 4초쯤 더 상태를 물어봅니다. 다시 움직이면 그만둡니다.
    private func watchRoninAngle(_ boardId: UUID) {
        roninWatch[boardId]?.cancel()
        roninWatch[boardId] = Task {
            var left = 14
            while left > 0 {
                guard !Task.isCancelled, !roninIsMoving(boardId) else { return }
                await studio.refreshRoninBleStatus(boardId: boardId)
                await confirmRoninAngle(boardId)
                if !roninKeeper(boardId).isSettling { left -= 1 }
            }
        }
    }

    /// 상태를 물어본 뒤 답이 올 시간을 주고, 보드가 잰 각도로 앱 각도를 맞춥니다.
    /// 움직이는 중이거나 한계 자동 홈 중에는 맞추지 않습니다.
    private func confirmRoninAngle(_ boardId: UUID) async {
        try? await Task.sleep(nanoseconds: 250_000_000)
        let sock = c3Bag.socket(for: boardId)
        let moving = roninIsMoving(boardId)
        let before = roninKeeper(boardId).estimate
        changeRoninAngle(boardId) { kept in
            kept.noticeLoss(at: sock.bleLostAt)
            guard !moving, !sock.limitHome, !sock.limitHomeCool else { return }
            kept.observe(roninMeasured(boardId), range: RoninAngleRange(
                pan: StageAxisLimits.softPanHalf(),
                tiltUp: StageAxisLimits.softTiltUp(), tiltDown: StageAxisLimits.softTiltDown(),
                roll: StageAxisLimits.softYawHalf()
            ))
        }
        if !moving, roninKeeper(boardId).estimate != before { showKeptRoninAngle(boardId) }
    }

    /// 보드가 잰 각도를 앱의 방향과 0 점으로 바꾼 값입니다.
    private func roninMeasured(_ boardId: UUID) -> RoninReportedAngle? {
        let slot = studio.profile.c3Boards.first { $0.id == boardId }?.boardSlot
        return c3Bag.socket(for: boardId).reportedAngle.map { roninTrust(boardId).corrected($0, slot: slot) }
    }

    /// 멈춘 각도를 모르는 채로 밀면 그 차이만큼 갑자기 움직입니다. 손을 대고 있으면 확인되는 대로 움직이기 시작합니다.
    private func roninPadCanStart(_ boardId: UUID, roll: Bool) -> Bool {
        if bankRunning, roninTrust(boardId).enabled {
            // 자동 이동은 속도로 움직여 거리를 어림합니다. 그대로 이어 밀지 않고 먼저 멈춥니다.
            stopBankMotion()
        }
        return roninDriving == boardId || roninKeeper(boardId).canSteer(roll: roll)
    }

    /// 멈춘 각도를 확인하는 중이면 까닭을 알리고 true 를 돌려줍니다. 홈과 정지에는 쓰지 않습니다.
    private func roninMustWait() -> Bool {
        guard let id = selectedRoninId, roninKeeper(id).isSettling else { return false }
        studio.note(RoninAngleKeeper.runWaitReason)
        return true
    }

    private func roninRollCanSend(_ boardId: UUID) -> Bool {
        let slot = studio.profile.c3Boards.first { $0.id == boardId }?.boardSlot
        return RoninRollSign.wire(1, slot: slot, firmware: c3Bag.socket(for: boardId).firmware) != nil
    }

    /// 요 막대. 지금 요를 모르면 막대 위치까지 갑자기 움직이므로 보내지 않습니다.
    private func sendRoninRoll(_ next: Double, board: C3BoardRecord) {
        guard roninRollCanSend(board.id), roninKeeper(board.id).canSteer(roll: true) else {
            studio.note("요를 보내지 않았습니다. \(roninKeeper(board.id).waitReason ?? "보드 펌웨어나 요 각도를 아직 모릅니다. 연결된 뒤 홈을 누르세요.")")
            return
        }
        rollYaw = next
        keepSentRoninAngle(board.id) { $0.commandedRoll(next) }
        roninAutoHomeAt = .distantPast
        Task { await studio.nudgeRoninYaw(roll: next, boardId: board.id, quiet: true) }
        watchRoninAngle(board.id)
    }

    private func roninAngleReadout(_ boardId: UUID) -> String {
        if !uiTargetMock, !roninIsMoving(boardId) {
            let kept = roninKeeper(boardId)
            if let reason = kept.waitReason { return reason }
            if !kept.aimKnown { return "각도 확인 전" }
        }
        return "팬 \(Int(yaw.rounded()))° · 틸트 \(Int(pitch.rounded()))°"
    }

    /// 시선고정. 화면의 기본 시선만 옮깁니다. 보드의 0° 는 그대로라 옮긴 각도는 「모름」이 됩니다.
    private func lockRoninGaze(_ boardId: UUID) {
        if roninMustWait() { return }
        let spot = studio.stageSpot(for: boardId)
        studio.setHomeAim(boardId, yaw: wrapDegrees(spot.homeYaw + yaw), pitch: spot.homePitch + pitch)
        yaw = 0
        pitch = 0
        changeRoninAngle(boardId) { $0.rebasedOnScreen() }
    }

    private func saveRoninScene(_ board: C3BoardRecord) {
        let number = roninSelectedScene
        Task {
            let sock = c3Bag.socket(for: board.id)
            guard sock.state == .online, sock.bleLinked else {
                studio.note("로닌 장면 \(number) · 짐벌이 연결되지 않아 저장하지 않았습니다.")
                return
            }
            await studio.refreshRoninBleStatus(boardId: board.id)
            await confirmRoninAngle(board.id)
            let kept = roninKeeper(board.id)
            guard kept.canSave else {
                studio.note("로닌 장면 \(number) · \(kept.isSettling ? RoninAngleKeeper.settlingReason : RoninAngleKeeper.unknownReason)")
                return
            }
            guard let idx = roninScenes.firstIndex(where: { $0.number == number }) else { return }
            let clamped = StageAxisLimits.clampPose(pan: kept.estimate.pan, tilt: kept.estimate.tilt)
            roninScenes[idx].pan = clamped.pan
            roninScenes[idx].tilt = clamped.tilt
            roninScenes[idx].zoom = roninZoomSlider
            roninScenes[idx].saved = true
            if roninScenes[idx].name.hasPrefix("장면") || roninScenes[idx].name.isEmpty {
                roninScenes[idx].name = "로닌 \(number)"
            }
            let gap = kept.difference(from: roninMeasured(board.id)).map { " · \($0)" } ?? ""
            studio.note("로닌 장면 \(number) 저장 · 팬 \(Int(clamped.pan.rounded()))° 틸트 \(Int(clamped.tilt.rounded()))°\(gap)")
        }
    }

    private func refreshPtz(_ camera: PtzRecord) async {
        let password = FieldSecret.load(account: camera.id.uuidString)
        let result = await Onvif.check(host: camera.host, endpoint: camera.endpoint, user: camera.username, password: password)
        if !result.1.isEmpty { studio.rememberPtzEndpoint(camera.id, result.1) }
        if result.0.contains("답했습니다") { ptzOnline.insert(camera.id) } else { ptzOnline.remove(camera.id) }
        studio.note(result.0)
    }

    private var ptzSheet: some View {
        CompatibleNavigation {
            Form {
                Section("바로 등록") {
                    Text("찾기 없이 적힌 값으로 바로 넣습니다. 기본값은 이 카메라 화면의 주소입니다.")
                        .font(.caption)
                    TextField("이름", text: $ptzName)
                    TextField("IP", text: $ptzHost)
                    TextField("ONVIF 포트", text: $ptzOnvif)
                    TextField("Visca 포트", text: $ptzVisca)
                    TextField("사용자 이름, 없으면 비움", text: $ptzUser)
                    SecureField("비밀번호, 없으면 비움", text: $ptzPassword)
                    TextField("MAC, 없으면 비움", text: $ptzMac)
                    Button("바로 등록") {
                        studio.addPtz(
                            host: ptzHost,
                            username: ptzUser,
                            password: ptzPassword,
                            name: ptzName,
                            onvifPort: Int(ptzOnvif) ?? 2000,
                            viscaPort: Int(ptzVisca) ?? 1259,
                            mac: ptzMac
                        )
                        ptzPassword = ""
                        sideTab = .ptz
                        if let last = studio.profile.ptzCameras.last {
                            pick = .ptz(last.id)
                        }
                        showPtz = false
                    }
                    .buttonStyle(DeskButtonStyle(selected: true, expand: true))
                }
                Section("같은 망에서 찾기") {
                    Button(ptzSearching ? "찾는 중" : "ONVIF 찾기") {
                        Task {
                            ptzSearching = true
                            ptzFound = await Onvif.discover()
                            ptzSearching = false
                        }
                    }
                    .buttonStyle(DeskButtonStyle(expand: true))
                    .disabled(ptzSearching)
                    if ptzFound.isEmpty {
                        Text("WS-Discovery 와 192.168.10.200–230 의 ONVIF 응답을 봅니다.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(ptzFound) { found in
                        Button(found.endpoint.isEmpty ? found.host : found.endpoint) {
                            ptzHost = found.host
                            studio.addPtz(
                                host: found.host,
                                username: ptzUser,
                                password: ptzPassword,
                                name: ptzName,
                                onvifPort: Int(ptzOnvif) ?? 2000,
                                viscaPort: Int(ptzVisca) ?? 1259,
                                mac: ptzMac
                            )
                            ptzPassword = ""
                            showPtz = false
                        }
                        .buttonStyle(DeskButtonStyle(expand: true))
                    }
                }
            }
            .navigationTitle("PTZ")
            .toolbar {
                Button("닫기") { showPtz = false }
                    .buttonStyle(DeskButtonStyle())
            }
        }
    }
}

private struct PtzPose {
    var yaw = 0.0
    var pitch = 0.0
    var zoom = 0.0
}

private enum DeskPick: Hashable {
    case olimex
    case c3(UUID)
    case camera(String)
    case ptz(UUID)
}

/// 방향은 누르는 동안만, 끝은 그 방향의 한계, 가운데는 제자리입니다.
private struct AimPad: View {
    var nudge: (Double, Double) -> Void
    var stop: () -> Void
    var home: () -> Void
    var panEnd: (Double) -> Void
    var tiltEnd: (Double) -> Void
    var panMin: Double
    var panMax: Double
    var tiltMin: Double
    var tiltMax: Double

    var body: some View {
        VStack(spacing: 6) {
            HStack { Spacer(); endButton("위 끝") { tiltEnd(tiltMax) }; Spacer() }
            HStack { Spacer(); moveButton("위") { nudge(0, 1) }; Spacer() }
            HStack(spacing: 6) {
                endButton("왼쪽 끝") { panEnd(panMin) }
                moveButton("왼쪽") { nudge(-1, 0) }
                Button("제자리", action: home)
                    .buttonStyle(DeskButtonStyle(selected: true))
                moveButton("오른쪽") { nudge(1, 0) }
                endButton("오른쪽 끝") { panEnd(panMax) }
            }
            HStack { Spacer(); moveButton("아래") { nudge(0, -1) }; Spacer() }
            HStack { Spacer(); endButton("아래 끝") { tiltEnd(tiltMin) }; Spacer() }
        }
    }

    private func moveButton(_ title: String, onChange: @escaping () -> Void) -> some View {
        Text(title)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.45), lineWidth: 1))
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in onChange() }.onEnded { _ in stop() })
            .accessibilityLabel(title)
    }

    private func endButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(DeskButtonStyle())
            .accessibilityLabel("\(title) 한계")
    }
}

/// 렌즈 프리셋입니다. 카메라가 각도를 알려 주지 않으면 이 표의 각만 씁니다.
private struct LensLook {
    var name: String
    var degrees: Double {
        switch name {
        case "리니어": return 85
        case "내로우": return 55
        default: return 118
        }
    }
    var throwMeters: Double {
        switch name {
        case "리니어": return 6
        case "내로우": return 8
        default: return 4
        }
    }
}

/// 가로 14m, 깊이 18m. 화면 위=무대, FOH 없음. 카메라는 무대 위에만. 0°는 객석(+Y, 화면 아래).
private struct FloorPlan: View {
    @EnvironmentObject private var studio: Studio
    var gimbal: C3BoardRecord?
    /// 로닌 보드 전부(RS2+SC). 비어 있으면 gimbal 한 대만.
    var gimbals: [C3BoardRecord] = []
    var cameras: [BoardCamera]
    var meters: [String: CGPoint]
    var selected: String?
    var lens: LensLook
    var liveYaw: Double
    var livePitch: Double
    var camerasOnline: Bool
    var liveC3: UUID?
    var onMoveCamera: (String, Double, Double) -> Void
    var onMoveGimbal: (UUID, Double, Double) -> Void
    var ptz: [PtzRecord]
    var ptzPose: [UUID: PtzPose]
    var ptzOnline: Set<UUID>
    var onMovePtz: (UUID, Double, Double) -> Void
    var onAim: (String, Double) -> Void
    var camRecording: Set<String> = []
    /// 울란지 대별 표시. 2대면 무대에 2개 — 각자 자리.
    var lightUnits: [(id: String, name: String, boardId: UUID, index: Int)] = []
    var lightMeters: [String: CGPoint] = [:]
    var onMoveLight: ((String, Double, Double) -> Void)?
    @State private var drag: String?
    @State private var dragAim = false

    /// 고정 무대 칸(크기 설정 UI 없음). 위쪽(작은 y).
    private var stageMark: FloorMark {
        studio.profile.stageMark ?? FloorMark(x: -StageRoom.width * 0.4, y: 1.4, w: StageRoom.width * 0.8, d: 3.2)
    }

    var body: some View {
        GeometryReader { geo in
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(StudioPalette.canvas))
                let room = rect(x0: -StageRoom.width / 2, y0: 0, x1: StageRoom.width / 2, y1: StageRoom.length, size: size)
                context.fill(Path(room), with: .color(StudioPalette.card))
                context.stroke(Path(room), with: .color(StudioPalette.slate), lineWidth: 1.5)
                paintZone(context: context, size: size, mark: stageMark, title: "무대", fill: StudioPalette.accent.opacity(0.18), stroke: StudioPalette.accent.opacity(0.55))
                context.draw(Text("객석").font(.caption2).foregroundColor(StudioPalette.muted), at: CGPoint(x: size.width / 2, y: size.height - 12), anchor: .center)
                let roninBoards: [C3BoardRecord] = {
                    if !gimbals.isEmpty { return gimbals }
                    if let gimbal { return [gimbal] }
                    return []
                }()
                for (idx, board) in roninBoards.enumerated() {
                    let spot = studio.stageSpot(for: board.id)
                    let chosen = selected == board.id.uuidString
                    let aim = spot.homeYaw + (chosen ? liveYaw : 0)
                    let pitch = spot.homePitch + (chosen ? livePitch : 0)
                    // 목표 목업: 두 짐벌 모두 가동 범위 표시.
                    paintMoveRange(
                        context: context,
                        size: size,
                        x: spot.x + Double(idx) * 0.01,
                        y: spot.y,
                        homeAim: spot.homeYaw,
                        halfDegrees: 90
                    )
                    paint(
                        context: context,
                        size: size,
                        x: spot.x,
                        y: spot.y,
                        aim: aim,
                        pitch: pitch,
                        title: "",
                        mark: "rotate.3d",
                        chosen: chosen,
                        useLens: chosen,
                        toRoomEdge: chosen,
                        online: liveC3 == board.id || chosen
                    )
                }
                let lightRows = lightUnits.isEmpty
                    ? studio.profile.c3Boards.filter { $0.duty == .light }.map { (id: $0.id.uuidString, name: $0.name, boardId: $0.id, index: 0) }
                    : lightUnits
                for (i, unit) in lightRows.enumerated() {
                    let place = lightPlace(unit, index: i, count: lightRows.count)
                    paint(
                        context: context,
                        size: size,
                        x: place.x,
                        y: place.y,
                        aim: 0,
                        pitch: 0,
                        title: unit.name,
                        mark: "lightbulb.fill",
                        chosen: selected == unit.id || selected == unit.boardId.uuidString,
                        useLens: false,
                        online: liveC3 == unit.boardId
                    )
                }
                for camera in ptz {
                    let spot = studio.stageSpot(for: camera.id)
                    let pose = ptzPose[camera.id] ?? PtzPose()
                    let chosen = selected == camera.id.uuidString
                    // 줌 0=넓음(~70°), 줌 1=좁음(~12°). 사거리는 방 끝까지.
                    // PTZ는 가동 부채 오버레이 없음(화각만). 부채 조작은 로닌만.
                    let fovDeg = max(12, 70 - pose.zoom * 58)
                    paint(
                        context: context,
                        size: size,
                        x: spot.x,
                        y: spot.y,
                        aim: spot.homeYaw + pose.yaw,
                        pitch: pose.pitch,
                        title: camera.name,
                        mark: "arrow.up.and.down.and.arrow.left.and.right",
                        chosen: chosen,
                        useLens: chosen,
                        degrees: chosen ? fovDeg : nil,
                        throwMeters: nil,
                        toRoomEdge: chosen,
                        online: ptzOnline.contains(camera.id)
                    )
                }
                for (index, camera) in cameras.enumerated() {
                    let place = cameraPlace(camera.id, index: index, count: cameras.count)
                    let chosen = selected == camera.id
                    paint(
                        context: context,
                        size: size,
                        x: place.x,
                        y: place.y,
                        aim: 0,
                        pitch: 0,
                        title: camera.name,
                        mark: symbolName(camera),
                        chosen: chosen,
                        useLens: chosen,
                        online: camerasOnline,
                        recording: camRecording.contains(camera.id)
                    )
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if drag == nil {
                            let body = hit(value.startLocation, size: geo.size)
                            if let body, body != selected || !canAim(body) {
                                drag = body
                                dragAim = false
                            } else if let selected, canAim(selected) {
                                let at = bodyPoint(selected, size: geo.size)
                                let inside = body == selected && hypot(at.x - value.startLocation.x, at.y - value.startLocation.y) < 22
                                drag = selected
                                dragAim = !inside
                            } else {
                                drag = body
                                dragAim = false
                            }
                        }
                        guard let drag else { return }
                        let room = unplan(value.location, size: geo.size)
                        if dragAim, let id = UUID(uuidString: drag) {
                            let spot = studio.stageSpot(for: id)
                            let heading = atan2(room.x - spot.x, room.y - spot.y) * 180 / .pi
                            onAim(drag, heading)
                            return
                        }
                        if lightUnits.contains(where: { $0.id == drag }) {
                            onMoveLight?(drag, room.x, room.y)
                        } else if let id = UUID(uuidString: drag), gimbal?.id == id || gimbals.contains(where: { $0.id == id }) {
                            onMoveGimbal(id, room.x, room.y)
                        } else if let id = UUID(uuidString: drag), ptz.contains(where: { $0.id == id }) {
                            onMovePtz(id, room.x, room.y)
                        } else {
                            onMoveCamera(drag, room.x, room.y)
                        }
                    }
                    .onEnded { _ in
                        drag = nil
                        dragAim = false
                    }
            )
            .onAppear { ensureTopStageLayout() }
        }
    }

    /// 옛 FOH·아래쪽 무대를 버리고 위=무대 고정 칸만 둡니다. 객석쪽(큰 y)에 있던 카메라는 무대 위로 올립니다.
    private func ensureTopStageLayout() {
        let top = FloorMark(x: -StageRoom.width * 0.4, y: 1.4, w: StageRoom.width * 0.8, d: 3.2)
        let markNeeds = studio.profile.fohMark != nil
            || studio.profile.stageMark == nil
            || abs((studio.profile.stageMark?.y ?? 0) - top.y) > 0.05
            || abs((studio.profile.stageMark?.d ?? 0) - top.d) > 0.05
        if markNeeds {
            studio.profile.stageMark = top
            studio.profile.fohMark = nil
        }
        var spots = studio.profile.stageSpots
        var moved = false
        for i in spots.indices where spots[i].y > 4.5 {
            let placed = StageRoom.place(index: i, count: max(spots.count, 1))
            spots[i].x = placed.x
            spots[i].y = placed.y
            moved = true
        }
        if moved { studio.profile.stageSpots = spots }
    }

    private func paintZone(context: GraphicsContext, size: CGSize, mark: FloorMark, title: String, fill: Color, stroke: Color) {
        let box = rect(x0: mark.x, y0: mark.y, x1: mark.x + mark.w, y1: mark.y + mark.d, size: size)
        context.fill(Path(box), with: .color(fill))
        context.stroke(Path(box), with: .color(stroke), lineWidth: 2)
        context.draw(Text(title).font(.caption.weight(.bold)).foregroundColor(.white), at: CGPoint(x: box.midX, y: box.midY), anchor: .center)
    }

    /// soft 가동 팬 범위(절대 홈 시선 기준). hard 120° 미만으로 잘린 soft 반각.
    private func paintMoveRange(
        context: GraphicsContext,
        size: CGSize,
        x: Double,
        y: Double,
        homeAim: Double,
        halfDegrees: Double
    ) {
        let half = StageAxisLimits.softPanHalf(halfDegrees)
        let at = plan(x: x, y: y, size: size)
        var path = Path()
        path.move(to: at)
        for step in 0...20 {
            let deg = homeAim - half + (half * 2) * Double(step) / 20
            let meters = roomReach(x: x, y: y, degrees: deg)
            let end = offset(x: x, y: y, degrees: deg, meters: meters)
            path.addLine(to: plan(x: end.x, y: end.y, size: size))
        }
        path.closeSubpath()
        context.fill(path, with: .color(StudioPalette.accent.opacity(0.14)))
        context.stroke(path, with: .color(StudioPalette.accent.opacity(0.7)),
                       style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
        let tip = offset(x: x, y: y, degrees: homeAim, meters: roomReach(x: x, y: y, degrees: homeAim) * 0.55)
        context.draw(
            Text(half >= 89 ? "가동 범위 180°" : "가동 ±\(Int(half.rounded()))°")
                .font(.caption2.weight(.bold))
                .foregroundColor(StudioPalette.accent),
            at: plan(x: tip.x, y: tip.y, size: size),
            anchor: .center
        )
    }

    /// 좌상단 배치설정 칩과 조명·오프라인 라벨이 겹치지 않게 여유.
    private let pad: CGFloat = 36
    private let brass = Color(red: 0.54, green: 0.42, blue: 0.20)

    private func paint(
        context: GraphicsContext,
        size: CGSize,
        x: Double,
        y: Double,
        aim: Double,
        pitch: Double,
        title: String,
        mark: String,
        chosen: Bool,
        useLens: Bool,
        degrees: Double? = nil,
        throwMeters: Double? = nil,
        toRoomEdge: Bool = false,
        online: Bool = true,
        recording: Bool = false
    ) {
        let at = plan(x: x, y: y, size: size)
        let fov = degrees ?? lens.degrees
        let pitchScale = max(0.2, cos(pitch * .pi / 180))
        let centerReach: Double = {
            if !useLens { return 1.8 }
            if toRoomEdge { return roomReach(x: x, y: y, degrees: aim) }
            let base = throwMeters ?? lens.throwMeters
            return base * pitchScale
        }()
        let recordRed = StudioPalette.record
        if useLens {
            var path = Path()
            path.move(to: at)
            let half = fov / 2
            for step in 0...16 {
                let deg = aim - half + (half * 2) * Double(step) / 16
                let meters = toRoomEdge
                    ? roomReach(x: x, y: y, degrees: deg)
                    : centerReach
                let end = offset(x: x, y: y, degrees: deg, meters: meters)
                path.addLine(to: plan(x: end.x, y: end.y, size: size))
            }
            path.closeSubpath()
            context.fill(path, with: .color(Color(red: 0.55, green: 0.22, blue: 0.24).opacity(0.28)))
            context.stroke(path, with: .color(Color(red: 0.85, green: 0.45, blue: 0.42).opacity(0.55)), lineWidth: 1)
            let tip = offset(x: x, y: y, degrees: aim, meters: centerReach)
            let tipPt = plan(x: tip.x, y: tip.y, size: size)
            context.draw(
                Text(String(format: "%.0f° · %.1f m", fov, centerReach))
                    .font(.caption2)
                    .foregroundColor(brass),
                at: tipPt,
                anchor: .bottom
            )
        }
        var aimLine = Path()
        let tip = offset(x: x, y: y, degrees: aim, meters: useLens ? centerReach : 1.8)
        aimLine.move(to: at)
        aimLine.addLine(to: plan(x: tip.x, y: tip.y, size: size))
        context.stroke(aimLine, with: .color(brass), style: StrokeStyle(lineWidth: chosen ? 2.5 : 1.2, dash: useLens ? [] : [4, 3]))
        let width = pixels(0.7, size: size)
        let height = pixels(0.55, size: size)
        let box = CGRect(x: at.x - width / 2, y: at.y - height / 2, width: width, height: height)
        context.fill(Path(roundedRect: box, cornerRadius: 8), with: .color(Color.white.opacity(chosen ? 0.16 : 0.08)))
        let strokeColor: Color = recording ? recordRed : (chosen ? .white : .white.opacity(0.4))
        context.stroke(Path(roundedRect: box, cornerRadius: 8), with: .color(strokeColor), lineWidth: recording ? 3 : (chosen ? 2 : 1))
        let side = min(width, height) * 0.55
        var icon = context.resolve(Image(systemName: mark))
        icon.shading = .color(.white)
        context.draw(icon, in: CGRect(x: at.x - side / 2, y: at.y - side / 2 - 4, width: side, height: side))
        let state = recording ? "녹화" : (online ? "온라인" : "오프라인")
        let stateColor: Color = recording ? recordRed : (online ? StudioPalette.ok : Color.white.opacity(0.55))
        context.draw(Text(state).font(.caption2.weight(.bold)).foregroundColor(stateColor), at: CGPoint(x: at.x, y: box.maxY - 2), anchor: .bottom)
        context.draw(Text(title).font(.caption2.weight(chosen ? .bold : .regular)).foregroundColor(.white), at: CGPoint(x: at.x, y: box.minY - 4), anchor: .bottom)
    }

    /// 평면 방 경계까지 광선 거리(미터). 화각 부채가 무대 끝까지 닿게 합니다.
    private func roomReach(x: Double, y: Double, degrees: Double) -> Double {
        let r = degrees * .pi / 180
        let dx = sin(r)
        let dy = cos(r)
        let halfW = StageRoom.width * 0.5
        var tMin = 0.0
        var tMax = Double.infinity
        func slab(_ origin: Double, _ dir: Double, _ minB: Double, _ maxB: Double) -> Bool {
            if abs(dir) < 1e-9 {
                return origin >= minB - 1e-6 && origin <= maxB + 1e-6
            }
            var t1 = (minB - origin) / dir
            var t2 = (maxB - origin) / dir
            if t1 > t2 { swap(&t1, &t2) }
            tMin = max(tMin, t1)
            tMax = min(tMax, t2)
            return tMax >= tMin
        }
        guard slab(x, dx, -halfW, halfW), slab(y, dy, 0, StageRoom.length) else { return 0 }
        if !tMax.isFinite || tMax <= 0.02 { return 0 }
        return min(tMax, hypot(StageRoom.width, StageRoom.length))
    }

    /// 위=무대(작은 y), 아래=객석(큰 y).
    private func plan(x: Double, y: Double, size: CGSize) -> CGPoint {
        let nx = (x + StageRoom.width / 2) / StageRoom.width
        let ny = y / StageRoom.length
        return CGPoint(
            x: pad + (size.width - pad * 2) * nx,
            y: pad + (size.height - pad * 2) * ny
        )
    }

    private func unplan(_ point: CGPoint, size: CGSize) -> (x: Double, y: Double) {
        let nx = (point.x - pad) / max(1, size.width - pad * 2)
        let ny = (point.y - pad) / max(1, size.height - pad * 2)
        return (Double(nx) * StageRoom.width - StageRoom.width / 2, Double(ny) * StageRoom.length)
    }

    private func pixels(_ meters: Double, size: CGSize) -> CGFloat {
        let a = plan(x: 0, y: 0, size: size)
        let b = plan(x: meters, y: 0, size: size)
        return hypot(b.x - a.x, b.y - a.y)
    }

    private func offset(x: Double, y: Double, degrees: Double, meters: Double) -> (x: Double, y: Double) {
        let r = degrees * .pi / 180
        return (x + sin(r) * meters, y + cos(r) * meters)
    }

    private func rect(x0: Double, y0: Double, x1: Double, y1: Double, size: CGSize) -> CGRect {
        let a = plan(x: x0, y: y1, size: size)
        let b = plan(x: x1, y: y0, size: size)
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    private func cameraPlace(_ id: String, index: Int, count: Int) -> (x: Double, y: Double) {
        if let saved = meters[id] { return (Double(saved.x), Double(saved.y)) }
        return defaultMeters(index, count: count)
    }

    /// 울란지 한 대씩 따로 자리. 저장된 칸이 없으면 보드 자리 + 좌우 벌림.
    private func lightPlace(
        _ unit: (id: String, name: String, boardId: UUID, index: Int),
        index: Int,
        count: Int
    ) -> (x: Double, y: Double) {
        if let saved = lightMeters[unit.id] {
            return (Double(saved.x), Double(saved.y))
        }
        let spot = studio.stageSpot(for: unit.boardId)
        let spread = count <= 1 ? 0.0 : (Double(index) - Double(count - 1) / 2.0) * 1.8
        // 좌상단 배치설정 slim 칩·오프라인 라벨과 겹치지 않게 조금 아래로.
        return (spot.x + spread, max(spot.y + 0.9, 2.2))
    }

    /// 무대 칸 위쪽(작은 y)에만 기본 배치합니다.
    private func defaultMeters(_ index: Int, count: Int) -> (x: Double, y: Double) {
        let span = min(StageRoom.width * 0.62, Double(max(count - 1, 1)) * 1.6)
        let t = count <= 1 ? 0.5 : Double(index) / Double(max(count - 1, 1))
        return (-span / 2 + span * t, 0.55)
    }

    private func symbolName(_ camera: BoardCamera) -> String {
        let text = (camera.kind + " " + camera.name).lowercased()
        if text.contains("insta") || camera.ble == "CE80" { return "pano" }
        if text.contains("osmo") || camera.ble == "FFF0" { return "video.fill" }
        return "camera.fill"
    }

    private func canAim(_ id: String) -> Bool {
        guard let uuid = UUID(uuidString: id) else { return false }
        if gimbal?.id == uuid { return true }
        return ptz.contains { $0.id == uuid }
    }

    private func bodyPoint(_ id: String, size: CGSize) -> CGPoint {
        guard let uuid = UUID(uuidString: id) else { return .zero }
        let spot = studio.stageSpot(for: uuid)
        return plan(x: spot.x, y: spot.y, size: size)
    }

    private func hit(_ point: CGPoint, size: CGSize) -> String? {
        if let gimbal {
            let spot = studio.stageSpot(for: gimbal.id)
            let at = plan(x: spot.x, y: spot.y, size: size)
            if hypot(at.x - point.x, at.y - point.y) < 28 { return gimbal.id.uuidString }
        }
        for (index, camera) in cameras.enumerated() {
            let place = cameraPlace(camera.id, index: index, count: cameras.count)
            let at = plan(x: place.x, y: place.y, size: size)
            if hypot(at.x - point.x, at.y - point.y) < 28 { return camera.id }
        }
        for camera in ptz {
            let spot = studio.stageSpot(for: camera.id)
            let at = plan(x: spot.x, y: spot.y, size: size)
            if hypot(at.x - point.x, at.y - point.y) < 28 { return camera.id.uuidString }
        }
        let lightRows = lightUnits.isEmpty
            ? studio.profile.c3Boards.filter { $0.duty == .light }.map { (id: $0.id.uuidString, name: $0.name, boardId: $0.id, index: 0) }
            : lightUnits
        for (i, unit) in lightRows.enumerated() {
            let place = lightPlace(unit, index: i, count: lightRows.count)
            let at = plan(x: place.x, y: place.y, size: size)
            if hypot(at.x - point.x, at.y - point.y) < 28 { return unit.id }
        }
        return nil
    }
}

/// 목록이 200으로 확인된 주소만 재생합니다.
private struct LivePicture: View {
    var title: String
    var url: URL
    var recording: Bool = false
    @State private var player: AVPlayer?
    private let recordRed = StudioPalette.record

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold))
            VideoPlayer(player: player)
                .frame(width: 360, height: 200)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(recording ? recordRed : Color.white.opacity(0.2), lineWidth: recording ? 3 : 1)
                )
        }
        .onAppear {
            let next = AVPlayer(url: url)
            player = next
            next.play()
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }
}
