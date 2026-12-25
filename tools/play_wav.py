#!/usr/bin/env python3
"""Doc file WAV, resample ve 16 kHz mono int16 LE va phat qua Mode 5 co dieu toc credit."""
from __future__ import annotations

import argparse, math, os, struct, sys, time
from typing import Optional

import numpy as np
from scipy.io import wavfile
from scipy.signal import resample_poly

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from selftest_uart import FrameParser, open_serial, pack_frame, parse_status, TYPE_CTRL, TYPE_STATUS

TYPE_AUDIO_DOWN = 0x02
TYPE_EVENT = 0x06
CMD_PLAY_END = 0x05
TARGET_SR = 16000
RESERVE_BYTES = 512

EVENT_NAMES = {
    0x01: "SPEECH_START",
    0x02: "SPEECH_END",
    0x03: "BTN",
    0x04: "PLAY_START",
    0x05: "PLAY_DONE",
    0x06: "UNDERRUN",
}


def load_wav_as_pcm16_mono_16k(path: str) -> bytes:
    """Doc WAV (int16/int32/uint8/float32), gop mono, resample 16 kHz va xuat int16 LE."""
    sr, data = wavfile.read(path)
    arr = np.asarray(data)
    if arr.dtype == np.uint8:
        f = (arr.astype(np.float64) - 128.0) / 128.0
    elif arr.dtype == np.int16:
        f = arr.astype(np.float64) / 32768.0
    elif arr.dtype == np.int32:
        f = arr.astype(np.float64) / 2147483648.0
    elif np.issubdtype(arr.dtype, np.floating):
        f = np.clip(arr.astype(np.float64), -1.0, 1.0)
    else:
        raise ValueError(f"Dinh dang WAV chua ho tro: {arr.dtype}")

    if f.ndim == 2:
        f = np.mean(f, axis=1)
    if sr != TARGET_SR:
        g = math.gcd(int(sr), TARGET_SR)
        f = resample_poly(f, TARGET_SR // g, int(sr) // g)
    pcm = np.clip(np.round(f * 32767.0), -32768, 32767).astype("<i2")
    return pcm.tobytes()


def generate_test_tone(duration_s: float = 2.0) -> bytes:
    """Sinh tin hieu thu 2 giay: 440 Hz -> 660 Hz -> 880 Hz (16 kHz mono int16 LE)."""
    n = int(duration_s * TARGET_SR)
    t = np.arange(n, dtype=np.float64) / TARGET_SR
    freqs = np.where(t < duration_s / 3.0, 440.0, np.where(t < 2.0 * duration_s / 3.0, 660.0, 880.0))
    phase = 2.0 * math.pi * np.cumsum(freqs) / TARGET_SR
    pcm = (0.45 * 32767.0 * np.sin(phase)).astype("<i2")
    return pcm.tobytes()


class CreditController:
    """Dieu toc credit theo STATUS: chi gui chunk khi (fifo_free - sent_since_status) >= len(chunk) + 512."""

    def __init__(self, reserve: int = RESERVE_BYTES) -> None:
        self.reserve = reserve
        self.last_fifo_free = 0
        self.sent_since_status = 0

    def on_status(self, fifo_free: int) -> None:
        self.last_fifo_free = fifo_free
        self.sent_since_status = 0

    def available_credit(self) -> int:
        return self.last_fifo_free - self.sent_since_status

    def can_send(self, chunk_len: int) -> bool:
        return self.available_credit() >= (chunk_len + self.reserve)

    def mark_sent(self, chunk_len: int) -> None:
        self.sent_since_status += chunk_len


def play_pcm(port: str, baud: int, pcm: bytes, chunk_sz: int = 512) -> int:
    if len(pcm) == 0:
        print("[FAIL] Du lieu PCM rong.")
        return 1
    if chunk_sz <= 0 or chunk_sz > 1024 or (chunk_sz % 2 != 0):
        print("[FAIL] --chunk phai la so chan trong khoang 2..1024.")
        return 1

    parser = FrameParser()
    credit = CreditController(RESERVE_BYTES)
    offset = 0
    seq = 0
    sent_chunks = 0
    underrun_events = 0
    saw_play_start = False
    saw_play_done = False
    play_end_sent = False
    t_start = time.monotonic()

    print(f"Chuan bi phat {len(pcm)} B ({len(pcm)/32000.0:.2f} s) qua {port} @ {baud} baud (chunk={chunk_sz} B)...")
    print("Nho gat SW[15:12] = 0101 (Mode 5) tren Basys 3.")

    def drain_rx(ser) -> None:
        nonlocal underrun_events, saw_play_start, saw_play_done
        n = ser.in_waiting
        if n <= 0:
            return
        for ftype, _seq, payload in parser.feed(ser.read(n)):
            if ftype == TYPE_STATUS:
                st = parse_status(payload)
                if st is not None:
                    credit.on_status(st["fifo_free"])
            elif ftype == TYPE_EVENT and len(payload) >= 1:
                ev = payload[0]
                print(f"  [EVENT] 0x{ev:02X} {EVENT_NAMES.get(ev, 'UNKNOWN')}")
                if ev == 0x04:
                    saw_play_start = True
                elif ev == 0x05:
                    saw_play_done = True
                elif ev == 0x06:
                    underrun_events += 1

    with open_serial(port, baud, timeout=0.02) as ser:
        # Doi STATUS dau tien de lay fifo_free thuc tu FPGA
        wait_st_deadline = time.monotonic() + 2.0
        while credit.last_fifo_free == 0 and time.monotonic() < wait_st_deadline:
            drain_rx(ser)
            time.sleep(0.005)
        if credit.last_fifo_free == 0:
            print("[FAIL] Khong nhan duoc STATUS co fifo_free > 0 (kiem tra SW[15:12] = 0101).")
            return 1
        print(f"  FIFO free ban dau = {credit.last_fifo_free} B")

        send_deadline = time.monotonic() + (len(pcm) / 32000.0) + 15.0
        while offset < len(pcm) and time.monotonic() < send_deadline:
            drain_rx(ser)
            chunk = pcm[offset : offset + chunk_sz]
            if credit.can_send(len(chunk)):
                ser.write(pack_frame(TYPE_AUDIO_DOWN, seq & 0xFF, chunk))
                ser.flush()
                credit.mark_sent(len(chunk))
                offset += len(chunk)
                seq += 1
                sent_chunks += 1
            else:
                time.sleep(0.002)

        if offset < len(pcm):
            print(f"[FAIL] Timeout khi gui audio ({offset}/{len(pcm)} B).")
            return 1

        ser.write(pack_frame(TYPE_CTRL, seq & 0xFF, struct.pack(">BH", CMD_PLAY_END, 0)))
        ser.flush()
        play_end_sent = True
        print(f"  Da gui xong {sent_chunks} chunk + PLAY_END. Cho PLAY_DONE...")

        done_deadline = time.monotonic() + 5.0
        while not saw_play_done and time.monotonic() < done_deadline:
            drain_rx(ser)
            time.sleep(0.005)

    elapsed = time.monotonic() - t_start
    print(f"DONE: {len(pcm)} B trong {elapsed:.2f} s | PLAY_START={saw_play_start} "
          f"PLAY_DONE={saw_play_done} UNDERRUN={underrun_events} play_end_sent={play_end_sent}")
    return 0 if saw_play_done else 1


def build_argparser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(description="Phat file WAV qua Mode 5 Basys 3 co dieu toc credit")
    p.add_argument("--port", required=True, help="Cong COM tren Windows (vd: COM16)")
    p.add_argument("--baud", type=int, default=2000000, help="Toc do baud (mac dinh 2000000)")
    p.add_argument("--wav", default=None, help="Duong dan file WAV can phat")
    p.add_argument("--chunk", type=int, default=512, help="Kich thuoc chunk PCM (mac dinh 512 B)")
    p.add_argument("--gen-test-tone", action="store_true", help="Sinh giai dieu thu 440/660/880 Hz (2 s)")
    return p


def main() -> int:
    args = build_argparser().parse_args()
    if args.gen_test_tone:
        pcm = generate_test_tone(2.0)
    elif args.wav:
        pcm = load_wav_as_pcm16_mono_16k(args.wav)
    else:
        print("Can truyen --wav <duong_dan> hoac --gen-test-tone.")
        return 1
    return play_pcm(args.port, args.baud, pcm, args.chunk)


if __name__ == "__main__":
    sys.exit(main())
