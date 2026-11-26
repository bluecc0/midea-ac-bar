import Foundation

enum BridgeError: LocalizedError {
    case backendNotFound(String)
    case processFailed(String)
    case invalidJSON(String)
    case remoteError(String)
    case timeout

    var errorDescription: String? {
        switch self {
        case .backendNotFound(let msg): return msg
        case .processFailed(let msg): return msg
        case .invalidJSON(let msg): return msg
        case .remoteError(let msg): return msg
        case .timeout: return "本地控制服务响应超时，正在自动重启。"
        }
    }
}

struct DevicesEvent: Decodable {
    let event: String
    let configured: Bool?
    let data: [ACDevice]?
}

/// Talks to a single long-running Python daemon (`midea_bridge.py serve`)
/// over newline-delimited JSON. The daemon keeps persistent LAN connections
/// to every AC, so commands go out instantly and status is pushed back.
final class BridgeClient: @unchecked Sendable {
    private let pythonPath: String
    private let scriptPath: String
    private let queue = DispatchQueue(label: "midea.bridge")

    private var process: Process?
    private var stdinHandle: FileHandle?
    private var buffer = Data()
    private var pending: [Int: CheckedContinuation<Data, Error>] = [:]
    private var nextID = 1
    private var restartScheduled = false

    /// Called on the main thread with every pushed `devices` event.
    var onEvent: (@MainActor (DevicesEvent) -> Void)?

    init() {
        let fm = FileManager.default
        var list: [(String, String)] = []
        if let envBackend = ProcessInfo.processInfo.environment["MIDEA_AC_BACKEND"], !envBackend.isEmpty {
            list.append(("\(envBackend)/.venv/bin/python", "\(envBackend)/midea_bridge.py"))
        }
        if let resURL = Bundle.main.resourceURL {
            let backend = resURL.appendingPathComponent("backend")
            list.append((backend.appendingPathComponent(".venv/bin/python").path,
                         backend.appendingPathComponent("midea_bridge.py").path))
        }
        // When launched from <repo>/dist/MideaACBar.app
        let repoBackend = Bundle.main.bundleURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("backend")
        list.append((repoBackend.appendingPathComponent(".venv/bin/python").path,
                     repoBackend.appendingPathComponent("midea_bridge.py").path))
        let cwdBackend = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("backend")
        list.append((cwdBackend.appendingPathComponent(".venv/bin/python").path,
                     cwdBackend.appendingPathComponent("midea_bridge.py").path))

        let found = list.first { fm.isExecutableFile(atPath: $0.0) && fm.fileExists(atPath: $0.1) } ?? list.last!
        pythonPath = found.0
        scriptPath = found.1
    }

    func start() {
        queue.async { self.launchLocked() }
    }

    // MARK: - Public API

    func fetchStatus() async throws -> (configured: Bool, devices: [ACDevice]) {
        let resp: BridgeResponse<[ACDevice]> = try await request(["cmd": "status"], timeout: 10)
        return (resp.configured ?? false, resp.data ?? [])
    }

    func rescan() async throws -> (configured: Bool, devices: [ACDevice]) {
        let resp: BridgeResponse<[ACDevice]> = try await request(["cmd": "rescan"], timeout: 30)
        return (resp.configured ?? false, resp.data ?? [])
    }

    func authenticate(account: String, password: String) async throws -> [ACDevice] {
        let resp: BridgeResponse<[ACDevice]> = try await request(
            ["cmd": "auth", "account": account, "password": password],
            timeout: 90
        )
        return resp.data ?? []
    }

    func control(
        deviceID: Int64,
        power: Bool? = nil,
        temp: Double? = nil,
        mode: ACMode? = nil,
        fan: ACFanSpeed? = nil,
        eco: Bool? = nil,
        sleep: Bool? = nil,
        swing: Bool? = nil
    ) async throws -> ACDevice {
        var payload: [String: Any] = ["cmd": "control", "device_id": deviceID]
        if let power { payload["power"] = power ? "on" : "off" }
        if let temp { payload["temp"] = temp }
        if let mode { payload["mode"] = mode.cliName }
        if let fan { payload["fan"] = fan.cliName }
        if let eco { payload["eco"] = eco ? "on" : "off" }
        if let sleep { payload["sleep"] = sleep ? "on" : "off" }
        if let swing { payload["swing"] = swing ? "on" : "off" }
        let resp: BridgeResponse<ACDevice> = try await request(payload, timeout: 10)
        guard let device = resp.data else {
            throw BridgeError.remoteError(resp.error ?? "未返回设备状态")
        }
        return device
    }

