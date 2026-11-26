"""Long-running LAN bridge daemon.

Keeps one persistent, authenticated TCP connection per air conditioner so that
commands are sent instantly (no per-command process spawn / handshake) and
status is pushed to the app as soon as the AC reports it.

Protocol: newline-delimited JSON over stdin/stdout.
  request : {"id": 1, "cmd": "status" | "control" | "rescan" | "auth", ...}
  response: {"id": 1, "ok": true, "configured": true, "data": ...}
  event   : {"event": "devices", "configured": true, "data": [...]}
"""

from __future__ import annotations

import asyncio
import json
import sys
import time
from typing import Any

from midealocal.devices.ac import DeviceAttributes, MideaACDevice
from midealocal.devices.ac.message import MessageQuery
from midealocal.discover import discover

import midea_bridge as mb

REFRESH_INTERVAL = 12.0      # seconds between lightweight status queries
HEARTBEAT_INTERVAL = 6.0     # seconds between keep-alive packets
OFFLINE_GRACE = 60.0         # keep showing "online" this long after a drop
READY_WAIT = 4.0             # max wait for first real status before a command


def now() -> float:
    return time.monotonic()


class ManagedAC:
    def __init__(self, cfg: dict[str, Any], on_change) -> None:
        self.cfg = cfg
        self.on_change = on_change
        self.dev: MideaACDevice = mb.make_device(cfg)
        self.dev.register_update(self._on_update)
        self.connected = False
        self.last_connected = 0.0
        self.started = now()
        self.stopped = False
        self.lock = asyncio.Lock()
        self.task: asyncio.Task | None = None
        self.connected_event = asyncio.Event()

    @property
    def device_id(self) -> int:
        return int(self.cfg["device_id"])

    @property
    def ready(self) -> bool:
        return self.dev.attributes.get("indoor_temperature") is not None

    @property
    def online(self) -> bool:
        if self.connected:
            return True
        if self.last_connected and now() - self.last_connected < OFFLINE_GRACE:
            return True
        # Still within the initial connection window
        return now() - self.started < 15.0

    def _on_update(self, _status: dict[str, Any]) -> None:
        if self.connected:
            self.last_connected = now()
        self.on_change()

    def start(self) -> None:
        self.task = asyncio.create_task(self._run())

    async def stop(self) -> None:
        self.stopped = True
        if self.task:
            self.task.cancel()
            try:
                await self.task
            except (asyncio.CancelledError, Exception):
                pass
        try:
            await self.dev.close_socket()
        except Exception:
            pass

    def _set_connected(self, value: bool) -> None:
        self.connected = value
        if value:
            self.last_connected = now()
            self.connected_event.set()
        else:
            self.connected_event.clear()
        self.on_change()

    def _query_status(self) -> None:
        self.dev.build_send(MessageQuery(self.dev._message_protocol_version))

    async def _run(self) -> None:
        backoff = 1.0
        while not self.stopped:
            try:
                ok = await asyncio.wait_for(self.dev.connect(check_protocol=False), timeout=8.0)
            except Exception:
                ok = False
            if not ok:
                try:
                    await self.dev.close_socket()
                except Exception:
                    pass
                await asyncio.sleep(backoff)
                backoff = min(backoff * 2, 15.0)
                continue

            backoff = 1.0
            self._set_connected(True)
            try:
                # Full refresh once per connection, then only the main status query.
                await self.dev.refresh_status(check_protocol=False)
                last_refresh = last_heartbeat = now()
                while not self.stopped:
                    reader = self.dev._reader_task
                    if reader is None or reader.done():
                        break
                    t = now()
                    self.last_connected = t
                    if t - last_refresh >= REFRESH_INTERVAL:
                        self._query_status()
                        last_refresh = last_heartbeat = t
                    elif t - last_heartbeat >= HEARTBEAT_INTERVAL:
                        self.dev.send_heartbeat()
                        last_heartbeat = t
                    await asyncio.sleep(0.5)
            except asyncio.CancelledError:
                raise
            except Exception as exc:
                log(f"[{self.device_id}] connection error: {exc!r}")

            self._set_connected(False)
            try:
                await self.dev.close_socket()
            except Exception:
                pass
            if not self.stopped:
                await asyncio.sleep(1.0)

    async def wait_ready(self, timeout: float) -> bool:
        deadline = now() + timeout
        while now() < deadline:
            if self.connected and self.ready:
                return True
            await asyncio.sleep(0.05)
        return self.connected and self.ready

    def _set(self, attr: str, value: Any) -> None:
        self.dev.set_attribute(attr, value)
        # Keep the local cache authoritative so the next full-state packet
        # (every Midea set command carries the whole state) uses this value.
        self.dev._attributes[DeviceAttributes[attr]] = value

    async def control(self, p: dict[str, Any]) -> dict[str, Any]:
        if not await self.wait_ready(READY_WAIT):
            return {
                "ok": False,
                "configured": True,
                "error": f"{self.cfg['name']} 暂未连上（正在自动重连），本次操作未发送，避免误改状态。",
            }
        async with self.lock:
            power = p.get("power")
            if power == "off":
                self._set("power", False)
            else:
                if power == "on" and not self.dev.attributes.get("power"):
                    self._set("power", True)
                mode = p.get("mode")
                if mode in mb.MODE_TO_INT:
                    self._set("mode", mb.MODE_TO_INT[mode])
                    self._set("power", True)
                temp = p.get("temp")
                if temp is not None:
                    lo = float(self.dev.attributes.get("min_temperature") or 16)
                    hi = float(self.dev.attributes.get("max_temperature") or 30)
                    self._set("target_temperature", min(max(float(temp), lo), hi))
                fan = p.get("fan")
                if fan in mb.FAN_TO_INT:
                    self._set("fan_speed", mb.FAN_TO_INT[fan])
                if p.get("eco") is not None:
                    self._set("eco_mode", p["eco"] == "on")
                if p.get("sleep") is not None:
                    self._set("sleep_mode", p["sleep"] == "on")
                if p.get("swing") is not None:
                    self._set("swing_vertical", p["swing"] == "on")
        self.on_change()
        # Ask the AC to confirm shortly afterwards; the reply is pushed as an event.
        asyncio.get_running_loop().call_later(0.6, self._safe_query)
        return {"ok": True, "configured": True, "data": self.serialize()}

    def _safe_query(self) -> None:
        try:
            if self.connected:
                self._query_status()
        except Exception:
            pass

    def serialize(self) -> dict[str, Any]:
        has_state = self.ready
        data = mb.serialize_device(self.cfg, self.dev if has_state else None, has_state)
        data["online"] = self.online
        data["connecting"] = not (self.connected and has_state)
        return data


