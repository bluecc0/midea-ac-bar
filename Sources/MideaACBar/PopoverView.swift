import SwiftUI

// MARK: - Design Tokens
private enum Theme {
    static let text = Color.white.opacity(0.95)
    static let textSecondary = Color.white.opacity(0.58)
    static let textTertiary = Color.white.opacity(0.36)
    static let surface = Color.white.opacity(0.06)
    static let surfaceHi = Color.white.opacity(0.11)
    static let stroke = Color.white.opacity(0.08)
    static let strokeHi = Color.white.opacity(0.16)
    static let offAccent = Color(red: 0.56, green: 0.62, blue: 0.74)
    static let danger = Color(red: 1.0, green: 0.48, blue: 0.45)
    static let eco = Color(red: 0.40, green: 0.86, blue: 0.56)
    static let sleep = Color(red: 0.66, green: 0.60, blue: 1.0)
}

struct PopoverView: View {
    @ObservedObject var vm: ACViewModel

    var body: some View {
        ZStack {
            backgroundGradient

            if vm.showLoginView || !vm.isConfigured {
                loginView
                    .padding(20)
            } else {
                mainControlView
                    .padding(.horizontal, 18)
                    .padding(.top, 16)
                    .padding(.bottom, 12)
            }
        }
        .frame(width: 348)
        .preferredColorScheme(.dark)
        .animation(.easeInOut(duration: 0.35), value: vm.selectedDevice?.power)
        .animation(.easeInOut(duration: 0.35), value: vm.selectedDevice?.mode)
        .onAppear {
            if vm.isConfigured && !vm.showLoginView {
                Task { await vm.refresh(silent: false) }
            }
        }
    }

    // MARK: - State helpers
    private var isOn: Bool {
        guard let d = vm.selectedDevice else { return false }
        return d.online && d.power
    }

    private var accentColor: Color {
        guard let device = vm.selectedDevice, device.online && device.power else {
            return Theme.offAccent
        }
        switch ACMode(rawValue: device.mode) {
        case .heat: return Color(red: 1.0, green: 0.60, blue: 0.32)
        case .dry: return Color(red: 0.30, green: 0.80, blue: 0.90)
        case .fanOnly: return Color(red: 0.38, green: 0.87, blue: 0.74)
        case .auto: return Color(red: 0.62, green: 0.58, blue: 1.0)
        default: return Color(red: 0.38, green: 0.66, blue: 1.0)
        }
    }

