#!/usr/bin/env python3
"""Local LAN bridge for Midea Air Conditioners using midea-local."""

from __future__ import annotations

import argparse
import asyncio
import json
import os
import stat
import sys
from pathlib import Path
from typing import Any

import aiohttp
from midealocal.cloud import MeijuCloud, get_midea_cloud
from midealocal.device import ProtocolVersion
from midealocal.devices.ac import DeviceHVACMode, MideaACDevice
from midealocal.discover import discover

CONFIG_DIR = Path.home() / ".config" / "midea-ac-bar"
CONFIG_FILE = CONFIG_DIR / "devices.json"

MODE_TO_INT = {
    "auto": int(DeviceHVACMode.AUTO),
    "cool": int(DeviceHVACMode.COOL),
    "dry": int(DeviceHVACMode.DRY),
    "heat": int(DeviceHVACMode.HEAT),
    "fan": int(DeviceHVACMode.FAN_ONLY),
}

FAN_TO_INT = {
    "auto": 102,
    "low": 40,
    "medium": 60,
    "high": 80,
    "silent": 20,
}


def load_config() -> list[dict[str, Any]]:
    if not CONFIG_FILE.exists():
        return []
    try:
        data = json.loads(CONFIG_FILE.read_text(encoding="utf-8"))
        return data.get("devices", [])
    except Exception:
        return []


def save_config(devices: list[dict[str, Any]]) -> None:
    CONFIG_DIR.mkdir(parents=True, exist_ok=True)
    CONFIG_FILE.write_text(
        json.dumps({"devices": devices}, ensure_ascii=False, indent=2),
        encoding="utf-8",
    )
    os.chmod(CONFIG_FILE, stat.S_IRUSR | stat.S_IWUSR)


def make_device(cfg: dict[str, Any]) -> MideaACDevice:
    proto = ProtocolVersion(int(cfg.get("protocol", 3)))
    return MideaACDevice(
        name=cfg.get("name", f"空调 {cfg['device_id']}"),
        device_id=int(cfg["device_id"]),
        ip_address=cfg["ip"],
        port=int(cfg.get("port", 6444)),
        token=cfg.get("token", ""),
        key=cfg.get("key", ""),
        device_protocol=proto,
        model=str(cfg.get("model", "00000000")),
        subtype=int(cfg.get("subtype", 0)),
        mac=cfg.get("mac"),
        serial_number=cfg.get("sn"),
        manufacturer_code=cfg.get("manufacturer_code", "0000"),
    )


def serialize_device(cfg: dict[str, Any], dev: MideaACDevice | None, online: bool) -> dict[str, Any]:
    if not online or dev is None:
        return {
            "id": int(cfg["device_id"]),
            "name": cfg.get("name", f"空调 {cfg['device_id']}"),
            "ip": cfg["ip"],
            "online": False,
            "power": False,
            "target_temperature": 26.0,
            "indoor_temperature": None,
            "mode": int(DeviceHVACMode.COOL),
            "fan_speed": 102,
            "min_temperature": 16.0,
            "max_temperature": 30.0,
            "eco": False,
            "sleep": False,
            "swing": False,
        }

    attrs = dev.attributes
    raw_mode = attrs.get("mode", DeviceHVACMode.COOL)
    mode_val = int(raw_mode.value) if hasattr(raw_mode, "value") else int(raw_mode or 0)
    indoor = attrs.get("indoor_temperature")
    target = attrs.get("target_temperature")
    return {
        "id": int(cfg["device_id"]),
        "name": cfg.get("name", f"空调 {cfg['device_id']}"),
        "ip": cfg["ip"],
        "online": True,
        "power": bool(attrs.get("power", False)),
        "target_temperature": float(target) if target is not None else 26.0,
        "indoor_temperature": float(indoor) if indoor is not None else None,
        "mode": mode_val,
        "fan_speed": int(attrs.get("fan_speed", 102) or 102),
        "min_temperature": float(attrs.get("min_temperature", 16.0) or 16.0),
        "max_temperature": float(attrs.get("max_temperature", 30.0) or 30.0),
        "eco": bool(attrs.get("eco_mode", False)),
        "sleep": bool(attrs.get("sleep_mode", False)),
        "swing": bool(attrs.get("swing_vertical", False)),
    }


