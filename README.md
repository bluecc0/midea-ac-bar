# MideaACBar（美的空调 macOS 菜单栏控制工具）

一个轻量的原生 macOS 菜单栏应用，通过局域网直连控制家里的美的空调。首次配对完成后，**无需安装美的美居 App，也不依赖云端/外网**，点开菜单栏即可开关机、调温度、切模式。

## 功能特性

- **多房间切换**：顶部菜单栏一键切换多台美的空调，实时显示哪台处于开机状态
- **直观温控**：支持拖动刻度滑块或 `- / +` 按钮调节设定温度（`16°C ~ 30°C`），同步显示实时室温
- **完整控制**：支持开关机、模式切换（自动 / 制冷 / 除湿 / 制热 / 送风）、风速（自动 / 低风 / 中风 / 高风）、节能模式、睡眠模式、上下扫风
- **动态视觉反馈**：背景光晕与配色随运行模式变化，开机时菜单栏直接显示当前设定温度并呈现空调出风动画
- **局域网直连 & 隐私安全**：
  - 首次登录美的美居仅用于向云端一次性换取空调的局域网 Token/Key，**账号密码不会保存到本地磁盘**
  - 设备密钥保存在 `~/.config/midea-ac-bar/devices.json`（权限 `0600`），日常控制全程局域网直连
  - 若路由器重启导致空调 IP 变化，可点击底部 Wi-Fi 图标自动重扫局域网 IP，无需重新登录

## 环境要求

- macOS 14.0+（Apple Silicon）
- Xcode Command Line Tools（提供 `swiftc`）
- Python 3.12+（推荐使用 [uv](https://github.com/astral-sh/uv)）

## 快速开始

```bash
# 1. 克隆仓库
git clone https://github.com/bluecc0/midea-ac-bar.git
cd midea-ac-bar

# 2. 创建 Python 虚拟环境并安装局域网桥接依赖
cd backend
uv venv .venv --python 3.12
uv pip install --python .venv/bin/python -r requirements.txt
cd ..

# 3. 编译并打包 macOS 菜单栏应用
./build_app.sh

# 4. 启动应用
open dist/MideaACBar.app
```

## 首次使用

1. 启动后，点击 Mac 顶部菜单栏新增的**空调图标**；
2. 输入你的**美的美居**账号和密码，点击「**登录并扫描**」；
3. 程序会自动扫描局域网内的美的空调并获取本地密钥，配对完成后即可进入主控面板直接使用。

## 项目结构

```text
midea-ac-bar/
├── Sources/MideaACBar/    # SwiftUI 原生菜单栏前端
│   ├── MideaACBarApp.swift
│   ├── PopoverView.swift
│   ├── ACViewModel.swift
│   ├── BridgeClient.swift
│   └── Models.swift
├── backend/
│   ├── midea_bridge.py    # 基于 midea-local 的局域网通信桥接脚本
│   └── requirements.txt
├── build_app.sh           # 一键编译、打包并签名 MideaACBar.app
└── Package.swift
```

## 致谢

- 局域网协议支持基于 [midea-local](https://github.com/midea-lan/midea-local)
