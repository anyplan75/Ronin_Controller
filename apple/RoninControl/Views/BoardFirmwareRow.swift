import SwiftUI

/// 보드 펌웨어 버전과 「올리기」 단추입니다. 단추는 보드가 앱에 든 것보다 옛 버전일 때만 나옵니다.
/// 보드가 다시 켜지며 짐벌·조명이 잠시 끊기므로, 누르면 한 번 더 묻습니다.
struct BoardFirmwareRow: View {
    @ObservedObject var socket: C3JobSocket
    let board: C3BoardRecord
    /// 올린 뒤 다시 붙을 때 부릅니다.
    let reconnect: () -> Void

    @State private var asking = false
    @State private var busy = false
    @State private var result = ""

    private var slot: String { board.boardSlot?.rawValue ?? "" }
    private var bundled: String { BoardOta.bundledFw(slot: slot) }
    private var canRaise: Bool { socket.state == .online && BoardFirmware.canRaise(from: socket.firmware, to: bundled) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(socket.firmware.isEmpty ? "보드 펌웨어 확인 전" : "보드 펌웨어 \(socket.firmware)")
                .font(.caption2)
                .foregroundStyle(.secondary)
            if canRaise || busy {
                Button(busy ? "올리는 중 · 전원을 끄지 마세요" : "펌웨어 \(bundled) 로 올리기") { asking = true }
                    .buttonStyle(DeskButtonStyle(expand: true))
                    .disabled(busy)
            }
            if !result.isEmpty {
                Text(result)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .alert("보드 펌웨어를 올릴까요?", isPresented: $asking) {
            Button("취소", role: .cancel) {}
            Button("\(bundled) 로 올리기") { Task { await raise() } }
        } message: {
            Text("\(socket.firmware) → \(bundled). 보드가 다시 켜지는 동안 조종할 수 없습니다. 예배나 촬영 중에는 누르지 마세요.")
        }
    }

    private func raise() async {
        busy = true
        defer { busy = false }
        switch await BoardOta.raise(host: board.socketHost, slot: slot) {
        case .skipped(let text), .failed(let text):
            result = text
        case .updated(let text):
            result = text
            reconnect()
        }
    }
}