class Daemon:
    def __init__(self) -> None:
        self.devices: list[ManagedAC] = []
        self._emit_handle: asyncio.TimerHandle | None = None
        self._last_snapshot = ""

    def configured(self) -> bool:
        return bool(self.devices)

    async def load(self) -> None:
        for m in self.devices:
            await m.stop()
        self.devices = [ManagedAC(cfg, self.schedule_emit) for cfg in mb.load_config()]
        for m in self.devices:
            m.start()
        self.schedule_emit()

    def snapshot(self) -> list[dict[str, Any]]:
        return [m.serialize() for m in self.devices]

    def schedule_emit(self) -> None:
        if self._emit_handle is not None:
            return
        loop = asyncio.get_running_loop()
        self._emit_handle = loop.call_later(0.12, self._emit)

    def _emit(self) -> None:
        self._emit_handle = None
        data = self.snapshot()
        payload = json.dumps(
            {"event": "devices", "configured": self.configured(), "data": data},
            ensure_ascii=False,
        )
        if payload != self._last_snapshot:
            self._last_snapshot = payload
            write_line(payload)

    async def ticker(self) -> None:
        # Re-evaluates grace windows / connecting flags even without traffic.
        while True:
            await asyncio.sleep(2.0)
            self.schedule_emit()

    async def handle(self, req: dict[str, Any]) -> dict[str, Any]:
        cmd = req.get("cmd")
        if cmd == "status":
            return {"ok": True, "configured": self.configured(), "data": self.snapshot()}
        if cmd == "control":
            did = int(req.get("device_id", 0))
            m = next((d for d in self.devices if d.device_id == did), None)
            if m is None:
                return {"ok": False, "configured": self.configured(), "error": f"未找到设备 {did}"}
            return await m.control(req)
        if cmd == "rescan":
            configs = mb.load_config()
            found = await discover()
            changed = False
            for cfg in configs:
                did = int(cfg["device_id"])
                if did in found and found[did]["ip_address"] != cfg.get("ip"):
                    cfg["ip"] = found[did]["ip_address"]
                    changed = True
            if changed:
                mb.save_config(configs)
            await self.load()
            return {"ok": True, "configured": self.configured(), "data": self.snapshot()}
        if cmd == "auth":
            # Release persistent connections so pairing can talk to the ACs.
            for m in self.devices:
                await m.stop()
            self.devices = []
            result = await mb.cmd_auth(str(req.get("account", "")).strip(), str(req.get("password", "")))
            await self.load()
            if result.get("ok"):
                result["data"] = self.snapshot()
            return result
        return {"ok": False, "error": f"未知命令 {cmd}"}


def write_line(text: str) -> None:
    sys.stdout.write(text + "\n")
    sys.stdout.flush()


def log(text: str) -> None:
    sys.stderr.write(f"{time.strftime('%H:%M:%S')} {text}\n")
    sys.stderr.flush()


async def serve() -> None:
    daemon = Daemon()
    await daemon.load()
    asyncio.create_task(daemon.ticker())

    loop = asyncio.get_running_loop()
    reader = asyncio.StreamReader()
    await loop.connect_read_pipe(lambda: asyncio.StreamReaderProtocol(reader), sys.stdin)

    async def run_request(req: dict[str, Any]) -> None:
        rid = req.get("id")
        try:
            resp = await daemon.handle(req)
        except Exception as exc:
            log(f"request {req.get('cmd')} failed: {exc!r}")
            resp = {"ok": False, "error": str(exc)}
        resp["id"] = rid
        write_line(json.dumps(resp, ensure_ascii=False))

    while True:
        line = await reader.readline()
        if not line:
            break  # app closed the pipe -> exit
        try:
            req = json.loads(line.decode("utf-8"))
        except Exception:
            continue
        asyncio.create_task(run_request(req))

    for m in daemon.devices:
        await m.stop()


def main() -> None:
    try:
        asyncio.run(serve())
    except KeyboardInterrupt:
        pass
