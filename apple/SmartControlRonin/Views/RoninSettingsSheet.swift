import SwiftUI

/// 자주 안 쓰는 것(연결 주소, 짐벌 붙이기, 한계 세부값, 기록)은 여기에 모읍니다.
struct RoninSettingsSheet: View {
    @ObservedObject var desk: RoninDesk
    @ObservedObject private var link: RoninLinkStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmRemove = false

    init(desk: RoninDesk) {
        self.desk = desk
        link = desk.link
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("프리셋을 두 번 눌러 실행", isOn: $desk.twoStep)
                } footer: {
                    Text("켜 두면 잘못 눌렀을 때 짐벌이 바로 돌지 않습니다.")
                }
                ForEach(desk.models) { model in
                    RoninBoardSection(desk: desk, link: link, model: model)
                }
                if desk.model(.third) != nil {
                    Section {
                        Button("로닌 3 빼기", role: .destructive) { confirmRemove = true }
                    }
                } else {
                    Section("로닌 3") {
                        NavigationLink("로닌 추가") { RoninAddForm(desk: desk) }
                    }
                }
                Section("기록") {
                    if link.log.isEmpty {
                        Text("아직 기록이 없습니다.").foregroundStyle(.secondary)
                    }
                    ForEach(Array(link.log.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption).textSelection(.enabled)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("설정")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("닫기") { dismiss() } }
            }
            .alert("로닌 3 빼기", isPresented: $confirmRemove) {
                Button("취소", role: .cancel) {}
                Button("빼기", role: .destructive) { Task { await desk.removeThird() } }
            } message: {
                Text("이 장소에서 로닌 3 의 주소·고정 프리셋·한계가 지워집니다. 다른 두 로닌은 그대로입니다.")
            }
        }
        #if os(macOS)
        .frame(width: 560, height: 680)
        #endif
        .preferredColorScheme(.dark)
    }
}

/// 셋째 로닌을 등록하는 창입니다.
struct RoninAddSheet: View {
    let desk: RoninDesk
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            RoninAddForm(desk: desk)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                }
        }
        #if os(macOS)
        .frame(width: 520, height: 460)
        #endif
        .preferredColorScheme(.dark)
    }
}

/// 기종과 보드를 고르는 칸입니다. 등록하면 스스로 닫힙니다.
struct RoninAddForm: View {
    let desk: RoninDesk
    @Environment(\.dismiss) private var dismiss
    @State private var kind = C3Slot.oled
    @State private var host = ""
    @State private var linkMode = BoardLane.lan.rawValue
    @State private var problem = ""

