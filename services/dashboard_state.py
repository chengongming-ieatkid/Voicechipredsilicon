"""Trang thai thoi gian thuc cho Live Demo Dashboard (thread-safe, khong chan UART)."""
from __future__ import annotations

import queue, threading, time
from typing import Any, Dict, List

import requests

_HW_KEYS = ("fifo_free", "sw", "crc_err", "overflow", "underrun", "e2e_ms", "peak_db", "rms_db")


class DashboardStore:
    """Luu trang thai he thong, telemetry FPGA va lich su cau dich gan nhat."""

    def __init__(self, max_history: int = 30) -> None:
        self._lock = threading.Lock()
        self._max_history = max_history
        self._seq_id = 0
        self._state = "IDLE"
        self._last_seen = 0.0
        self._hw: Dict[str, Any] = {
            "fifo_free": 32768,
            "sw": 0,
            "crc_err": 0,
            "overflow": 0,
            "underrun": 0,
            "e2e_ms": None,
            "peak_db": None,
            "rms_db": None,
            "connected": False,
            "last_seen": 0.0,
        }
        self._history: List[Dict[str, Any]] = []

    def update_telemetry(self, data: Dict[str, Any]) -> None:
        now = time.time()
        with self._lock:
            st = data.get("state")
            if isinstance(st, str) and st:
                self._state = st.upper()
            for key in _HW_KEYS:
                if key in data and data[key] is not None:
                    self._hw[key] = data[key]
            if data.get("e2e_ms") is not None and self._history:
                self._history[0]["e2e_ms"] = data["e2e_ms"]
            self._last_seen = now
            self._hw["last_seen"] = now
            self._hw["connected"] = True

    def add_utterance(
        self,
        lang: str,
        src_text: str,
        out_text: str,
        stt_ms: float,
        tts_ms: float,
        total_ms: float,
        dur_s: float,
        out_lang: str = "en",
    ) -> None:
        with self._lock:
            self._seq_id += 1
            item = {
                "id": self._seq_id,
                "time": time.strftime("%H:%M:%S"),
                "lang": lang or "Tiếng Việt",
                "src_text": src_text,
                "out_text": out_text,
                "out_lang": out_lang,
                "stt_ms": stt_ms,
                "tts_ms": tts_ms,
                "total_ms": total_ms,
                "e2e_ms": None,
                "dur_s": round(dur_s, 2),
            }
            self._history.insert(0, item)
            if len(self._history) > self._max_history:
                del self._history[self._max_history :]

    def clear(self) -> None:
        with self._lock:
            self._history.clear()

    def snapshot(self, engine: str) -> Dict[str, Any]:
        now = time.time()
        with self._lock:
            hw = dict(self._hw)
            hw["connected"] = (now - self._last_seen) < 3.0 if self._last_seen > 0 else False
            return {
                "state": self._state,
                "engine": engine,
                "hw": hw,
                "history": [dict(x) for x in self._history],
            }


class TelemetryClient:
    """Gui telemetry len server qua thread nen de khong bao gio lam tre luong UART."""

    def __init__(self, server_url: str) -> None:
        self._url = server_url.rstrip("/") + "/api/telemetry"
        self._q: "queue.Queue[Dict[str, Any]]" = queue.Queue(maxsize=8)
        self._sess = requests.Session()
        self._thread = threading.Thread(target=self._worker, daemon=True)
        self._thread.start()

    def send(self, payload: Dict[str, Any]) -> None:
        try:
            self._q.put_nowait(payload)
        except queue.Full:
            try:
                self._q.get_nowait()
            except queue.Empty:
                pass
            try:
                self._q.put_nowait(payload)
            except queue.Full:
                pass

    def _worker(self) -> None:
        while True:
            item = self._q.get()
            try:
                self._sess.post(self._url, json=item, timeout=0.3)
            except Exception:
                pass