async def wait_for_status(dev: MideaACDevice, timeout: float = 3.0) -> bool:
    """Wait until the AC has actually replied with its real status packet."""
    deadline = asyncio.get_running_loop().time() + timeout
    while asyncio.get_running_loop().time() < deadline:
        attrs = dev.attributes
        mode_raw = attrs.get("mode", 0)
        mode_val = int(mode_raw.value) if hasattr(mode_raw, "value") else int(mode_raw or 0)
        if attrs.get("indoor_temperature") is not None or (
            dev._message_protocol_version != 0 and mode_val != 0
        ):
            # Give a brief moment for any remaining status packets to arrive
            await asyncio.sleep(0.15)
            return True
        await asyncio.sleep(0.05)
    return False


async def query_single_device(cfg: dict[str, Any], timeout: float = 6.0) -> dict[str, Any]:
    dev = make_device(cfg)
    try:
        connected = await asyncio.wait_for(dev.connect(check_protocol=False), timeout=timeout)
        if not connected:
            return serialize_device(cfg, None, False)
        await dev.refresh_status(check_protocol=False)
        got_status = await wait_for_status(dev, timeout=3.0)
        if not got_status:
            return serialize_device(cfg, None, False)
        return serialize_device(cfg, dev, True)
    except Exception:
        return serialize_device(cfg, None, False)
    finally:
        try:
            await dev.close_socket()
        except Exception:
            pass