    // MARK: - Atmospheric Background
    private var backgroundGradient: some View {
        let base = LinearGradient(
            colors: [
                Color(red: 0.10, green: 0.12, blue: 0.18),
                Color(red: 0.06, green: 0.07, blue: 0.11)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        return ZStack {
            base
            // Mode-colored glow behind the AC unit
            RadialGradient(
                colors: [accentColor.opacity(isOn ? 0.38 : 0.10), .clear],
                center: UnitPoint(x: 0.5, y: 0.18),
                startRadius: 10,
                endRadius: 260
            )
        }
        .ignoresSafeArea()
    }

    // MARK: - Login View
    private var loginView: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.36, green: 0.60, blue: 1.0), Color(red: 0.24, green: 0.40, blue: 0.92)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 42, height: 42)
                        .shadow(color: Color(red: 0.3, green: 0.5, blue: 1.0).opacity(0.45), radius: 10, y: 3)
                    Image(systemName: "air.conditioner.horizontal.fill")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("配对美的空调")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text("首次登录美的美居，换取局域网密钥")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                if vm.isConfigured {
                    Button {
                        vm.showLoginView = false
                        vm.errorMessage = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Theme.surfaceHi))
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(spacing: 10) {
                inputField(icon: "person.fill") {
                    TextField(
                        "",
                        text: $vm.loginAccount,
                        prompt: Text("美的美居手机号 / 邮箱").foregroundStyle(Theme.textTertiary)
                    )
                }
                inputField(icon: "lock.fill") {
                    SecureField(
                        "",
                        text: $vm.loginPassword,
                        prompt: Text("密码").foregroundStyle(Theme.textTertiary)
                    )
                    .onSubmit { submitLogin() }
                }
            }

            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.eco.opacity(0.8))
                Text("密码仅用于一次性换取局域网 Token/Key，不会保存到本地。之后全程局域网直连。")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let err = vm.errorMessage {
                errorBanner(err)
            }

            HStack {
                Button("退出") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textTertiary)

                Spacer()

                Button(action: submitLogin) {
                    HStack(spacing: 6) {
                        if vm.isLoading {
                            ProgressView().controlSize(.small).tint(.white)
                        }
                        Text(vm.isLoading ? "正在配对…" : "登录并扫描")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 9)
                    .background(
                        Capsule().fill(
                            LinearGradient(
                                colors: [Color(red: 0.38, green: 0.62, blue: 1.0), Color(red: 0.26, green: 0.46, blue: 0.96)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    )
                    .shadow(color: Color(red: 0.3, green: 0.5, blue: 1.0).opacity(0.4), radius: 8, y: 3)
                }
                .buttonStyle(.plain)
                .disabled(vm.isLoading)
            }
            .padding(.top, 2)
        }
    }

    private func submitLogin() {
        let acc = vm.loginAccount
        let pwd = vm.loginPassword
        Task { await vm.login(account: acc, password: pwd) }
    }

    private func inputField<Content: View>(icon: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textTertiary)
                .frame(width: 16)
            content()
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(Theme.text)
                .tint(Color(red: 0.45, green: 0.70, blue: 1.0))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Theme.surfaceHi)
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(Theme.strokeHi, lineWidth: 1)
                )
        )
    }

    private func errorBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
            Text(text)
                .font(.system(size: 11))
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(4)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Theme.danger)
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.danger.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Theme.danger.opacity(0.22), lineWidth: 1)
                )
        )
    }

    // MARK: - Main Control View
    private var mainControlView: some View {
        VStack(spacing: 14) {
            if vm.devices.count > 1 {
                roomSegmentedControl
            }

            if let device = vm.selectedDevice {
                headerRow(for: device)

                ACUnitHeroView(
                    isOn: isOn,
                    temperatureText: vm.formatTemp(device.targetTemperature),
                    accent: accentColor,
                    fanSpeed: device.fanSpeed,
                    swing: device.swing
                )
                .frame(height: 112)

                temperatureRow(for: device)
                temperatureSliderRow(for: device)
                bottomTilesRow(for: device)

                if let picker = vm.activePicker {
                    pickerPanel(picker, device: device)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            } else if vm.isLoading {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.regular)
                    Text("正在连接局域网空调…")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(height: 300)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "air.conditioner.horizontal")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(Theme.textTertiary)
                    Text("未找到已配置的空调")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(height: 260)
            }

            if let err = vm.errorMessage {
                errorBanner(err)
            }

            footerBar
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: vm.activePicker)
    }

    // MARK: - Room Segmented Control
    private var roomSegmentedControl: some View {
        HStack(spacing: 3) {
            ForEach(vm.devices) { item in
                let selected = item.id == vm.selectedDevice?.id
                let itemOn = item.online && item.power
                Button {
                    vm.selectedDeviceID = item.id
                    vm.activePicker = nil
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(itemOn ? Theme.eco : (item.online ? Theme.textTertiary : Color.orange.opacity(0.7)))
                            .frame(width: 5, height: 5)
                            .shadow(color: itemOn ? Theme.eco.opacity(0.8) : .clear, radius: 3)
                        Text(shortRoomName(item.name))
                            .font(.system(size: 12, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? Theme.text : Theme.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(selected ? Color.white.opacity(0.14) : .clear)
                            .shadow(color: selected ? .black.opacity(0.25) : .clear, radius: 3, y: 1)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.black.opacity(0.25))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(Theme.stroke, lineWidth: 1)
                )
        )
    }

    // MARK: - Header Row
    private func headerRow(for device: ACDevice) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text(device.name)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.text)

                HStack(spacing: 6) {
                    statusChip(for: device)
                    if let indoor = device.indoorTemperature {
                        HStack(spacing: 3) {
                            Image(systemName: "thermometer.medium")
                                .font(.system(size: 10))
                            Text("室温 \(vm.formatTemp(indoor))°")
                                .font(.system(size: 11, weight: .medium))
                                .monospacedDigit()
                        }
                        .foregroundStyle(Theme.textSecondary)
                    }
                }
            }

            Spacer()

            PowerButton(isOn: isOn, accent: accentColor, enabled: device.online) {
                vm.activePicker = nil
                vm.togglePower(for: device)
            }
        }
    }

    private func statusChip(for device: ACDevice) -> some View {
        let label: String
        let color: Color
        if !device.online {
            label = "离线"
            color = .orange
        } else if device.power {
            label = (ACMode(rawValue: device.mode)?.label ?? "运行") + "中"
            color = accentColor
        } else {
            label = "已关机"
            color = Theme.textTertiary
        }
        return Text(label)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(device.online && !device.power ? Theme.textSecondary : color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(color.opacity(0.16)))
    }

    // MARK: - Temperature Row
    private func temperatureRow(for device: ACDevice) -> some View {
        HStack(alignment: .center) {
            HStack(alignment: .top, spacing: 2) {
                Text(vm.formatTemp(device.targetTemperature))
                    .font(.system(size: 60, weight: .thin, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(isOn ? Theme.text : Theme.textTertiary)
                    .contentTransition(.numericText(value: device.targetTemperature))
                    .animation(.snappy, value: device.targetTemperature)
                Text("°C")
                    .font(.system(size: 17, weight: .medium, design: .rounded))
                    .foregroundStyle(isOn ? accentColor : Theme.textTertiary)
                    .padding(.top, 12)
            }

            Spacer()

            ecoPill(for: device)
        }
        .frame(height: 64)
    }

    private func ecoPill(for device: ACDevice) -> some View {
        let enabled = device.online && device.power
        let on = device.eco && enabled
        return Button {
            vm.toggleEco(for: device)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: on ? "leaf.fill" : "leaf")
                    .font(.system(size: 12))
                    .foregroundStyle(on ? Theme.eco : Theme.textSecondary)
                Text("节能")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(enabled ? Theme.text : Theme.textTertiary)
                ZStack(alignment: on ? .trailing : .leading) {
                    Capsule()
                        .fill(on ? Theme.eco : Color.white.opacity(0.16))
                        .frame(width: 32, height: 18)
                    Circle()
                        .fill(.white)
                        .frame(width: 14, height: 14)
                        .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                        .padding(2)
                }
                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: on)
            }
            .padding(.leading, 12)
            .padding(.trailing, 8)
            .padding(.vertical, 8)
            .background(
                Capsule()
                    .fill(Theme.surface)
                    .overlay(Capsule().stroke(on ? Theme.eco.opacity(0.35) : Theme.stroke, lineWidth: 1))
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.6)
    }

    // MARK: - Temperature Slider Row
    private func temperatureSliderRow(for device: ACDevice) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                stepButton(symbol: "minus", enabled: device.online && device.targetTemperature > device.minTemperature) {
                    vm.adjustTemperature(for: device, delta: -1.0)
                }

                TactileTempSlider(
                    value: device.targetTemperature,
                    minValue: device.minTemperature,
                    maxValue: device.maxTemperature,
                    accent: accentColor,
                    isOn: isOn,
                    enabled: device.online
                ) { newVal in
                    vm.setTemperature(for: device, value: newVal)
                }
                .frame(height: 38)

                stepButton(symbol: "plus", enabled: device.online && device.targetTemperature < device.maxTemperature) {
                    vm.adjustTemperature(for: device, delta: 1.0)
                }
            }

            HStack {
                Text("\(vm.formatTemp(device.minTemperature))°")
                Spacer()
                Text("\(vm.formatTemp(device.maxTemperature))°")
            }
            .font(.system(size: 10.5, weight: .medium, design: .rounded))
            .foregroundStyle(Theme.textTertiary)
            .padding(.horizontal, 50)
        }
    }

    private func stepButton(symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(enabled ? Theme.text : Theme.textTertiary)
                .frame(width: 36, height: 36)
                .background(
                    Circle()
                        .fill(Theme.surfaceHi)
                        .overlay(Circle().stroke(Theme.stroke, lineWidth: 1))
                )
                .contentShape(Circle())
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(!enabled)
    }

    // MARK: - Bottom Tiles
    private func bottomTilesRow(for device: ACDevice) -> some View {
        let currentMode = ACMode(rawValue: device.mode) ?? .cool
        let currentFan = ACFanSpeed.nearest(to: device.fanSpeed)
        let controlsEnabled = device.online && device.power

        return HStack(spacing: 8) {
            ControlTile(
                icon: currentMode.symbol,
                title: "模式",
                value: currentMode.label,
                tint: accentColor,
                active: isOn,
                trailing: .chevron(expanded: vm.activePicker == "mode"),
                highlighted: vm.activePicker == "mode",
                enabled: device.online
            ) {
                vm.activePicker = vm.activePicker == "mode" ? nil : "mode"
            }

            ControlTile(
                icon: "fanblades.fill",
                title: "风速",
                value: currentFan.label,
                tint: accentColor,
                active: isOn,
                trailing: .chevron(expanded: vm.activePicker == "fan"),
                highlighted: vm.activePicker == "fan",
                enabled: controlsEnabled
            ) {
                vm.activePicker = vm.activePicker == "fan" ? nil : "fan"
            }

            ControlTile(
                icon: device.sleep ? "moon.fill" : "moon",
                title: "睡眠",
                value: device.sleep ? "开" : "关",
                tint: Theme.sleep,
                active: device.sleep && controlsEnabled,
                trailing: .dot(on: device.sleep && controlsEnabled),
                highlighted: false,
                enabled: controlsEnabled
            ) {
                vm.activePicker = nil
                vm.toggleSleep(for: device)
            }

            ControlTile(
                icon: "wind",
                title: "扫风",
                value: device.swing ? "上下" : "固定",
                tint: accentColor,
                active: device.swing && controlsEnabled,
                trailing: .dot(on: device.swing && controlsEnabled),
                highlighted: false,
                enabled: controlsEnabled
            ) {
                vm.activePicker = nil
                vm.toggleSwing(for: device)
            }
        }
    }

    // MARK: - Inline Picker Panel (replaces broken system Menu)
    @ViewBuilder
    private func pickerPanel(_ picker: String, device: ACDevice) -> some View {
        HStack(spacing: 6) {
            if picker == "mode" {
                ForEach(ACMode.allCases) { m in
                    let selected = device.power && device.mode == m.rawValue
                    optionChip(icon: m.symbol, label: m.label, selected: selected, tint: modeColor(m)) {
                        vm.setMode(for: device, mode: m)
                        vm.activePicker = nil
                    }
                }
            } else {
                ForEach(ACFanSpeed.allCases) { f in
                    let selected = ACFanSpeed.nearest(to: device.fanSpeed) == f
                    optionChip(icon: fanIcon(f), label: f.label, selected: selected, tint: accentColor) {
                        vm.setFan(for: device, fan: f)
                        vm.activePicker = nil
                    }
                }
            }
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.black.opacity(0.28))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Theme.stroke, lineWidth: 1)
                )
        )
    }

    private func optionChip(icon: String, label: String, selected: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                Text(label)
                    .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
            }
            .foregroundStyle(selected ? tint : Theme.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? tint.opacity(0.18) : .clear)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(selected ? tint.opacity(0.4) : .clear, lineWidth: 1)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
    }

    private func modeColor(_ m: ACMode) -> Color {
        switch m {
        case .heat: return Color(red: 1.0, green: 0.60, blue: 0.32)
        case .dry: return Color(red: 0.30, green: 0.80, blue: 0.90)
        case .fanOnly: return Color(red: 0.38, green: 0.87, blue: 0.74)
        case .auto: return Color(red: 0.62, green: 0.58, blue: 1.0)
        case .cool: return Color(red: 0.38, green: 0.66, blue: 1.0)
        }
    }

    private func fanIcon(_ f: ACFanSpeed) -> String {
        switch f {
        case .auto: return "a.circle"
        case .low: return "wind"
        case .medium: return "wind"
        case .high: return "tornado"
        }
    }

    // MARK: - Footer
    private var footerBar: some View {
        HStack(spacing: 4) {
            footerIcon("arrow.clockwise", help: "刷新状态") {
                Task { await vm.refresh() }
            }
            .disabled(vm.isLoading)
            footerIcon("wifi", help: "重新扫描局域网 IP") {
                Task { await vm.rescan() }
            }
            .disabled(vm.isLoading)
            footerIcon("key", help: "重新配对美的账号") {
                vm.activePicker = nil
                vm.showLoginView = true
                vm.errorMessage = nil
            }

            Spacer()

            if vm.isLoading || vm.isSending {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text(vm.isSending ? "发送中" : "同步中")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textTertiary)
                }
                .padding(.trailing, 6)
            }

            footerIcon("power.circle", help: "退出") {
                NSApplication.shared.terminate(nil)
            }
        }
        .padding(.top, 4)
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.stroke).frame(height: 1).offset(y: -6)
        }
    }

    private func footerIcon(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
                .frame(width: 26, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .help(help)
    }

    private func shortRoomName(_ name: String) -> String {
        name.replacingOccurrences(of: "空调", with: "")
    }
}

