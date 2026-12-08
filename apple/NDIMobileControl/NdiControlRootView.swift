import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 슬롯별 모든 NDI 미리보기 · 조종 · 장소 세팅 · LAN claim.
struct NdiControlRootView: View {
    @StateObject private var slots = NdiControlSlotStore()
    @StateObject private var ndiSources = PhoneCamNdiSourceBrowser()
    @StateObject private var places = NdiPlaceStore()
    @StateObject private var claims = NdiClaimBus()
    @State private var phoneSlot = 0
    @State private var showDriveSheet = false
    @State private var showPlaceSheet = false
    @State private var placeNameDraft = ""
    @State private var controlLabelDraft = ""
    @State private var pendingNdi: (slot: Int, name: String, holder: String)?
    @State private var showClaimAlert = false

    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)
    private let panel = Color(red: 0.06, green: 0.07, blue: 0.08)

    var body: some View {
        ZStack {
            panel.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                #if os(iOS)
                if UIDevice.current.userInterfaceIdiom == .phone {
                    phoneLayout
                } else {
                    threeColumnLayout
                }
                #else
                threeColumnLayout
                #endif
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showDriveSheet) { driveSheet }
        .sheet(isPresented: $showPlaceSheet) { placeSheet }
        .alert("다른 Control이 사용 중", isPresented: $showClaimAlert) {
            Button("취소", role: .cancel) { pendingNdi = nil }
            Button("인계받기") {
                if let p = pendingNdi {
                    applyNdi(slotIndex: p.slot, name: p.name, forceTake: true)
                }
                pendingNdi = nil
            }
        } message: {
            if let p = pendingNdi {
                Text("\(p.holder) 이(가) 「\(p.name)」 사용 중. 인계하면 그쪽 칸에서 풀립니다. 기기 프리셋은 안 건드립니다.")
            }
        }
        .onAppear {
            wireSlots()
            places.applyCurrent(to: slots.all)
            claims.start()
            if let place = places.currentPlace {
                claims.setPlace(id: place.id, name: place.name)
                if !place.controlLabel.isEmpty {
                    claims.setDisplayName(place.controlLabel)
                }
            }
            claims.publishClaims(from: slots.all)
            ndiSources.start()
            placeNameDraft = places.currentName
            controlLabelDraft = claims.displayName
        }
        .onDisappear {
            claims.stop()
        }
        .onChange(of: claims.note) { n in
            if n.contains("인계") {
                releaseStolenClaims()
            }
        }
    }

    private func wireSlots() {
        for slot in slots.all {
            slot.onAppSettingsChanged = { [weak places, weak claims, weak slots] in
                guard let places, let claims, let slots else { return }
                places.saveCurrent(from: slots.all)
                claims.publishClaims(from: slots.all)
            }
        }
    }

    /// 다른 Control take 시 내 칸에서 같은 NDI/PTZ 해제.
    private func releaseStolenClaims() {
        for peer in claims.peers {
            for claim in peer.claims {
                for slot in slots.all {
                    switch claim.kind {
                    case "ndi":
                        if slot.session.ndiName.caseInsensitiveCompare(claim.key) == .orderedSame {
                            slot.session.ndi.stop()
                            slot.session.ndiName = ""
                            slot.driveNote = "인계됨 · \(peer.displayName)"
                        }
                    case "ptz":
                        if slot.driveKind == .viscaPtz,
                           slot.ptzHostDraft.caseInsensitiveCompare(claim.key) == .orderedSame {
                            slot.setDriveKind(.previewOnly)
                            slot.driveNote = "PTZ 인계됨 · \(peer.displayName)"
                        }
                    case "tcp":
                        if slot.driveKind == .cameraTcp,
                           slot.session.ipDraft.localizedCaseInsensitiveContains(claim.key) {
                            slot.session.disconnect()
                            slot.driveNote = "TCP 인계됨 · \(peer.displayName)"
                        }
                    default:
                        break
                    }
                }
            }
        }
        claims.publishClaims(from: slots.all)
        places.saveCurrent(from: slots.all)
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("NDI Mobile Control")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(ink)
                Text("\(places.currentName) · NDI \(ndiSources.items.count) · peer \(claims.peers.count)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !claims.note.isEmpty {
                    Text(claims.note)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Button("장소") { showPlaceSheet = true }
                .buttonStyle(.bordered)
                .controlSize(.small)
            Button("조종") { showDriveSheet = true }
                .buttonStyle(.bordered)
                .controlSize(.small)
            Button(ndiSources.scanning ? "갱신…" : "NDI") { ndiSources.start() }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.4))
    }

    private var threeColumnLayout: some View {
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { index in
                NdiControlSlotView(
                    slot: slots.slot(index),
                    index: index,
                    ndiSources: ndiSources,
                    claims: claims,
                    onRequestNdi: { name in requestNdi(slotIndex: index, name: name) }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(2)
    }

    private var phoneLayout: some View {
        VStack(spacing: 0) {
            Picker("칸", selection: $phoneSlot) {
                ForEach(0..<3, id: \.self) { i in
                    Text("Cam \(i + 1)").tag(i)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            NdiControlSlotView(
                slot: slots.slot(phoneSlot),
                index: phoneSlot,
                ndiSources: ndiSources,
                claims: claims,
                onRequestNdi: { name in requestNdi(slotIndex: phoneSlot, name: name) }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func requestNdi(slotIndex: Int, name: String) {
        if let holder = claims.holder(kind: "ndi", key: name) {
            pendingNdi = (slotIndex, name, holder.displayName)
            showClaimAlert = true
            return
        }
        applyNdi(slotIndex: slotIndex, name: name, forceTake: false)
    }

    private func applyNdi(slotIndex: Int, name: String, forceTake: Bool) {
        let slot = slots.slot(slotIndex)
        slot.session.ndiName = name
        slot.session.ndi.startReceiving(nameHint: name)
        claims.publishClaims(from: slots.all, forceTake: forceTake)
        places.saveCurrent(from: slots.all)
        slot.driveNote = forceTake ? "NDI 인계 · \(name)" : "NDI · \(name)"
    }

    private var placeSheet: some View {
        NavigationStack {
            List {
                Section("지금 장소") {
                    TextField("장소 이름", text: $placeNameDraft)
                    TextField("Control 표시 이름(claim)", text: $controlLabelDraft)
                    Text("세션 \(String(claims.sessionId.prefix(8))) · UDP \(NdiClaimBus.port)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Button("이 장소에 저장(칸·연결·앱프리셋·속도)") {
                        if !controlLabelDraft.isEmpty {
                            claims.setDisplayName(controlLabelDraft)
                        }
                        places.saveCurrent(from: slots.all, nameOverride: placeNameDraft)
                        if let i = places.places.firstIndex(where: { $0.id == places.currentPlaceId }) {
                            // controlLabel on place — save via rename path
                            var copy = places.places
                            // use saveCurrent then patch label through rename + direct
                            _ = i
                        }
                        patchControlLabel()
                        claims.setPlace(id: places.currentPlaceId, name: places.currentName)
                        claims.publishClaims(from: slots.all)
                    }
                    Button("새 장소로 저장") {
                        places.saveAsNew(name: placeNameDraft.isEmpty ? "새 장소" : placeNameDraft, from: slots.all)
                        patchControlLabel()
                        placeNameDraft = places.currentName
                        claims.setPlace(id: places.currentPlaceId, name: places.currentName)
                        claims.publishClaims(from: slots.all)
                    }
                    Text("기기 본체 PTZ/Osmo 프리셋·메모리는 저장·덮어쓰지 않음.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if !places.note.isEmpty {
                        Text(places.note).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Section("장소 선택") {
                    ForEach(places.places) { place in
                        Button {
                            places.selectPlace(place.id, applyTo: slots.all)
                            placeNameDraft = place.name
                            claims.setPlace(id: place.id, name: place.name)
                            if !place.controlLabel.isEmpty {
                                claims.setDisplayName(place.controlLabel)
                                controlLabelDraft = place.controlLabel
                            }
                            claims.publishClaims(from: slots.all, forceTake: false)
                            showPlaceSheet = false
                        } label: {
                            HStack {
                                Text(place.name)
                                Spacer()
                                if place.id == places.currentPlaceId {
                                    Text("사용중").font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .onDelete { idx in
                        for i in idx {
                            let id = places.places[i].id
                            places.deletePlace(id, applyTo: slots.all)
                        }
                        placeNameDraft = places.currentName
                        claims.setPlace(id: places.currentPlaceId, name: places.currentName)
                        claims.publishClaims(from: slots.all)
                    }
                }
                Section("LAN Control (\(claims.peers.count))") {
                    if claims.peers.isEmpty {
                        Text("다른 Control 없음 · 같은 Wi‑Fi · 로컬 네트워크 허용")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(claims.peers) { peer in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(peer.displayName).font(.subheadline.weight(.semibold))
                            Text("장소 \(peer.placeName.isEmpty ? "—" : peer.placeName) · claim \(peer.claims.count)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            ForEach(peer.claims, id: \.self) { c in
                                Text("Cam\(c.slot + 1) \(c.kind) \(c.key)")
                                    .font(.caption2)
                            }
                        }
                    }
                }
            }
            .navigationTitle("장소·claim")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { showPlaceSheet = false }
                }
            }
        }
    }

    private func patchControlLabel() {
        places.renameCurrent(placeNameDraft)
        // controlLabel stored on profile
        places.saveCurrent(from: slots.all, nameOverride: placeNameDraft)
        // direct mutate via select after updating store method
        places.setControlLabel(controlLabelDraft)
        claims.setDisplayName(controlLabelDraft.isEmpty ? claims.displayName : controlLabelDraft)
    }

    private var driveSheet: some View {
        let slot = slots.slot(phoneSlot)
        let session = slot.session
        let ble = session.ble
        return NavigationStack {
            List {
                Section("Cam \(phoneSlot + 1) 조종") {
                    Picker("백엔드", selection: Binding(
                        get: { slot.driveKind },
                        set: { slot.setDriveKind($0) }
                    )) {
                        ForEach(NdiControlSlotModel.DriveKind.allCases) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    .pickerStyle(.inline)
                    Text("NDI 미리보기 + 조종 백엔드. 프리셋·장소는 앱 로컬만.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Section("Osmo BLE") {
                    Text(ble.isDriveReady
                         ? "연결됨 · \(ble.linkedName.isEmpty ? ble.linkedKind.title : ble.linkedName)"
                         : "미연결 · DJI Mimo 앱 끊고 스캔")
                        .font(.caption)
                    Text(ble.note).font(.caption2).foregroundStyle(.secondary)
                    Button(ble.phase == .scanning ? "스캔 중…" : "OM 스캔") {
                        slot.setDriveKind(.osmoBle)
                        ble.showAllNearby = false
                        ble.startScan()
                    }
                    Button("근처 전부") {
                        ble.showAllNearby = true
                        ble.startScan()
                    }
                    Button("끊기") {
                        ble.disconnect()
                        session.gimbalName = ""
                        session.bleStatus = "idle"
                    }
                    let list = ble.showAllNearby ? ble.rawNearby : ble.seen
                    ForEach(list) { item in
                        Button("\(item.kind.title) \(item.name) · \(item.rssi)dBm") {
                            slot.setDriveKind(.osmoBle)
                            ble.connect(item)
                            session.gimbalName = item.name
                            session.bleStatus = "linking"
                        }
                    }
                }
            }
            .navigationTitle("조종")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { showDriveSheet = false }
                }
            }
            .onReceive(ble.$phase) { phase in
                if phase == .ready || phase == .writing {
                    session.bleStatus = ble.bleStatusText
                    if !ble.linkedName.isEmpty { session.gimbalName = ble.linkedName }
                }
            }
        }
    }
}

@MainActor
final class NdiControlSlotStore: ObservableObject {
    private let slots: [NdiControlSlotModel]

    var all: [NdiControlSlotModel] { slots }

    init() {
        slots = (0..<3).map { NdiControlSlotModel(index: $0) }
    }

    func slot(_ index: Int) -> NdiControlSlotModel {
        slots[max(0, min(2, index))]
    }
}