async def cmd_auth(account: str, password: str) -> dict[str, Any]:
    discovered = await discover()
    ac_discovered = {
        int(did): info for did, info in discovered.items() if int(info.get("type", 0)) == 0xAC
    }
    if not ac_discovered:
        return {
            "ok": False,
            "configured": False,
            "error": "局域网未发现美的空调，请确认 Mac 与空调在同一 Wi-Fi 下。",
        }

    async with aiohttp.ClientSession() as session:
        cloud = get_midea_cloud("美的美居", session, account, password)
        if cloud is None:
            return {"ok": False, "configured": False, "error": "无法初始化美的美居云端客户端。"}

        logged_in = await cloud.login()
        if not logged_in:
            return {
                "ok": False,
                "configured": False,
                "error": "美的美居账号或密码错误，登录失败。",
            }

        cloud_names: dict[int, str] = {}
        homes: dict[int, str] = {}
        diag_lines: list[str] = []
        try:
            homes = await cloud.list_home() or {}
            diag_lines.append(f"homes={list(homes.keys())}")
            for home_id in homes:
                appliances = await cloud.list_appliances(str(home_id))
                diag_lines.append(
                    f"home {home_id} appliances={list(appliances.keys()) if appliances else []}"
                )
                if appliances:
                    for app_id, app_info in appliances.items():
                        if app_info.get("name"):
                            cloud_names[int(app_id)] = str(app_info["name"])
        except Exception as exc:
            diag_lines.append(f"list_home/appliances err={exc}")

        saved_devices: list[dict[str, Any]] = []
        live_states: list[dict[str, Any]] = []
        default_keys = await MeijuCloud.get_default_keys()

        for did, info in sorted(ac_discovered.items(), key=lambda x: x[1]["ip_address"]):
            name = (
                cloud_names.get(did)
                or f"美的空调 ({info['ip_address'].split('.')[-1]})"
            )
            base_cfg: dict[str, Any] = {
                "device_id": did,
                "name": name,
                "ip": info["ip_address"],
                "port": int(info.get("port", 6444)),
                "protocol": int(info.get("protocol", 3)),
                "model": str(info.get("model", "00000000")),
                "subtype": int(info.get("subtype", 0)),
                "sn": info.get("sn", ""),
                "mac": info.get("mac", ""),
                "manufacturer_code": info.get("manufacturer_code", "0000"),
                "token": "",
                "key": "",
            }

            if base_cfg["protocol"] == 3:
                candidate_keys: list[dict[str, str]] = []
                # 1. Try high-level get_cloud_keys
                try:
                    cloud_keys = await cloud.get_cloud_keys(did)
                    diag_lines.append(f"did={did} get_cloud_keys count={len(cloud_keys or {})}")
                    if cloud_keys:
                        for _, pair in cloud_keys.items():
                            if pair.get("token") and pair.get("key"):
                                candidate_keys.append(pair)
                except Exception as exc:
                    diag_lines.append(f"did={did} get_cloud_keys err={exc}")

                # 2. Fallback: query v2 getToken per-home and per-method without failing fast
                if not candidate_keys and homes:
                    for home_id in homes:
                        for method in (1, 2):
                            try:
                                udp_id = cloud._security.get_udp_id(did, method)
                                req_data = cloud._make_general_data()
                                req_data.update(
                                    {
                                        "udpid": udp_id,
                                        "homegroupId": str(home_id),
                                        "applianceCodes": [str(did)],
                                    }
                                )
                                resp = await cloud._api_request(
                                    endpoint="/v2/iot/secure/getToken",
                                    data=req_data,
                                    raise_for_error=False,
                                )
                                tokens = (resp or {}).get("tokenlist") or []
                                diag_lines.append(
                                    f"did={did} v2 home={home_id} m={method} tokens={len(tokens)}"
                                )
                                for t in tokens:
                                    if t.get("token") and t.get("key"):
                                        candidate_keys.append(
                                            {"token": t["token"], "key": t["key"]}
                                        )
                            except Exception as exc:
                                diag_lines.append(
                                    f"did={did} v2 home={home_id} m={method} err={exc}"
                                )

                for _, pair in default_keys.items():
                    if pair.get("token") and pair.get("key"):
                        candidate_keys.append(pair)

                # Deduplicate candidate keys
                seen_pairs: set[tuple[str, str]] = set()
                unique_keys: list[dict[str, str]] = []
                for pair in candidate_keys:
                    k_tuple = (pair["token"], pair["key"])
                    if k_tuple not in seen_pairs:
                        seen_pairs.add(k_tuple)
                        unique_keys.append(pair)

                matched_state: dict[str, Any] | None = None
                for idx, pair in enumerate(unique_keys):
                    base_cfg["token"] = pair["token"]
                    base_cfg["key"] = pair["key"]
                    dev = make_device(base_cfg)
                    try:
                        ok = await asyncio.wait_for(dev.connect(check_protocol=False), timeout=6.0)
                        diag_lines.append(f"did={did} key#{idx} connect={ok}")
                        if ok:
                            await dev.refresh_status(check_protocol=False)
                            await wait_for_status(dev, timeout=3.0)
                            matched_state = serialize_device(base_cfg, dev, True)
                            await dev.close_socket()
                            break
                    except Exception as exc:
                        diag_lines.append(f"did={did} key#{idx} connect_err={type(exc).__name__}:{exc}")
                    finally:
                        try:
                            await dev.close_socket()
                        except Exception:
                            pass

                if matched_state is not None:
                    saved_devices.append(base_cfg)
                    live_states.append(matched_state)
            else:
                state = await query_single_device(base_cfg)
                saved_devices.append(base_cfg)
                live_states.append(state)

    try:
        CONFIG_DIR.mkdir(parents=True, exist_ok=True)
        (CONFIG_DIR / "last_auth.log").write_text("\n".join(diag_lines) + "\n", encoding="utf-8")
    except Exception:
        pass

    if not saved_devices:
        short_diag = "; ".join(diag_lines[:4])
        return {
            "ok": False,
            "configured": False,
            "error": f"已发现局域网空调，但密钥验证失败（{short_diag}）",
        }

    save_config(saved_devices)
    return {"ok": True, "configured": True, "data": live_states}


async def cmd_status() -> dict[str, Any]:
    configs = load_config()
    if not configs:
        return {"ok": True, "configured": False, "data": []}
    results = await asyncio.gather(*(query_single_device(cfg) for cfg in configs))
    return {"ok": True, "configured": True, "data": list(results)}


async def cmd_rescan() -> dict[str, Any]:
    configs = load_config()
    if not configs:
        return {"ok": True, "configured": False, "data": []}
    discovered = await discover()
    updated = False
    for cfg in configs:
        did = int(cfg["device_id"])
        if did in discovered:
            new_ip = discovered[did]["ip_address"]
            if cfg.get("ip") != new_ip:
                cfg["ip"] = new_ip
                updated = True
    if updated:
        save_config(configs)
    return await cmd_status()