    // MARK: - Transport

    private func request<T: Decodable>(_ payload: [String: Any], timeout: TimeInterval) async throws -> BridgeResponse<T> {
        let data: Data = try await withCheckedThrowingContinuation { cont in
            queue.async {
                self.launchLocked()
                guard let handle = self.stdinHandle else {
                    cont.resume(throwing: BridgeError.backendNotFound("未找到本地控制服务，请检查 backend/.venv 是否完整。"))
                    return
                }
                let id = self.nextID
                self.nextID += 1
                var body = payload
                body["id"] = id
                guard var line = try? JSONSerialization.data(withJSONObject: body) else {
                    cont.resume(throwing: BridgeError.invalidJSON("请求编码失败"))
                    return
                }
                line.append(0x0A)
                self.pending[id] = cont
                do {
                    try handle.write(contentsOf: line)
                } catch {
                    self.pending.removeValue(forKey: id)
                    cont.resume(throwing: BridgeError.processFailed("写入控制服务失败: \(error.localizedDescription)"))
                    return
                }
                self.queue.asyncAfter(deadline: .now() + timeout) {
                    if let c = self.pending.removeValue(forKey: id) {
                        c.resume(throwing: BridgeError.timeout)
                    }
                }
            }
        }

        let decoded: BridgeResponse<T>
        do {
            decoded = try JSONDecoder().decode(BridgeResponse<T>.self, from: data)
        } catch {
            throw BridgeError.invalidJSON("解析返回数据失败: \(String(data: data, encoding: .utf8) ?? "")")
        }
        if !decoded.ok {
            throw BridgeError.remoteError(decoded.error ?? "操作失败")
        }
        return decoded
    }

    private func launchLocked() {
        guard process == nil else { return }
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: pythonPath), fm.fileExists(atPath: scriptPath) else { return }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: pythonPath)
        p.arguments = ["-u", scriptPath, "serve"]
        var env = ProcessInfo.processInfo.environment
        env["PYTHONUNBUFFERED"] = "1"
        p.environment = env

        let inPipe = Pipe()
        let outPipe = Pipe()
        p.standardInput = inPipe
        p.standardOutput = outPipe
        p.standardError = Self.logHandle() ?? FileHandle.nullDevice

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let chunk = h.availableData
            guard let self else { return }
            self.queue.async { self.consume(chunk) }
        }
        p.terminationHandler = { [weak self] _ in
            guard let self else { return }
            self.queue.async { self.handleExit() }
        }

        do {
            try p.run()
            process = p
            stdinHandle = inPipe.fileHandleForWriting
            buffer.removeAll()
        } catch {
            process = nil
            stdinHandle = nil
        }
    }

    private func handleExit() {
        process = nil
        stdinHandle = nil
        buffer.removeAll()
        let waiting = pending
        pending.removeAll()
        for (_, c) in waiting {
            c.resume(throwing: BridgeError.processFailed("本地控制服务已退出，正在重启…"))
        }
        guard !restartScheduled else { return }
        restartScheduled = true
        queue.asyncAfter(deadline: .now() + 1.0) {
            self.restartScheduled = false
            self.launchLocked()
        }
    }

    private func consume(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        buffer.append(chunk)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<nl)
            buffer.removeSubrange(buffer.startIndex...nl)
            handleLine(line)
        }
    }

    private func handleLine(_ line: Data) {
        guard !line.isEmpty,
              let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        if let id = obj["id"] as? Int {
            if let c = pending.removeValue(forKey: id) {
                c.resume(returning: line)
            }
            return
        }
        if obj["event"] != nil,
           let event = try? JSONDecoder().decode(DevicesEvent.self, from: line),
           let handler = onEvent {
            DispatchQueue.main.async {
                MainActor.assumeIsolated { handler(event) }
            }
        }
    }

    private static func logHandle() -> FileHandle? {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/midea-ac-bar", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("bridge.log")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        return try? FileHandle(forWritingTo: url)
    }
}