// MARK: - Pressable Button Style
struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Power Button
struct PowerButton: View {
    let isOn: Bool
    let accent: Color
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if isOn {
                    Circle()
                        .fill(accent.opacity(0.35))
                        .frame(width: 54, height: 54)
                        .blur(radius: 10)
                }
                Circle()
                    .fill(
                        isOn
                        ? AnyShapeStyle(LinearGradient(colors: [accent.opacity(1.0), accent.opacity(0.75)], startPoint: .top, endPoint: .bottom))
                        : AnyShapeStyle(Color.white.opacity(0.09))
                    )
                    .frame(width: 44, height: 44)
                    .overlay(Circle().stroke(isOn ? Color.white.opacity(0.25) : Theme.strokeHi, lineWidth: 1))
                Image(systemName: "power")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(isOn ? .white : Theme.textSecondary)
            }
            .frame(width: 54, height: 54)
            .contentShape(Circle())
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
        .help(isOn ? "关机" : "开机")
    }
}

// MARK: - Control Tile
struct ControlTile: View {
    enum Trailing {
        case chevron(expanded: Bool)
        case dot(on: Bool)
    }

    let icon: String
    let title: String
    let value: String
    let tint: Color
    let active: Bool
    let trailing: Trailing
    let highlighted: Bool
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(active ? tint : Theme.textSecondary)
                        .frame(height: 18)
                    Spacer(minLength: 0)
                    switch trailing {
                    case .chevron(let expanded):
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(Theme.textTertiary)
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                            .padding(.top, 2)
                    case .dot(let on):
                        Circle()
                            .fill(on ? tint : Color.white.opacity(0.18))
                            .frame(width: 6, height: 6)
                            .shadow(color: on ? tint.opacity(0.8) : .clear, radius: 3)
                            .padding(.top, 3)
                    }
                }

                Spacer(minLength: 10)

                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                Text(value)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(enabled ? Theme.text : Theme.textSecondary)
                    .lineLimit(1)
                    .padding(.top, 1)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 80, maxHeight: 80, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        active
                        ? AnyShapeStyle(LinearGradient(colors: [tint.opacity(0.20), tint.opacity(0.07)], startPoint: .top, endPoint: .bottom))
                        : AnyShapeStyle(Theme.surface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(highlighted ? tint.opacity(0.6) : (active ? tint.opacity(0.28) : Theme.stroke), lineWidth: 1)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.55)
    }
}

