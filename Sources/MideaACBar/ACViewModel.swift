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
    private var tempDebounceTask: Task<Void, Never>?
    private var lastControlTask: Task<Void, Never>?
    private var errorClearTask: Task<Void, Never>?
    /// Device id -> time of last local (optimistic) edit. Pushed status for that
    /// device is ignored briefly so the UI does not jump back while the AC applies it.
    private var localEditAt: [Int64: Date] = [:]
    private var hasLoadedOnce = false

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
        default: return first.targetTemperature >= 27 ? "sun.max.fill" : "snowflake"
        }
    }

    init() {
        bridge.onEvent = { [weak self] event in
            self?.apply(event: event)
        }
        bridge.start()
        Task { await refresh() }
    }

    deinit {
        tempDebounceTask?.cancel()
    }

    // MARK: - Pushed status

    private func apply(event: DevicesEvent) {
        guard event.event == "devices", let incoming = event.data else { return }
        let configured = event.configured ?? !incoming.isEmpty
        isConfigured = configured
        if !configured {
            if hasLoadedOnce { showLoginView = true }
            devices = []
            return
        }
        hasLoadedOnce = true
        merge(incoming)
    }

    private func merge(_ incoming: [ACDevice]) {
        let now = Date()
        var result: [ACDevice] = []
        for var dev in incoming {
            if let editedAt = localEditAt[dev.id], now.timeIntervalSince(editedAt) < 2.5,
               let local = devices.first(where: { $0.id == dev.id }) {
                // Keep user-controlled fields; still accept sensor/online data.
                dev.power = local.power
                dev.targetTemperature = local.targetTemperature
                dev.mode = local.mode
                dev.fanSpeed = local.fanSpeed
                dev.eco = local.eco
                dev.sleep = local.sleep
                dev.swing = local.swing
            }
            result.append(dev)
        }
        devices = result
        if selectedDeviceID == nil || !devices.contains(where: { $0.id == selectedDeviceID }) {
            selectedDeviceID = devices.first?.id
        }
    }

    // MARK: - Requests

    func refresh(silent: Bool = false) async {
        if !silent {
            isLoading = true
            errorMessage = nil
        }
        do {
            let result = try await bridge.fetchStatus()
            hasLoadedOnce = true
            isConfigured = result.configured
            if !result.configured {
                devices = []
                showLoginView = true
            } else {
                merge(result.devices)
            }
        } catch {
            if !silent { showError(error.localizedDescription) }
        }
        if !silent { isLoading = false }
    }

    func rescan() async {
        isLoading = true
        errorMessage = nil
        do {
            let result = try await bridge.rescan()
            isConfigured = result.configured
            merge(result.devices)
        } catch {
            showError(error.localizedDescription)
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
            merge(found)
            isConfigured = !found.isEmpty
            selectedDeviceID = found.first?.id
            loginPassword = ""
            showLoginView = false
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    // MARK: - Controls (optimistic UI, instant send)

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
        guard rounded != device.targetTemperature || !device.power else { return }
        updateLocal(device.id) {
            $0.targetTemperature = rounded
            $0.power = true
        }
        tempDebounceTask?.cancel()
        tempDebounceTask = Task {
            // Short debounce: coalesces slider drags / rapid +/- taps into one packet.
            try? await Task.sleep(for: .milliseconds(120))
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
        updateLocal(device.id) { $0.fanSpeed = fan.rawValue }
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
        localEditAt[deviceID] = Date()
        let previous = lastControlTask
        lastControlTask = Task { @MainActor in
            await previous?.value
            await sendControl(
                deviceID: deviceID, power: power, temp: temp, mode: mode,
                fan: fan, eco: eco, sleep: sleep, swing: swing
            )
        }
    }

    private func sendControl(
        deviceID: Int64,
        power: Bool?,
        temp: Double?,
        mode: ACMode?,
        fan: ACFanSpeed?,
        eco: Bool?,
        sleep: Bool?,
        swing: Bool?
    ) async {
        isSending = true
        let startedAt = Date()
        do {
            let updated = try await bridge.control(
                deviceID: deviceID, power: power, temp: temp, mode: mode,
                fan: fan, eco: eco, sleep: sleep, swing: swing
            )
            let editedDuringFlight = (localEditAt[deviceID] ?? .distantPast) > startedAt
            if !editedDuringFlight, let idx = devices.firstIndex(where: { $0.id == updated.id }) {
                devices[idx] = updated
            }
            localEditAt[deviceID] = max(localEditAt[deviceID] ?? .distantPast, Date())
        } catch {
            localEditAt[deviceID] = nil
            showError(error.localizedDescription)
            await refresh(silent: true)
        }
        isSending = false
    }

    private func updateLocal(_ id: Int64, _ mutate: (inout ACDevice) -> Void) {
        localEditAt[id] = Date()
        if let idx = devices.firstIndex(where: { $0.id == id }) {
            mutate(&devices[idx])
        }
    }

    private func showError(_ text: String) {
        errorMessage = text
        errorClearTask?.cancel()
        errorClearTask = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            if self.errorMessage == text { self.errorMessage = nil }
        }
    }

    func formatTemp(_ value: Double) -> String {
        if value.truncatingRemainder(dividingBy: 1) == 0 {
            return String(format: "%.0f", value)
        }
        return String(format: "%.1f", value)
    }
}
