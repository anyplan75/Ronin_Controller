import SwiftUI

/// 세로 한 화면. 위는 상태, 가운데는 조명 한 대씩, 엄지가 닿는 아래는 두 대 함께입니다.
struct LightRootView: View {
    private struct Picked: Identifiable { let id: String }

    @ObservedObject var desk: LightDesk
    @State private var picked: Picked?
    @State private var showSettings = false

    var body: some View {
        ZStack {
            LightTheme.panel.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                boardRow
                lightList
                if desk.hub.lights.count > 1 { bottomBar }
            }
        }
        .preferredColorScheme(.dark)
        .tint(LightTheme.accent)
        .sheet(item: $picked) { LightSheet(desk: desk, id: $0.id) }
        .sheet(isPresented: $showSettings) { LightSettingsSheet(desk: desk) }
    }

    // MARK: - 위

    private var header: some View {
        HStack(spacing: 6) {
            Text(SmartControlLightApp.title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(LightTheme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 2)
            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(LightTheme.ink)
                    .frame(width: 44, height: 36)
                    .modifier(LightBox())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("설정")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.4))
    }

    private var boardRow: some View {
        let status = LightLabel.board(desk.hub.board)
        return VStack(spacing: 8) {
            HStack(spacing: 7) {
                Circle().fill(status.color).frame(width: 9, height: 9)
                Text(status.text).font(.subheadline.weight(.bold)).foregroundStyle(LightTheme.ink).lineLimit(1)
                Text(desk.address).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 2)
                Button { desk.reopen() } label: {
                    Text("다시 연결")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(LightTheme.ink)
                        .padding(.horizontal, 10)
                        .frame(height: 36)
                        .modifier(LightBox())
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 6) {
                tally("연결됨", .linked, LightTheme.online)
                tally("끊김", .lost, LightTheme.waiting)
                tally("모름", .unknown, LightTheme.waiting)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func tally(_ title: String, _ link: LightState.Link, _ color: Color) -> some View {
        let count = desk.hub.count(link)
        return HStack(spacing: 5) {
            Text(title).font(.footnote).foregroundStyle(.secondary)
            Text("\(count)").font(.headline.monospacedDigit().weight(.bold))
                .foregroundStyle(count > 0 ? color : LightTheme.idle)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .modifier(LightBox())
        .accessibilityElement(children: .combine)
    }

    // MARK: - 가운데

    private var lightList: some View {
        ScrollView {
            VStack(spacing: 8) {
                if desk.hub.lights.isEmpty { emptyNote }
                ForEach(desk.hub.lights) { light in
                    LightCard(desk: desk, light: light) { picked = Picked(id: light.id) }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
        .frame(maxHeight: .infinity)
    }

    private var emptyNote: some View {
        Text(desk.hub.board == .online
             ? "보드에 저장된 조명이 없습니다.\n조명을 켜고 설정에서 조명 찾기를 누르세요."
             : "보드에 붙으면 조명이 여기에 나옵니다.\n폰이 보드와 같은 와이파이인지 확인하세요.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
    }

    // MARK: - 아래

    /// 두 대 함께. 조명마다 따로 보내므로 한 대만 실패해도 어느 쪽인지 위 칸에 나옵니다.
    private var bottomBar: some View {
        let lights = desk.hub.lights
        let ids = lights.map(\.id)
        let first = lights[0]
        let ons = Set(lights.map(\.shownOn))
        let turning = Set(lights.filter { desk.hub.phase($0) == .sending && $0.on != $0.shownOn }.map(\.on))
        return VStack(spacing: 4) {
            Text("두 대 함께").font(.caption).foregroundStyle(.secondary)
            LightSwitch(on: ons.count == 1 ? ons.first! : nil, waiting: turning.first ?? nil, height: 52, label: "함께") {
                desk.choose(ids, on: $0)
            }
            LightSlider(
                title: "밝기", unit: "%", range: LightState.brightnessRange, step: 1,
                value: lights.allSatisfy { $0.brightness == first.brightness } ? first.brightness : nil,
                rest: first.brightness, label: "함께 밝기"
            ) { desk.choose(ids, brightness: $0) }
            LightSlider(
                title: "색온도", unit: "K", range: LightState.kelvinRange, step: 100,
                value: lights.allSatisfy { $0.kelvin == first.kelvin } ? first.kelvin : nil,
                rest: first.kelvin, label: "함께 색온도"
            ) { desk.choose(ids, kelvin: $0) }
        }
        .disabled(!desk.hub.canChoose)
        .opacity(desk.hub.canChoose ? 1 : 0.4)
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .background(Color.black.opacity(0.4).ignoresSafeArea(edges: .bottom))
    }
}

/// 조명 한 대. 윗줄을 누르면 이름과 자세한 상태가 열립니다.
struct LightCard: View {
    @ObservedObject var desk: LightDesk
    let light: LightState.Light
    let open: () -> Void

    var body: some View {
        let name = desk.name(light.id)
        let phase = desk.hub.phase(light)
        VStack(alignment: .leading, spacing: 6) {
            Button(action: open) { summary(name, phase) }.buttonStyle(.plain)
            VStack(spacing: 2) {
                LightSwitch(
                    on: light.shownOn, waiting: phase == .sending && light.on != light.shownOn ? light.on : nil,
                    height: 40, label: name
                ) { desk.choose([light.id], on: $0) }
                LightSlider(
                    title: "밝기", unit: "%", range: LightState.brightnessRange, step: 1,
                    value: light.brightness, rest: light.brightness, label: "\(name) 밝기"
                ) { desk.choose([light.id], brightness: $0) }
                LightSlider(
                    title: "색온도", unit: "K", range: LightState.kelvinRange, step: 100,
                    value: light.kelvin, rest: light.kelvin, label: "\(name) 색온도"
                ) { desk.choose([light.id], kelvin: $0) }
            }
            .disabled(!desk.hub.canChoose)
            .opacity(desk.hub.canChoose ? 1 : 0.4)
        }
        .padding(10)
        .background(LightTheme.card, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
    }

    private func summary(_ name: String, _ phase: LightState.Phase) -> some View {
        let link = LightLabel.link(light.link)
        let sent = LightLabel.sent(light, phase)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(name).font(.headline).foregroundStyle(LightTheme.ink).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Circle().fill(link.color).frame(width: 8, height: 8)
                Text(link.text).font(.footnote).foregroundStyle(LightTheme.ink.opacity(0.85)).lineLimit(1).fixedSize()
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.secondary)
            }
            Text(sent.text).font(.footnote).foregroundStyle(sent.color == LightTheme.idle ? Color.secondary : sent.color)
                .lineLimit(1).minimumScaleFactor(0.8)
            if !light.error.isEmpty {
                Text(light.error).font(.footnote).foregroundStyle(LightTheme.waiting)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