// MARK: - Hero AC Unit + Animated Airflow
struct ACUnitHeroView: View {
    let isOn: Bool
    let temperatureText: String
    let accent: Color
    let fanSpeed: Int
    let swing: Bool

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.white, Color(red: 0.86, green: 0.89, blue: 0.95)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 150, height: 40)
                    .shadow(color: .black.opacity(0.45), radius: 12, y: 8)
                    .overlay(
                        // top highlight
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .stroke(Color.white.opacity(0.9), lineWidth: 0.8)
                            .frame(width: 150, height: 40)
                    )
                    .overlay(alignment: .topTrailing) {
                        HStack(spacing: 3) {
                            Text(isOn ? temperatureText : "")
                                .font(.system(size: 9, weight: .bold, design: .rounded))
                                .foregroundStyle(accent)
                            Circle()
                                .fill(isOn ? accent : Color.gray.opacity(0.35))
                                .frame(width: 4, height: 4)
                                .shadow(color: isOn ? accent : .clear, radius: 2)
                        }
                        .padding(.trailing, 12)
                        .padding(.top, 7)
                    }
                    .overlay(alignment: .bottom) {
                        Capsule()
                            .fill(Color(red: 0.32, green: 0.36, blue: 0.46).opacity(isOn ? 0.75 : 0.4))
                            .frame(width: 126, height: isOn ? 6 : 3)
                            .padding(.bottom, 6)
                            .animation(.easeInOut(duration: 0.5), value: isOn)
                    }
            }
            .zIndex(1)

            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isOn)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let speedFactor = fanSpeed >= 75 ? 1.4 : (fanSpeed <= 45 ? 0.7 : 1.0)
                let phase = (t * speedFactor * 0.8).truncatingRemainder(dividingBy: 1.0)
                let sway = swing ? sin(t * 0.9) * 10 : 0

                Canvas { ctx, size in
                    guard isOn else { return }
                    let w = size.width
                    let h = size.height
                    let streamCount = 9
                    let topSpan: CGFloat = 112
                    let bottomSpan: CGFloat = w * 0.82
                    let topStart = (w - topSpan) / 2
                    let bottomStart = (w - bottomSpan) / 2 + sway

                    for i in 0..<streamCount {
                        let frac = CGFloat(i) / CGFloat(streamCount - 1)
                        let x0 = topStart + frac * topSpan
                        let x1 = bottomStart + frac * bottomSpan
                        let endY = h * 0.92
                        var path = Path()
                        path.move(to: CGPoint(x: x0, y: 0))
                        path.addCurve(
                            to: CGPoint(x: x1, y: endY),
                            control1: CGPoint(x: x0, y: h * 0.35),
                            control2: CGPoint(x: x1, y: h * 0.55)
                        )

                        // Soft base stream fading downward
                        ctx.stroke(
                            path,
                            with: .linearGradient(
                                Gradient(colors: [accent.opacity(0.35), accent.opacity(0.0)]),
                                startPoint: CGPoint(x: w / 2, y: 0),
                                endPoint: CGPoint(x: w / 2, y: endY)
                            ),
                            style: StrokeStyle(lineWidth: 1.1, lineCap: .round)
                        )

                        // Travelling pulse
                        let localPhase = (phase + Double(i % 4) * 0.27).truncatingRemainder(dividingBy: 1.0)
                        let segStart = max(0, localPhase - 0.18)
                        let segEnd = min(1, localPhase)
                        if segEnd > segStart {
                            let fade = 1.0 - localPhase
                            ctx.stroke(
                                path.trimmedPath(from: segStart, to: segEnd),
                                with: .color(Color.white.opacity(0.75 * fade)),
                                style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
                            )
                        }
                    }
                }
            }
            .frame(height: 70)
            .opacity(isOn ? 1 : 0)
        }
    }
}

