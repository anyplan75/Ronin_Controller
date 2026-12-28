import Foundation

/// C3·S3 보드에 와이파이로 펌웨어를 올립니다. USB 는 비상용입니다.
///
/// 연결만으로는 올리지 않습니다. 사용자가 `BoardFirmwareRow` 의 확인 단추를 눌렀을 때만, 그것도
/// 보드가 확실히 더 옛 버전일 때만 올립니다. 옛 버전으로 되돌리는 길은 없습니다.
enum BoardOta {
    /// 이 앱에 들어 있는 펌웨어 버전입니다. C3 두 보드는 `BoardFirmware.c3` 한 곳에서 정합니다.
    static func bundledFw(slot: String) -> String {
        switch slot {
        case "s3", "light": return "1.0.88"
        default: return BoardFirmware.c3
        }
    }

    enum Outcome: Equatable {
        case skipped(String)
        case updated(String)
        case failed(String)
    }

    /// 슬롯별 묶인 bin 이름입니다. `RoninControl/Firmware/` 아래에 둡니다.
    static func resourceName(slot: String) -> String? {
        switch slot {
        case "oled", "rs2": return "firmware-c3-oled"
        case "rmsid", "sc": return "firmware-c3-rmsid"
        case "s3", "light": return "firmware-s3-light"
        default: return nil
        }
    }

    static func readVersion(host: String) async -> (fw: String, slot: String)? {
        guard let url = LocalHTTP.url(host: host, port: 80, path: "/version"),
              let (_, text) = try? await LocalHTTP.get(url, timeout: 4),
              let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let fw = obj["fw"] as? String else { return nil }
        return (fw, obj["slot"] as? String ?? "")
    }

    static func firmwareURL(slot: String) -> URL? {
        guard let name = resourceName(slot: slot) else { return nil }
        if let bundled = Bundle.main.url(forResource: name, withExtension: "bin") {
            return bundled
        }
        #if os(macOS)
        // 맥 개발용: 저장소 빌드 산출물을 찾습니다.
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates: [String]
        switch slot {
        case "oled", "rs2":
            candidates = ["Dev/Ronin_Controller/esp32-c3/.pio/build/c3-oled/firmware.bin"]
        case "rmsid", "sc":
            candidates = ["Dev/Ronin_Controller/esp32-c3/.pio/build/c3-rmsid/firmware.bin"]
        case "s3", "light":
            candidates = ["Dev/Ronin_Controller/esp32-c3/.pio/build/s3-light/firmware.bin"]
        default:
            candidates = []
        }
        for rel in candidates {
            let url = home.appendingPathComponent(rel)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        #endif
        return nil
    }

    /// multipart를 임시 파일에 쓰고 uploadTask로 보냅니다(전량 httpBody 적재 금지).
    static func upload(host: String, file: URL) async -> Outcome {
        guard let url = LocalHTTP.url(host: host, port: 80, path: "/update") else {
            return .failed("OTA 주소를 만들지 못했습니다.")
        }
        let boundary = "RoninOTA\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ronin-ota-\(UUID().uuidString).multipart")
        defer { try? FileManager.default.removeItem(at: tmp) }

        do {
            FileManager.default.createFile(atPath: tmp.path, contents: nil)
            let out = try FileHandle(forWritingTo: tmp)
            func write(_ s: String) throws {
                guard let d = s.data(using: .utf8) else { return }
                try out.write(contentsOf: d)
            }
            try write("--\(boundary)\r\n")
            try write("Content-Disposition: form-data; name=\"update\"; filename=\"firmware.bin\"\r\n")
            try write("Content-Type: application/octet-stream\r\n\r\n")
            let bin = try FileHandle(forReadingFrom: file)
            while true {
                let chunk = try bin.read(upToCount: 256 * 1024) ?? Data()
                if chunk.isEmpty { break }
                try out.write(contentsOf: chunk)
            }
            try bin.close()
            try write("\r\n--\(boundary)--\r\n")
            try out.close()
        } catch {
            return .failed("OTA 임시 파일을 만들지 못했습니다: \(error.localizedDescription)")
        }

        var request = URLRequest(url: url, timeoutInterval: 180)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        do {
            let (data, response) = try await URLSession.shared.upload(for: request, fromFile: tmp)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let text = String(data: data, encoding: .utf8) ?? ""
            if code == 200, text.trimmingCharacters(in: .whitespacesAndNewlines) == "ok" {
                return .updated("와이파이 OTA 로 \(file.lastPathComponent) 를 올렸습니다.")
            }
            return .failed("OTA HTTP \(code) \(text)")
        } catch {
            return .failed("OTA 전송 실패: \(error.localizedDescription)")
        }
    }

    /// 보드에 지금 버전을 직접 물어본 뒤, 더 옛 버전일 때만 올립니다. 한 번에 한 보드만 올립니다.
    @MainActor
    static func raise(host: String, slot: String) async -> Outcome {
        guard !raising else { return .failed("다른 보드에 올리는 중입니다. 끝난 뒤 다시 눌러 주세요.") }
        raising = true
        defer { raising = false }
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let want = bundledFw(slot: slot)
        guard let board = await readVersion(host: host) else {
            return .failed("보드 버전을 읽지 못해 올리지 않았습니다.")
        }
        guard board.slot.isEmpty || board.slot == slot else {
            return .failed("이 주소에는 다른 보드(\(board.slot))가 있어 올리지 않았습니다.")
        }
        guard BoardFirmware.canRaise(from: board.fw, to: want) else {
            return .skipped("보드가 \(board.fw) 라 올리지 않았습니다.")
        }
        guard let file = firmwareURL(slot: slot), let bin = try? Data(contentsOf: file, options: .mappedIfSafe),
              bin.range(of: Data((want + "\0").utf8)) != nil else {
            return .failed("앱에 \(want) 펌웨어 파일이 없습니다.")
        }
        let result = await upload(host: host, file: file)
        guard case .updated = result else { return result }
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        guard await readVersion(host: host)?.fw == want else {
            return .updated("보냈습니다. 다시 연결된 뒤 버전을 확인하세요.")
        }
        return .updated("\(want) 로 올렸습니다.")
    }

    @MainActor private static var raising = false
}
