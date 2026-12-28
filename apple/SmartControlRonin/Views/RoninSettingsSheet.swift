import SwiftUI

/// 자주 안 쓰는 것(연결 주소, 짐벌 붙이기, 한계 세부값, 기록)은 여기에 모읍니다.
struct RoninSettingsSheet: View {
    @ObservedObject var desk: RoninDesk
    @ObservedObject private var link: RoninLinkStore
    @Environment(\.dismiss) private var dismiss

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
                ForEach(RoninLinkStore.slots) { slot in
                    RoninBoardSection(desk: desk, link: link, slot: slot)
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
        }
        #if os(macOS)
        .frame(width: 560, height: 680)
        #endif
        .preferredColorScheme(.dark)
    }
}

private struct RoninBoardSection: View {
    let desk: RoninDesk
    @ObservedObject var link: RoninLinkStore
    let slot: C3Slot
    @State private var host = ""
    @State private var linkMode = BoardLane.lan.rawValue
    @State private var busy = false

    var body: some View {
        let board = link.board(slot)
        let socket = link.socket(slot)
        Section {
            LabeledContent("상태", value: RoninLinkStatus(flags: link.linkFlags(slot), model: desk.model(slot)).text)
            Picker("연결 방식", selection: $linkMode) {
                Text("같은 와이파이").tag(BoardLane.lan.rawValue)
                Text("보드 직접 연결").tag(BoardLane.ap.rawValue)
                Text("USB 점검(조종 안 함)").tag(BoardLane.usb.rawValue)
            }
            if linkMode == BoardLane.lan.rawValue {
                TextField("보드 주소", text: $host, prompt: Text("비우면 \(slot.defaultHost)"))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never)
                    #endif
                if !hostUsable {
                    Text("192.168.10. 으로 시작하는 주소만 쓸 수 있습니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if linkMode == BoardLane.ap.rawValue {
                Text("이 기기의 와이파이를 「\(slot.softApSsid)」 로 바꾼 뒤 쓰세요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button("저장하고 다시 연결") { desk.setLink(slot, host: cleanHost, linkMode: linkMode) }
                .disabled(!hostUsable || (cleanHost == saved.host && linkMode == saved.linkMode))
            Button(busy ? "찾는 중" : "짐벌 찾기") {
                run { await link.scanRoninGimbals(board.id) }
            }
            .disabled(busy || !link.linkFlags(slot).canSend)
            ForEach(socket.gimbals) { gimbal in
                Button("「\(gimbal.name)」 붙이기") {
                    run { await link.pairRoninGimbal(name: gimbal.name, id: gimbal.id, boardId: board.id) }
                }
                .disabled(busy)
            }
            Button("짐벌 깨우기") { run { await link.wakeRonin(boardId: board.id) } }
                .disabled(busy || !link.linkFlags(slot).canSend)
            RoninDeviceSettingsPanel(studio: link, board: board)
        } header: {
            Text(slot.roleTitle)
        }
        .onAppear {
            host = saved.host
            linkMode = saved.linkMode
        }
    }

    private var saved: RoninSlotSetup { desk.places.current.setup(slot) }
    private var cleanHost: String { host.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// 공유 코드(C3BoardRecord)가 다른 대역 주소를 기본 주소로 바꿔 버리므로, 미리 막습니다.
    private var hostUsable: Bool {
        linkMode != BoardLane.lan.rawValue || cleanHost.isEmpty || cleanHost.hasPrefix("192.168.10.")
    }

    private func run(_ work: @escaping () async -> Void) {
        busy = true
        Task {
            await work()
            busy = false
        }
    }
}