// MARK: - Tactile Temperature Slider
struct TactileTempSlider: View {
    let value: Double
    let minValue: Double
    let maxValue: Double
    let accent: Color
    let isOn: Bool
    let enabled: Bool
    let onChange: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let trackWidth = geo.size.width
            let thumb: CGFloat = 30
            let inset: CGFloat = 4
            let usable = max(1, trackWidth - thumb - inset * 2)
            let range = max(1, maxValue - minValue)
            let progress = min(max((value - minValue) / range, 0), 1)
            let thumbX = inset + progress * usable
            let steps = Int(range)

            ZStack(alignment: .leading) {
                // Recessed track
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.black.opacity(0.45))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(Theme.stroke, lineWidth: 1)
                    )

                // Filled portion
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [accent.opacity(isOn ? 0.10 : 0.04), accent.opacity(isOn ? 0.38 : 0.12)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: thumbX + thumb)
                    .padding(.vertical, 3)
                    .padding(.leading, 0)

                // Tick marks aligned with each degree
                ForEach(0...max(steps, 1), id: \.self) { idx in
                    let x = inset + thumb / 2 + CGFloat(idx) / CGFloat(max(steps, 1)) * usable
                    RoundedRectangle(cornerRadius: 0.5)
                        .fill(Color.white.opacity(idx % 2 == 0 ? 0.22 : 0.10))
                        .frame(width: 1, height: idx % 2 == 0 ? 9 : 5)
                        .position(x: x, y: geo.size.height / 2)
                }

                // Thumb
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.white)
                    .frame(width: thumb, height: thumb)
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(accent.opacity(isOn ? 0.9 : 0.4), lineWidth: 2)
                    )
                    .shadow(color: isOn ? accent.opacity(0.6) : .black.opacity(0.3), radius: isOn ? 9 : 4)
                    .offset(x: thumbX)
                    .animation(.spring(response: 0.25, dampingFraction: 0.85), value: value)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        guard enabled else { return }
                        let raw = (gesture.location.x - thumb / 2 - inset) / usable
                        let clamped = min(max(raw, 0), 1)
                        let target = (minValue + clamped * range).rounded()
                        if target != value {
                            onChange(target)
                        }
                    }
            )
        }
    }
}
