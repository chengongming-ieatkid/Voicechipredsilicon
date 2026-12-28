"""Gui dich som: PC thay im 0,3 s thi goi /translate ngay, trong luc FPGA con cho du 0,8 s.

Noi tiep thi bo ket qua va gui lai ca cau, nen cau ngap ngung khong bi cat ma van nhanh.
"""
from __future__ import annotations

import time
from concurrent.futures import Future, ThreadPoolExecutor
from typing import Optional

import numpy as np
import requests
from scipy.signal import butter, sosfilt

from services import directions

FRAME_BYTES = 320        # 10 ms @ 16 kHz int16
PRE_FRAMES = 20          # Lay on nen tu 200 ms dau (nam trong pre-roll 300 ms)
OFF_RATIO = 1.75         # Nguong "con tieng", giong muc SW0 cua adaptive_vad
MIN_OFF = 24.0
BLIP_FRAMES = 3          # Tieng dong <= 30 ms khong tinh la noi tiep
EARLY_FRAMES = 30        # Im 0,3 s thi gui som
MAX_QUIET_FRAMES = 95    # FPGA cho 0,8 s; qua 0,95 s nghia la FPGA con nghe thay tieng
_SOS = butter(2, 160, "highpass", fs=16000, output="sos")


class SpeechTail:
    """Dem so khung im lien tuc o cuoi cau dang thu."""

    def __init__(self) -> None:
        self.last_floor: Optional[float] = None
        self.start()

    def start(self) -> None:
        self._zi = np.zeros((_SOS.shape[0], 2))
        self._pre: list[float] = []
        self._run = 0
        self.floor: Optional[float] = None
        self.quiet = self.loud = 0
        self.t_voice_end = 0.0
        self.resumed = False

    def feed(self, frame: bytes) -> None:
        x = np.frombuffer(frame[: len(frame) & ~1], dtype="<i2").astype(np.float64)
        if x.size == 0:
            return
        y, self._zi = sosfilt(_SOS, x, zi=self._zi)
        e = float(np.mean(np.abs(y)))
        self.resumed = False
        if len(self._pre) < PRE_FRAMES:
            self._pre.append(e)
            if len(self._pre) == PRE_FRAMES:
                live = [v for v in self._pre if v > 1.0]  # Bo khung bi tat tieng sau khi loa phat
                if len(live) >= 8:
                    self.last_floor = float(np.percentile(live, 30))
                self.floor = self.last_floor
            return
        if self.floor is None:
            return
        if e >= max(MIN_OFF, OFF_RATIO * self.floor):
            self._run += 1
            if self._run > BLIP_FRAMES:
                self.resumed = self.quiet > 0
                self.quiet = 0
                self.loud += 1
                self.t_voice_end = time.monotonic()
                return
        else:
            self._run = 0
        self.quiet += 1


class EarlyTranslator:
    """Goi server tren luong nen; giu toi da 1 ban dich som con hop le."""

    def __init__(self, server_url: str, enabled: bool = True) -> None:
        self.url, self.enabled = server_url.rstrip("/") + "/translate?history=0", enabled
        self.tail = SpeechTail()
        self._pool = ThreadPoolExecutor(max_workers=4)
        self._early: Optional[Future] = None
        self.calls = 0
        self.direction = directions.VI2EN

    def start(self, direction: str = directions.VI2EN) -> None:
        self.direction = direction  # Chot tu dau cau: gat switch giua cau khong lam lech
        self._early = None
        self.calls = 0
        self.tail.start()

    def on_frame(self, frame: bytes, utt_pcm: bytearray) -> None:
        self.tail.feed(frame)
        if self.tail.resumed:
            self._early = None  # Nguoi noi noi tiep: ban dich som thieu cau
        if (self.enabled and self._early is None and self.tail.loud >= 4
                and self.tail.quiet == EARLY_FRAMES):
            self._early = self._submit(bytes(utt_pcm))

    def finish(self, pcm: bytes) -> tuple[Future, bool]:
        """Cau da chot: dung lai ban dich som neu con dung, khong thi gui ca cau."""
        fut, self._early = self._early, None
        if fut is not None and self.tail.quiet <= MAX_QUIET_FRAMES and not (fut.done() and fut.exception()):
            return fut, True
        return self._submit(pcm), False

    def _submit(self, pcm: bytes) -> Future:
        self.calls += 1
        return self._pool.submit(self._post, pcm, self.direction)

    def _post(self, pcm: bytes, direction: str) -> dict:
        for attempt in (1, 2):  # Mang chap chon: thu lai 1 lan truoc khi bo cau
            try:
                r = requests.post(self.url, data=pcm, timeout=12.0, params={"direction": direction},
                                  headers={"Content-Type": "application/octet-stream"})
                r.raise_for_status()
                return r.json()
            except requests.RequestException:
                if attempt == 2:
                    raise
                time.sleep(0.3)
        raise RuntimeError("khong toi duoc day")