    var body: some View {
        Form {
            Section("기종") {
                Picker("기종", selection: $kind) {
                    Text("RS2").tag(C3Slot.oled)
                    Text("SC").tag(C3Slot.rmsid)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            Section {
                RoninLinkFields(kind: kind, needsHost: true, host: $host, linkMode: $linkMode)
                if !problem.isEmpty {
                    Text(problem).font(.callout.weight(.semibold)).foregroundStyle(RoninTheme.waiting)
                }
            } header: {
                Text("보드")
            } footer: {
                Text("보드마다 주소가 달라야 합니다. 새 보드의 주소는 RoninControl 의 「처음 연결」에서 정합니다. 그동안 같은 기종의 다른 보드는 꺼 두세요.")
            }
            Section {
                Button("등록") {
                    problem = desk.addThird(kind: kind, host: RoninLinkFields.clean(host), linkMode: linkMode) ?? ""
                    if problem.isEmpty { dismiss() }
                }
                .disabled(!RoninLinkFields.usable(host, linkMode: linkMode, needsHost: true))
            }
        }
        .formStyle(.grouped)
        .navigationTitle("로닌 추가")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onChange(of: kind) { _ in problem = "" }
        .onChange(of: host) { _ in problem = "" }
        .onChange(of: linkMode) { _ in problem = "" }
    }
}

/// 연결 방식과 주소를 적는 줄입니다. 등록 창과 설정 창이 같이 씁니다.
private struct RoninLinkFields: View {
    let kind: C3Slot
    /// 셋째 칸은 정해진 기본 주소가 없어 꼭 적어야 합니다.
    let needsHost: Bool
    @Binding var host: String
    @Binding var linkMode: String

    static func clean(_ host: String) -> String { host.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// 공유 코드(C3BoardRecord)가 다른 대역 주소를 기본 주소로 바꿔 버리므로, 미리 막습니다.
    static func usable(_ host: String, linkMode: String, needsHost: Bool) -> Bool {
        guard linkMode == BoardLane.lan.rawValue else { return true }
        let text = clean(host)
        if text.isEmpty { return !needsHost }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4, text.hasPrefix("192.168.10."), let last = Int(parts[3]) else { return false }
        // 205 는 보드와 공유 코드가 기본 주소로 되돌리는 예전 번호입니다.
        return (1...254).contains(last) && last != 205 && String(last) == parts[3]
    }

    var body: some View {
        Picker("연결 방식", selection: $linkMode) {
            Text("같은 와이파이").tag(BoardLane.lan.rawValue)
            Text("보드 직접 연결").tag(BoardLane.ap.rawValue)
            Text("USB 점검(조종 안 함)").tag(BoardLane.usb.rawValue)
        }
        if linkMode == BoardLane.lan.rawValue {
            TextField("보드 주소", text: $host, prompt: Text(needsHost ? "예: 192.168.10.155" : "비우면 \(kind.defaultHost)"))
                .autocorrectionDisabled()
                #if os(iOS)
                .keyboardType(.numbersAndPunctuation)
                .textInputAutocapitalization(.never)
                #endif
            if !Self.clean(host).isEmpty, !Self.usable(host, linkMode: linkMode, needsHost: needsHost) {
                Text("192.168.10.1 부터 254 사이의 주소만 쓸 수 있습니다(205 제외).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        if linkMode == BoardLane.ap.rawValue {
            Text("이 기기의 와이파이를 「\(kind.softApSsid)」 로 바꾼 뒤 쓰세요. 한 번에 보드 한 대만 붙습니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct RoninBoardSection: View {
    let desk: RoninDesk
    @ObservedObject var link: RoninLinkStore
    @ObservedObject var model: RoninMotionModel
    @State private var host = ""
    @State private var linkMode = BoardLane.lan.rawValue
    @State private var problem = ""
    @State private var busy = false

    private var bay: RoninBay { model.bay }
    private var needsHost: Bool { bay.fixedKind == nil }

    var body: some View {
        let flags = link.linkFlags(bay)
        Section {
            LabeledContent("상태", value: RoninLinkStatus(flags: flags, model: model).text)
            LabeledContent("보드 펌웨어", value: flags.firmware.isEmpty ? "확인 전" : flags.firmware)
            if BoardFirmware.canRaise(from: flags.firmware, to: BoardFirmware.c3) {
                Text("새 펌웨어 \(BoardFirmware.c3) 는 RoninControl 의 로닌 설정에서 올릴 수 있습니다. 그 전에는 빠르게 움직이다 멈춘 뒤 홈을 눌러야 할 때가 있습니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            RoninAngleTrustRows(
                trust: Binding(get: { model.trust }, set: { model.setTrust($0) }),
                homeGap: model.angle.homeGap
            )
            if flags.canReplaceBoard {
                Text("등록한 보드와 고유 번호가 다릅니다. 보드를 새것으로 바꾼 것이 맞을 때만 누르세요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("새 보드로 바꿔 등록") { run { await desk.acceptNewBoard(bay) } }
                    .disabled(busy)
            }
            RoninLinkFields(kind: model.kind, needsHost: needsHost, host: $host, linkMode: $linkMode)
            if !problem.isEmpty {
                Text(problem).font(.callout.weight(.semibold)).foregroundStyle(RoninTheme.waiting)
            }
            Button("저장하고 다시 연결") {
                run { problem = await desk.setLink(bay, host: RoninLinkFields.clean(host), linkMode: linkMode) ?? "" }
            }
            .disabled(
                busy || !RoninLinkFields.usable(host, linkMode: linkMode, needsHost: needsHost)
                    || (RoninLinkFields.clean(host) == saved.host && linkMode == saved.linkMode)
            )
            Button(busy ? "처리 중" : "짐벌 찾기") {
                run { await link.scanRoninGimbals(bay.boardId) }
            }
            .disabled(busy || !flags.canSend)
            ForEach(link.socket(bay).gimbals) { gimbal in
                Button("「\(gimbal.name)」 붙이기") {
                    run { await link.pairRoninGimbal(name: gimbal.name, id: gimbal.id, boardId: bay.boardId) }
                }
                .disabled(busy || !flags.canSend)
                if let user = link.gimbalUser(gimbal.name, except: bay) {
                    Text("\(user) 칸에서 쓰는 짐벌과 이름이 같습니다.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Button("짐벌 깨우기") { run { await link.wakeRonin(boardId: bay.boardId) } }
                .disabled(busy || !flags.canSend)
            if let board = link.board(bay) {
                RoninDeviceSettingsPanel(studio: link, board: board, limits: model.limits)
                    .disabled(!flags.wrongBoard.isEmpty || flags.identifying)
            }
        } header: {
            Text(model.title)
        }
        .onAppear {
            host = saved.host
            linkMode = saved.linkMode
        }
        .onChange(of: host) { _ in problem = "" }
        .onChange(of: linkMode) { _ in problem = "" }
    }

    private var saved: RoninSlotSetup { desk.places.current.setup(bay) }

    private func run(_ work: @escaping () async -> Void) {
        busy = true
        Task {
            await work()
            busy = false
        }
    }
}