async def cmd_control(
    device_id: int,
    power: str | None,
    temp: float | None,
    mode: str | None,
    fan: str | None,
    eco: str | None = None,
    sleep: str | None = None,
    swing: str | None = None,
) -> dict[str, Any]:
    configs = load_config()
    cfg = next((c for c in configs if int(c["device_id"]) == device_id), None)
    if cfg is None:
        return {"ok": False, "configured": bool(configs), "error": f"未找到设备 {device_id}"}

    dev = make_device(cfg)
    try:
        connected = await asyncio.wait_for(dev.connect(check_protocol=False), timeout=6.0)
        if not connected:
            return {
                "ok": False,
                "configured": True,
                "error": f"无法连接到 {cfg['name']} ({cfg['ip']})，请检查设备是否在线。",
            }
        await dev.refresh_status(check_protocol=False)
        got_status = await wait_for_status(dev, timeout=3.0)
        if not got_status:
            return {
                "ok": False,
                "configured": True,
                "error": f"未能读取 {cfg['name']} 当前状态，已取消操作以避免误发指令。",
            }

        if power == "off":
            dev.set_attribute("power", False)
            await asyncio.sleep(0.45)
        else:
            if power == "on":
                dev.set_attribute("power", True)
                await asyncio.sleep(0.25)

            if mode is not None and mode in MODE_TO_INT:
                dev.set_attribute("mode", MODE_TO_INT[mode])
                await asyncio.sleep(0.25)

            if temp is not None:
                cur_mode = dev.attributes.get("mode", DeviceHVACMode.COOL)
                cur_mode_int = (
                    int(cur_mode.value) if hasattr(cur_mode, "value") else int(cur_mode or 0)
                )
                target_hvac = (
                    DeviceHVACMode(cur_mode_int)
                    if cur_mode_int in (1, 2, 3, 4, 5)
                    else DeviceHVACMode.COOL
                )
                dev.set_target_temperature(float(temp), target_hvac)
                await asyncio.sleep(0.25)

            if fan is not None and fan in FAN_TO_INT:
                dev.set_attribute("fan_speed", FAN_TO_INT[fan])
                await asyncio.sleep(0.25)

            if eco is not None:
                dev.set_attribute("eco_mode", eco == "on")
                await asyncio.sleep(0.25)

            if sleep is not None:
                dev.set_attribute("sleep_mode", sleep == "on")
                await asyncio.sleep(0.25)

            if swing is not None:
                dev.set_attribute("swing_vertical", swing == "on")
                await asyncio.sleep(0.25)

            await asyncio.sleep(0.35)

        state = serialize_device(cfg, dev, True)
        return {"ok": True, "configured": True, "data": state}
    except Exception as exc:
        return {"ok": False, "configured": True, "error": f"控制失败: {exc}"}
    finally:
        try:
            await dev.close_socket()
        except Exception:
            pass


def main() -> None:
    parser = argparse.ArgumentParser(description="Midea AC local bridge")
    sub = parser.add_subparsers(dest="command", required=True)

    p_auth = sub.add_parser("auth")
    p_auth.add_argument("--account", required=True)

    sub.add_parser("status")
    sub.add_parser("rescan")
    sub.add_parser("serve")

    p_ctrl = sub.add_parser("control")
    p_ctrl.add_argument("--id", type=int, required=True)
    p_ctrl.add_argument("--power", choices=["on", "off"])
    p_ctrl.add_argument("--temp", type=float)
    p_ctrl.add_argument("--mode", choices=list(MODE_TO_INT.keys()))
    p_ctrl.add_argument("--fan", choices=list(FAN_TO_INT.keys()))
    p_ctrl.add_argument("--eco", choices=["on", "off"])
    p_ctrl.add_argument("--sleep", choices=["on", "off"])
    p_ctrl.add_argument("--swing", choices=["on", "off"])

    args = parser.parse_args()

    if args.command == "serve":
        sys.path.insert(0, str(Path(__file__).resolve().parent))
        import bridge_daemon

        bridge_daemon.main()
        return

    try:
        if args.command == "auth":
            password = sys.stdin.read().strip()
            result = asyncio.run(cmd_auth(args.account.strip(), password))
        elif args.command == "status":
            result = asyncio.run(cmd_status())
        elif args.command == "rescan":
            result = asyncio.run(cmd_rescan())
        elif args.command == "control":
            result = asyncio.run(
                cmd_control(
                    args.id,
                    args.power,
                    args.temp,
                    args.mode,
                    args.fan,
                    args.eco,
                    args.sleep,
                    args.swing,
                )
            )
        else:
            result = {"ok": False, "error": "Unknown command"}
    except Exception as exc:
        result = {"ok": False, "error": str(exc)}

    print(json.dumps(result, ensure_ascii=False))


if __name__ == "__main__":
    main()
