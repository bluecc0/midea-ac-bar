# MideaACBar

A lightweight native macOS menu bar app for controlling Midea air conditioners directly over LAN (no Midea desktop app or cloud polling required after initial pairing).

## Features
- Switch between multiple rooms from the menu bar
- Power toggle, tactile temperature slider (`16°C–30°C`), and live indoor temperature display
- Mode (`Auto / Cool / Dry / Heat / Fan`), Fan Speed, Eco Mode, Sleep Mode, and Vertical Swing
- 100% local LAN control after one-time pairing; device tokens are stored locally at `~/.config/midea-ac-bar/devices.json` (`0600`) and passwords are never saved to disk

## Setup & Build

```bash
# 1. Create Python virtualenv for the local LAN bridge
cd backend
uv venv .venv --python 3.12
uv pip install --python .venv/bin/python -r requirements.txt
cd ..

# 2. Build & sign the macOS menu bar app
./build_app.sh

# 3. Launch
open dist/MideaACBar.app
```
