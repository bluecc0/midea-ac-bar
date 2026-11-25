import Foundation

enum BridgeError: LocalizedError {
    case backendNotFound(String)
    case processFailed(String)
    case invalidJSON(String)
    case remoteError(String)

    var errorDescription: String? {
        switch self {
        case .backendNotFound(let msg): return msg
        case .processFailed(let msg): return msg
        case .invalidJSON(let msg): return msg
        case .remoteError(let msg): return msg
        }
    }
}

final class BridgeClient: Sendable {
    private let pythonPath: String
    private let scriptPath: String

    init() {
        let fm = FileManager.default
        let candidates: [(String, String)] = {
            var list: [(String, String)] = []
            if let envBackend = ProcessInfo.processInfo.environment["MIDEA_AC_BACKEND"], !envBackend.isEmpty {
                list.append((
                    "\(envBackend)/.venv/bin/python",
                    "\(envBackend)/midea_bridge.py"
                ))
            }
            if let resURL = Bundle.main.resourceURL {
                let backend = resURL.appendingPathComponent("backend")
                list.append((
                    backend.appendingPathComponent(".venv/bin/python").path,
                    backend.appendingPathComponent("midea_bridge.py").path
                ))
            }
            // When launched from <repo>/dist/MideaACBar.app
            let repoBackend = Bundle.main.bundleURL
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("backend")
            list.append((
                repoBackend.appendingPathComponent(".venv/bin/python").path,
                repoBackend.appendingPathComponent("midea_bridge.py").path
            ))
            let cwdBackend = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("backend")
            list.append((
                cwdBackend.appendingPathComponent(".venv/bin/python").path,
                cwdBackend.appendingPathComponent("midea_bridge.py").path
            ))
            return list
        }()

        if let found = candidates.first(where: { fm.isExecutableFile(atPath: $0.0) && fm.fileExists(atPath: $0.1) }) {
            self.pythonPath = found.0
            self.scriptPath = found.1
        } else {
            self.pythonPath = candidates.last!.0
            self.scriptPath = candidates.last!.1
        }
    }

    func fetchStatus() async throws -> (configured: Bool, devices: [ACDevice]) {
        let resp: BridgeResponse<[ACDevice]> = try await run(args: ["status"])
        return (resp.configured ?? false, resp.data ?? [])
    }

    func rescan() async throws -> (configured: Bool, devices: [ACDevice]) {
        let resp: BridgeResponse<[ACDevice]> = try await run(args: ["rescan"])
        return (resp.configured ?? false, resp.data ?? [])
    }

    func authenticate(account: String, password: String) async throws -> [ACDevice] {
        let resp: BridgeResponse<[ACDevice]> = try await run(
            args: ["auth", "--account", account],
            stdinText: password + "\n"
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
        var args = ["control", "--id", String(deviceID)]
        if let power {
            args += ["--power", power ? "on" : "off"]
        }
        if let temp {
            args += ["--temp", String(format: "%.1f", temp)]
        }
        if let mode {
            args += ["--mode", mode.cliName]
        }
        if let fan {
            args += ["--fan", fan.cliName]
        }
        if let eco {
            args += ["--eco", eco ? "on" : "off"]
        }
        if let sleep {
            args += ["--sleep", sleep ? "on" : "off"]
        }
        if let swing {
            args += ["--swing", swing ? "on" : "off"]
        }
        let resp: BridgeResponse<ACDevice> = try await run(args: args)
        guard let device = resp.data else {
            throw BridgeError.remoteError(resp.error ?? "未返回设备状态")
        }
        return device
    }

    private func run<T: Decodable>(args: [String], stdinText: String? = nil) async throws -> BridgeResponse<T> {
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: pythonPath), fm.fileExists(atPath: scriptPath) else {
            throw BridgeError.backendNotFound("未找到本地控制脚本，请检查 backend/.venv 是否完整。")
        }

        let py = self.pythonPath
        let script = self.scriptPath

        let outputData: Data = try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: py)
            process.arguments = [script] + args

            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe

            if let stdinText {
                let inPipe = Pipe()
                process.standardInput = inPipe
                try process.run()
                if let data = stdinText.data(using: .utf8) {
                    inPipe.fileHandleForWriting.write(data)
                }
                inPipe.fileHandleForWriting.closeFile()
            } else {
                try process.run()
            }

            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()

            if data.isEmpty {
                let errStr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "未知错误"
                throw BridgeError.processFailed(errStr)
            }
            return data
        }.value

        let decoder = JSONDecoder()
        let decoded: BridgeResponse<T>
        do {
            decoded = try decoder.decode(BridgeResponse<T>.self, from: outputData)
        } catch {
            let raw = String(data: outputData, encoding: .utf8) ?? ""
            throw BridgeError.invalidJSON("解析返回数据失败: \(raw)")
        }

        if !decoded.ok {
            throw BridgeError.remoteError(decoded.error ?? "操作失败")
        }
        return decoded
    }
}
