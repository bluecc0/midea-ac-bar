import Foundation
import SwiftUI

@MainActor
final class ACViewModel: ObservableObject {
    @Published var devices: [ACDevice] = []
    @Published var selectedDeviceID: Int64?
    @Published var isConfigured: Bool = true
    @Published var isLoading: Bool = false
    @Published var isSending: Bool = false
    @Published var showLoginView: Bool = false
    @Published var errorMessage: String?
    @Published var loginAccount: String = ""
    @Published var loginPassword: String = ""
    @Published var activePicker: String? = nil

    private let bridge = BridgeClient()
    private var pollTask: Task<Void, Never>?
    private var tempDebounceTask: Task<Void, Never>?
    private var lastControlTask: Task<Void, Never>?

    var selectedDevice: ACDevice? {
        if let id = selectedDeviceID, let found = devices.first(where: { $0.id == id }) {
            return found
        }
        return devices.first
    }

    var menuBarLabel: String? {
        let onDevices = devices.filter { $0.online && $0.power }
        guard let first = onDevices.first else { return nil }
        let tempStr = formatTemp(first.targetTemperature)
        if onDevices.count > 1 {
            return "\(tempStr)° · \(onDevices.count)"
        }
        return "\(tempStr)°"
    }

    var menuBarIcon: String {
        let onDevices = devices.filter { $0.online && $0.power }
        guard let first = onDevices.first else { return "air.conditioner.horizontal" }
        switch ACMode(rawValue: first.mode) {
        case .heat: return "flame.fill"
        case .dry: return "drop.fill"
        case .fanOnly: return "wind"
        default: return "snowflake"
        }
    }

    init() {
        Task {
            await refresh()
        }
        startPolling()
    }

    deinit {
        pollTask?.cancel()
        tempDebounceTask?.cancel()
    }

    func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled else { break }
                await self?.refresh(silent: true)
            }
        }
    }

    func refresh(silent: Bool = false) async {
        if !silent {
            isLoading = true
            errorMessage = nil
        }
        do {
            let result = try await bridge.fetchStatus()
            isConfigured = result.configured
            devices = result.devices
            if !result.configured {
                showLoginView = true
            } else if selectedDeviceID == nil || !devices.contains(where: { $0.id == selectedDeviceID }) {
                selectedDeviceID = devices.first?.id
            }
        } catch {
            if !silent {
                errorMessage = error.localizedDescription
            }
        }
        if !silent {
            isLoading = false
        }
    }

    func rescan() async {
        isLoading = true
        errorMessage = nil
        do {
            let result = try await bridge.rescan()
            isConfigured = result.configured
            devices = result.devices
            if selectedDeviceID == nil {
                selectedDeviceID = devices.first?.id
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func login(account: String, password: String) async {
        guard !account.trimmingCharacters(in: .whitespaces).isEmpty, !password.isEmpty else {
            errorMessage = "请输入美的美居账号和密码"
            return
        }
        isLoading = true
        errorMessage = nil
        do {
            let found = try await bridge.authenticate(account: account, password: password)
            devices = found
            isConfigured = !found.isEmpty
            selectedDeviceID = found.first?.id
            loginPassword = ""
            showLoginView = false
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func togglePower(for device: ACDevice) {
        let newPower = !device.power
        updateLocal(device.id) { $0.power = newPower }
        enqueueControl(deviceID: device.id, power: newPower)
    }

    func adjustTemperature(for device: ACDevice, delta: Double) {
        setTemperature(for: device, value: device.targetTemperature + delta)
    }

    func setTemperature(for device: ACDevice, value: Double) {
        let clamped = min(max(value, device.minTemperature), device.maxTemperature)
        let rounded = clamped.rounded()
        updateLocal(device.id) {
            $0.targetTemperature = rounded
            $0.power = true
        }
        tempDebounceTask?.cancel()
        tempDebounceTask = Task {
            try? await Task.sleep(for: .milliseconds(320))
            guard !Task.isCancelled else { return }
            self.enqueueControl(deviceID: device.id, power: true, temp: rounded)
        }
    }

    func setMode(for device: ACDevice, mode: ACMode) {
        updateLocal(device.id) {
            $0.mode = mode.rawValue
            $0.power = true
        }
        enqueueControl(deviceID: device.id, power: true, mode: mode)
    }

    func setFan(for device: ACDevice, fan: ACFanSpeed) {
        updateLocal(device.id) {
            $0.fanSpeed = fan.rawValue
        }
        enqueueControl(deviceID: device.id, fan: fan)
    }

    func toggleEco(for device: ACDevice) {
        let next = !device.eco
        updateLocal(device.id) { $0.eco = next }
        enqueueControl(deviceID: device.id, eco: next)
    }

    func toggleSleep(for device: ACDevice) {
        let next = !device.sleep
        updateLocal(device.id) { $0.sleep = next }
        enqueueControl(deviceID: device.id, sleep: next)
    }

    func toggleSwing(for device: ACDevice) {
        let next = !device.swing
        updateLocal(device.id) { $0.swing = next }
        enqueueControl(deviceID: device.id, swing: next)
    }

    private func enqueueControl(
        deviceID: Int64,
        power: Bool? = nil,
        temp: Double? = nil,
        mode: ACMode? = nil,
        fan: ACFanSpeed? = nil,
        eco: Bool? = nil,
        sleep: Bool? = nil,
        swing: Bool? = nil
    ) {
        let previous = lastControlTask
        lastControlTask = Task { @MainActor in
            await previous?.value
            await sendControl(
                deviceID: deviceID,
                power: power,
                temp: temp,
                mode: mode,
                fan: fan,
                eco: eco,
                sleep: sleep,
                swing: swing
            )
        }
    }

    private func sendControl(
        deviceID: Int64,
        power: Bool? = nil,
        temp: Double? = nil,
        mode: ACMode? = nil,
        fan: ACFanSpeed? = nil,
        eco: Bool? = nil,
        sleep: Bool? = nil,
        swing: Bool? = nil
    ) async {
        isSending = true
        errorMessage = nil
        do {
            let updated = try await bridge.control(
                deviceID: deviceID,
                power: power,
                temp: temp,
                mode: mode,
                fan: fan,
                eco: eco,
                sleep: sleep,
                swing: swing
            )
            if let idx = devices.firstIndex(where: { $0.id == updated.id }) {
                devices[idx] = updated
            }
        } catch {
            errorMessage = error.localizedDescription
            await refresh(silent: true)
        }
        isSending = false
    }

    private func updateLocal(_ id: Int64, _ mutate: (inout ACDevice) -> Void) {
        if let idx = devices.firstIndex(where: { $0.id == id }) {
            mutate(&devices[idx])
        }
    }

    func formatTemp(_ value: Double) -> String {
        if value.truncatingRemainder(dividingBy: 1) == 0 {
            return String(format: "%.0f", value)
        }
        return String(format: "%.1f", value)
    }
}
