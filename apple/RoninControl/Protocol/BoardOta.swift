import Foundation

/// C3·S3 보드 와이파이 OTA. USB는 비상만. 연결되면 `/version` 을 보고 다르면 `/update` 로 올립니다.
/// TF124: 기동 직후 3대 동시 OTA + bin 메모리 적재가 iPad jetsam/강제종료 원인이라
/// **한 번에 하나만** 올리고, multipart는 임시 파일로 스트리밍합니다.
enum BoardOta {
    /// 이 앱이 보드에 펌웨어를 올려도 되는지. 펌웨어 관리는 RoninControl 이 맡고,
    /// Smart Control - RONIN 은 시작할 때 false 로 꺼 둡니다.
    @MainActor static var uploadsEnabled = true

    /// 슬롯별 기대 펌웨어. RMSID(SC Force)·OLED(RS2)를 섞어 올리지 않습니다.
    static func expectedFw(slot: String) -> String {
        switch slot {
        case "rmsid", "sc": return "1.0.111"
        case "oled", "rs2": return "1.0.111"
        case "s3", "light": return "1.0.90"
        default: return "1.0.111"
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

    static func readVersion(host: String) async -> String? {
        guard let url = LocalHTTP.url(host: host, port: 80, path: "/version") else { return nil }
        do {
            let (_, text) = try await LocalHTTP.get(url, timeout: 4)
            guard let data = text.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let fw = obj["fw"] as? String else { return nil }
            return fw
        } catch {
            return nil
        }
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

    /// 연결 직후 호출. 판본이 같으면 건너뛰고, 다르면 **해당 슬롯** bin 만 올립니다(전역 직렬).
    static func ensureOnConnect(host: String, slot: String, reportedFw: String) async -> Outcome {
        guard await uploadsEnabled else { return .skipped("펌웨어는 RoninControl 앱에서만 올립니다.") }
        return await BoardOtaGate.shared.run {
            await ensureOnConnectUnlocked(host: host, slot: slot, reportedFw: reportedFw)
        }
    }

    private static func ensureOnConnectUnlocked(host: String, slot: String, reportedFw: String) async -> Outcome {
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHost.isEmpty else { return .failed("보드 주소가 없습니다.") }
        let want = expectedFw(slot: slot)
        let current = reportedFw.isEmpty ? await readVersion(host: cleanHost) : reportedFw
        if let current, current == want {
            return .skipped("펌웨어 \(current) 이미 최신입니다.")
        }
        // OLED(.152)·RMSID(.154) bin 을 서로 올리지 않음.
        guard let file = firmwareURL(slot: slot) else {
            return .failed("슬롯 \(slot) 용 펌웨어 bin 이 앱에 없습니다.")
        }
        let result = await upload(host: cleanHost, file: file)
        if case .updated = result {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if let after = await readVersion(host: cleanHost), after == want {
                return .updated("OTA 후 fw \(after) 확인.")
            }
            return .updated("OTA 전송은 끝났습니다. 재연결 후 fw 를 확인하세요.")
        }
        return result
    }
}

/// 앱 전역 OTA 한 줄. 기동 시 3대 동시 `/update` 금지.
actor BoardOtaGate {
    static let shared = BoardOtaGate()
    func run<T: Sendable>(_ work: @Sendable () async -> T) async -> T {
        await work()
    }
}
