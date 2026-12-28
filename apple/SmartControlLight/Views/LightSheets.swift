import SwiftUI

/// 조명 한 대의 이름과 상태입니다.
struct LightSheet: View {
    @ObservedObject var desk: LightDesk
    let id: String
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                if let light = desk.hub.light(id) {
                    VStack(alignment: .leading, spacing: 10) {
                        rename(light)
                        status(light)
                    }
                    .padding(12)
                }
            }
            .background(LightTheme.panel.ignoresSafeArea())
            .navigationTitle(desk.name(id))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("닫기") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
        .tint(LightTheme.accent)
        .onAppear { name = desk.names[id] ?? "" }
    }

    private func rename(_ light: LightState.Light) -> some View {
        LightSection("이름", note: "이 폰에만 저장됩니다. 비우고 저장하면 원래 이름으로 돌아갑니다.") {
            TextField(light.name, text: $name)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .padding(.horizontal, 10)
                .frame(height: 44)
                .modifier(LightBox())
                .accessibilityLabel("조명 이름")
                .onChange(of: name) { if $0.count > LightDesk.nameLimit { name = String($0.prefix(LightDesk.nameLimit)) } }
            LightWideButton("이름 저장", selected: true) {
                desk.rename(id, to: name)
                dismiss()
            }
        }
    }

    private func status(_ light: LightState.Light) -> some View {
        let link = LightLabel.link(light.link)
        let sent = LightLabel.sent(light, desk.hub.phase(light))
        return LightSection("상태", note: "조명은 받은 값을 답해 주지 않습니다. 여기 값은 보드가 답한 것이고, 조명 단추나 다른 기기로 바꾼 것은 나오지 않습니다.") {
            line("연결", link.text)
            line("보낸 값", sent.text)
            if let rssi = light.rssi { line("블루투스 신호", "\(rssi) dBm") }
            line("블루투스 이름", light.name)
            if light.id.contains(":") { line("고유번호", light.id) }
            if !light.error.isEmpty { Text(light.error).font(.footnote).foregroundStyle(LightTheme.waiting) }
        }
    }

    private func line(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.footnote)
    }
}

/// 보드 주소, 조명 찾기, 기록. 와이파이 첫 설정과 펌웨어 올리기는 RoninControl 에 둡니다.
struct LightSettingsSheet: View {
    @ObservedObject var desk: LightDesk
    @Environment(\.dismiss) private var dismiss
    @State private var lane = BoardLane.lan
    @State private var host = ""
    @State private var askAuto = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    search
                    link
                    LightSection("보드 정보") {
                        ForEach(desk.boardInfo, id: \.title) { row in
                            HStack {
                                Text(row.title).foregroundStyle(.secondary)
                                Spacer(minLength: 8)
                                Text(row.value).monospacedDigit().textSelection(.enabled)
                            }
                            .font(.footnote)
                        }
                    }
                    LightSection("기록") {
                        if desk.log.isEmpty { Text("아직 없습니다.").font(.footnote).foregroundStyle(.secondary) }
                        ForEach(Array(desk.log.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(12)
            }
            .background(LightTheme.panel.ignoresSafeArea())
            .navigationTitle("설정")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("닫기") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
        .tint(LightTheme.accent)
        .onAppear {
            lane = desk.lane
            host = desk.lanHost
        }
        .alert("자동 붙이기", isPresented: $askAuto) {
            Button("취소", role: .cancel) {}
            Button("다시 채우기") { desk.search(.auto) }
        } message: {
            Text("보드에 저장된 조명을 지우고, 지금 찾은 조명으로 두 칸을 다시 채웁니다.")
        }
    }

    private var search: some View {
        let ready = desk.hub.board == .online
        return LightSection("조명 찾기", note: "찾는 동안 몇 초쯤 조명 조절이 멈춥니다. 이미 붙은 조명은 목록에 안 나올 수 있습니다. 칸은 두 개뿐이라, 다 찼을 때 새 조명을 붙이면 둘째 칸이 바뀝니다.") {
            HStack(spacing: 6) {
                LightWideButton("조명 찾기", selected: true) { desk.search(.scan) }
                LightWideButton("자동 붙이기") { askAuto = true }
            }
            .disabled(!ready)
            .opacity(ready ? 1 : 0.4)
            if desk.hub.searching {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("보드의 답을 기다리는 중").font(.footnote).foregroundStyle(.secondary)
                }
            } else if !desk.hub.choreNote.isEmpty {
                Text(desk.hub.choreNote).font(.footnote).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(desk.hub.found) { item in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(desk.names[item.id] ?? item.name).font(.subheadline).lineLimit(1)
                        Text(item.id).font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    LightWideButton("붙이기") { desk.search(.pair, id: item.id, name: item.name) }
                        .frame(width: 84)
                        .disabled(!ready)
                        .opacity(ready ? 1 : 0.4)
                        .accessibilityLabel("\(item.name) 붙이기")
                }
            }
        }
    }

    private var link: some View {
        let usable = LightDesk.usableHost(host)
        return LightSection("보드 연결", note: "보드 와이파이 첫 설정과 펌웨어 올리기는 RoninControl 앱에서 합니다.") {
            Picker("연결 방식", selection: $lane) {
                ForEach(BoardLane.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            if lane == .lan {
                TextField(BoardLane.lan.host, text: $host)
                    .keyboardType(.decimalPad)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 10)
                    .frame(height: 44)
                    .modifier(LightBox())
                    .accessibilityLabel("보드 주소")
                Text(usable ? "비워 두면 \(BoardLane.lan.host) 입니다." : "192.168.10.1 부터 192.168.10.254 까지만 쓸 수 있습니다.")
                    .font(.footnote)
                    .foregroundStyle(usable ? Color.secondary : LightTheme.waiting)
            } else {
                Text(lane.detail).font(.footnote).foregroundStyle(.secondary)
            }
            LightWideButton("저장하고 연결", selected: true) {
                desk.setLink(lane, host: lane == .lan ? host : desk.lanHost)
                dismiss()
            }
            .disabled(lane == .lan && !usable)
            .opacity(lane == .lan && !usable ? 0.4 : 1)
        }
    }
}

struct LightWideButton: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    init(_ title: String, selected: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.selected = selected
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(selected ? Color.white : LightTheme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .modifier(LightBox(selected: selected))
        }
        .buttonStyle(.plain)
    }
}

struct LightSection<Content: View>: View {
    let title: String
    let note: String?
    let content: Content

    init(_ title: String, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.bold)).foregroundStyle(LightTheme.ink)
            content
            if let note {
                Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(LightTheme.card, in: RoundedRectangle(cornerRadius: 8))
    }
}
