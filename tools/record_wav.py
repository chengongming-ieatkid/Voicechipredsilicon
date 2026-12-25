#!/usr/bin/env python3
"""Thu khung AUDIO_UP (0x01) tu Mode 4 tren Basys 3 va ghi ra file WAV 16 kHz mono."""
from __future__ import annotations

import argparse, math, os, sys, time, wave
from typing import Optional

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from selftest_uart import FrameParser, open_serial, parse_status, TYPE_STATUS

TYPE_AUDIO_UP = 0x01
SAMPLE_RATE = 16000
FRAME_PCM_BYTES = 320


def write_wav_int16(path: str, pcm_bytes: bytes, sr: int = SAMPLE_RATE) -> None:
    """Ghi luong PCM int16 little-endian mono ra file WAV."""
    out_dir = os.path.dirname(os.path.abspath(path))
    if out_dir and not os.path.exists(out_dir):
        os.makedirs(out_dir, exist_ok=True)
    with wave.open(path, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sr)
        wf.writeframes(pcm_bytes)


def calc_peak_rms_dbfs(pcm_bytes: bytes) -> tuple[float, float]:
    """Tinh muc dinh va RMS theo don vi dBFS tu PCM int16 LE."""
    if len(pcm_bytes) < 2:
        return (-120.0, -120.0)
    samples = np.frombuffer(pcm_bytes, dtype="<i2").astype(np.float64) / 32768.0
    peak = float(np.max(np.abs(samples)))
    rms = float(np.sqrt(np.mean(samples * samples)))
    peak_db = 20.0 * math.log10(peak) if peak > 1e-6 else -120.0
    rms_db = 20.0 * math.log10(rms) if rms > 1e-6 else -120.0
    return (peak_db, rms_db)


def record_audio(port: str, baud: int, seconds: float, out_path: str) -> int:
    target_frames = max(1, int(round(seconds * 100.0)))  # 10 ms / khung
    # FTDI USB-UART tren Windows co latency timer 16 ms -> tang timeout parser len 100 ms
    parser = FrameParser(timeout_s=0.10)
    pcm_buf = bytearray()
    got_frames = 0
    drop_frames = 0
    last_seq: Optional[int] = None
    last_status: Optional[dict] = None
    t_start = time.monotonic()
    deadline = t_start + seconds + 5.0

    print(f"Dang thu {seconds:.1f}s ({target_frames} khung) tu {port} @ {baud} baud...")
    print("Nho gat SW[15:12] = 0100 (Mode 4) tren Basys 3.")

    with open_serial(port, baud, timeout=0.05) as ser:
        while got_frames < target_frames and time.monotonic() < deadline:
            chunk = ser.read(max(1, ser.in_waiting or 1))
            if not chunk:
                continue
            for ftype, seq, payload in parser.feed(chunk):
                if ftype == TYPE_AUDIO_UP and len(payload) == 1 + FRAME_PCM_BYTES:
                    if last_seq is not None:
                        diff = (seq - last_seq) & 0xFF
                        if diff > 1:
                            drop_frames += diff - 1
                    last_seq = seq
                    pcm_buf.extend(payload[1:])
                    got_frames += 1
                    if got_frames % 100 == 0 or got_frames == target_frames:
                        print(f"  Thu duoc {got_frames:4d}/{target_frames} khung "
                              f"(drop={drop_frames}, crc_pc={parser.crc_errors})")
                elif ftype == TYPE_STATUS:
                    st = parse_status(payload)
                    if st is not None:
                        last_status = st

    if got_frames == 0:
        print("[FAIL] Khong nhan duoc khung AUDIO_UP nao! Kiem tra SW[15:12] = 0100 va day mic.")
        return 1

    write_wav_int16(out_path, bytes(pcm_buf), SAMPLE_RATE)
    peak_db, rms_db = calc_peak_rms_dbfs(bytes(pcm_buf))
    dur_s = len(pcm_buf) / (2.0 * SAMPLE_RATE)
    print(f"PASS: Da luu {out_path} ({dur_s:.2f} s, {got_frames} khung, drop={drop_frames})")
    print(f"      Peak = {peak_db:.1f} dBFS | RMS = {rms_db:.1f} dBFS")
    if last_status is not None:
        print(f"      STATUS cuoi: sw=0x{last_status['sw']:04X} "
              f"crc_err={last_status['crc_err']} ovf={last_status['overflow']} und={last_status['underrun']}")
    return 0


def build_argparser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(description="Thu am AUDIO_UP tu Mode 4 Basys 3 ra WAV 16 kHz")
    p.add_argument("--port", required=True, help="Cong COM tren Windows (vd: COM16)")
    p.add_argument("--baud", type=int, default=2000000, help="Toc do baud (mac dinh 2000000)")
    p.add_argument("--seconds", type=float, default=5.0, help="Thoi gian thu (giay)")
    p.add_argument("--out", default="rec_16k.wav", help="Duong dan file WAV xuat ra")
    return p


def main() -> int:
    args = build_argparser().parse_args()
    return record_audio(args.port, args.baud, args.seconds, args.out)


if __name__ == "__main__":
    sys.exit(main())
