#!/usr/bin/env python3
"""Cau noi UART <-> FastAPI cho VoiceBridge Mode 0 (chay tron vong & do latency).

Chay:
  python uart_bridge.py --port COM16 --baud 2000000 --server http://127.0.0.1:8000
"""
from __future__ import annotations

import argparse, base64, os, struct, sys, textwrap, time
from typing import Optional

ROOT_DIR = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, ROOT_DIR)
sys.path.insert(0, os.path.join(ROOT_DIR, "tools"))
from services.dashboard_state import TelemetryClient
from services.early_translate import EarlyTranslator

from selftest_uart import (
    CMD_LCD_CLEAR, CMD_SET_STATE, CMD_SHOW_MS, FrameParser,
    TYPE_CTRL, TYPE_STATUS, TYPE_TEXT, open_serial, pack_frame, parse_status,
)
from play_wav import (
    CMD_PLAY_END, CreditController, EVENT_NAMES, RESERVE_BYTES, TYPE_AUDIO_DOWN, TYPE_EVENT,
)
from record_wav import TYPE_AUDIO_UP, calc_peak_rms_dbfs, write_wav_int16

STATE_IDLE, STATE_LISTEN, STATE_THINK, STATE_SPEAK, STATE_ERROR = 0, 1, 2, 3, 4
CMD_BEEP = 0x02


def format_lcd_payload(line1: str, line2: str) -> bytes:
    """Chuan hoa 2 dong ASCII 16 ky tu (tong 32 byte) cho khung TEXT."""
    b1 = line1.encode("ascii", errors="replace")[:16].ljust(16, b" ")
    b2 = line2.encode("ascii", errors="replace")[:16].ljust(16, b" ")
    return b1 + b2


def wrap_lcd_lines(text: str, width: int = 16) -> list[str]:
    """Ngat chuoi ASCII thanh danh sach cac dong <= 16 ky tu cho LCD1602."""
    clean = " ".join(text.encode("ascii", errors="replace").decode("ascii").split())
    return textwrap.wrap(clean, width=width, break_long_words=True, break_on_hyphens=False) or [""]


def build_ctrl_frame(seq: int, cmd: int, param: int = 0) -> bytes:
    return pack_frame(TYPE_CTRL, seq & 0xFF, struct.pack(">BH", cmd & 0xFF, param & 0xFFFF))


class VoiceBridgeHost:
    """Quan ly luong khung UART, goi /translate, dieu toc credit va do latency."""

    def __init__(self, ser, server_url: str, chunk_sz: int = 512, save_dir: Optional[str] = None,
                 early: bool = True) -> None:
        self.ser, self.server_url = ser, server_url.rstrip("/")
        self.chunk_sz, self.save_dir = chunk_sz, save_dir
        self.parser = FrameParser(timeout_s=0.10)  # Windows FTDI latency timer 16 ms
        self.credit, self.tx_seq = CreditController(RESERVE_BYTES), 0
        self.utt_pcm, self.utt_id, self.utt_frames, self.utt_drops = bytearray(), 0, 0, 0
        self.last_aup_seq: Optional[int] = None
        self.to0 = self.crc0 = 0
        self.saw_speech_end = self.utt_ready = False
        self.t_speech_start = self.t_speech_end = self._last_st_push = 0.0
        self.waiting_play_start = self.latency_shown = False
        self.lcd_lines: list[str] = []
        self.lcd_idx, self.lcd_next_t = 0, 0.0
        self.tel = TelemetryClient(self.server_url)
        self.ai = EarlyTranslator(self.server_url, early)
        self.t_voice_end = 0.0  # Moc noi xong that (giam khao bam gio tu day)

    def _next_seq(self) -> int:
        s = self.tx_seq & 0xFF
        self.tx_seq = (self.tx_seq + 1) & 0xFF
        return s

    def send_text(self, line1: str, line2: str) -> None:
        self.ser.write(pack_frame(TYPE_TEXT, self._next_seq(), format_lcd_payload(line1, line2)))
        self.ser.flush()

    def send_ctrl(self, cmd: int, param: int = 0) -> None:
        self.ser.write(build_ctrl_frame(self._next_seq(), cmd, param))
        self.ser.flush()

    def start_lcd_scroll(self, text: str) -> None:
        self.lcd_lines = wrap_lcd_lines(text, 16)
        self.lcd_idx = 0
        l2 = self.lcd_lines[1] if len(self.lcd_lines) > 1 else ""
        self.send_text(self.lcd_lines[0], l2)
        self.lcd_next_t = time.monotonic() + 2.0

    def tick_lcd_scroll(self) -> None:
        if self.lcd_idx + 2 < len(self.lcd_lines) and time.monotonic() >= self.lcd_next_t:
            self.lcd_idx += 1
            self.send_text(self.lcd_lines[self.lcd_idx], self.lcd_lines[self.lcd_idx + 1])
            self.lcd_next_t = time.monotonic() + 2.0

    def drain_uart(self) -> None:
        n = self.ser.in_waiting
        if n <= 0:
            return
        for ftype, seq, payload in self.parser.feed(self.ser.read(n)):
            if ftype == TYPE_STATUS:
                st = parse_status(payload)
                if st is not None:
                    self.credit.on_status(st["fifo_free"])
                    now = time.monotonic()
                    if now - self._last_st_push >= 0.25:
                        self._last_st_push = now
                        self.tel.send({k: st[k] for k in ("fifo_free", "sw", "crc_err", "overflow", "underrun")})
            elif ftype == TYPE_AUDIO_UP and len(payload) >= 2:
                flags, pcm = payload[0], payload[1:]
                if flags & 0x02:  # Bit 1 = khung dau cau
                    self.ai.start()
                    self.utt_pcm = bytearray(pcm)
                    self.utt_frames, self.utt_drops = 1, 0
                    self.last_aup_seq = seq
                    self.to0, self.crc0 = self.parser.timeouts, self.parser.crc_errors
                else:
                    if self.last_aup_seq is not None:
                        diff = (seq - self.last_aup_seq) & 0xFF
                        if diff > 1:
                            self.utt_drops += diff - 1
                    self.last_aup_seq = seq
                    self.utt_frames += 1
                    self.utt_pcm.extend(pcm)
                self.ai.on_frame(pcm, self.utt_pcm)
                if flags & 0x04:  # Bit 2 = khung cuoi cau
                    self.utt_ready = True
            elif ftype == TYPE_EVENT and len(payload) >= 1:
                self._on_event(payload[0])

    def _on_event(self, ev: int) -> None:
        now = time.monotonic()
        print(f"[EVENT] 0x{ev:02X} {EVENT_NAMES.get(ev, 'UNKNOWN')}")
        if ev == 0x01:  # SPEECH_START
            self.lcd_lines = []
            self.utt_pcm.clear()
            self.utt_frames = self.utt_drops = 0
            self.last_aup_seq = None
            self.to0, self.crc0 = self.parser.timeouts, self.parser.crc_errors
            self.saw_speech_end = self.utt_ready = False
            self.t_speech_start = now
            self.send_text("Status: LISTEN", "Recording...")
            self.tel.send({"state": "LISTEN"})
        elif ev == 0x02:  # SPEECH_END
            self.lcd_lines = []
            self.saw_speech_end = True
            self.t_speech_end = now
            self.send_text("Status: THINK", "Translating...")
            self.tel.send({"state": "THINK"})
        elif ev == 0x04:  # PLAY_START
            if self.waiting_play_start and not self.latency_shown:
                e2e_ms = max(1, min(9999, int(round((now - self.t_voice_end) * 1000.0))))
                self.send_ctrl(CMD_SHOW_MS, e2e_ms)
                self.latency_shown = True
                self.waiting_play_start = False
                self.tel.send({"state": "SPEAK", "e2e_ms": e2e_ms})
                print(f"[LATENCY] Noi xong -> loa phat = {e2e_ms} ms (tinh ca thoi gian cho im)")
        elif ev == 0x05:  # PLAY_DONE
            self.waiting_play_start = False
            self.send_ctrl(CMD_SET_STATE, STATE_IDLE)
            self.tel.send({"state": "IDLE"})
        elif ev == 0x06:  # UNDERRUN
            print("[WARN] FPGA bao UNDERRUN trong luc phat loa!")

    def stream_tts_audio(self, pcm: bytes) -> None:
        offset = 0
        self.waiting_play_start = True
        self.latency_shown = False
        deadline = time.monotonic() + (len(pcm) / 32000.0) + 10.0
        while offset < len(pcm) and time.monotonic() < deadline:
            self.drain_uart()
            self.tick_lcd_scroll()
            chunk = pcm[offset : offset + self.chunk_sz]
            if self.credit.can_send(len(chunk)):
                self.ser.write(pack_frame(TYPE_AUDIO_DOWN, self._next_seq(), chunk))
                self.ser.flush()
                self.credit.mark_sent(len(chunk))
                offset += len(chunk)
            else:
                time.sleep(0.002)
        self.send_ctrl(CMD_PLAY_END, 0)
        # Doi PLAY_START / PLAY_DONE cap nhat
        wait_end = time.monotonic() + 4.0
        while self.waiting_play_start and time.monotonic() < wait_end:
            self.drain_uart()
            self.tick_lcd_scroll()
            time.sleep(0.005)

    def handle_utterance(self) -> None:
        pcm_in = bytes(self.utt_pcm)
        frames, drops = self.utt_frames, self.utt_drops
        d_to = self.parser.timeouts - self.to0
        d_crc = self.parser.crc_errors - self.crc0
        self.utt_pcm.clear()
        self.utt_frames = self.utt_drops = 0
        self.last_aup_seq = None
        self.to0, self.crc0 = self.parser.timeouts, self.parser.crc_errors
        self.saw_speech_end = self.utt_ready = False
        if len(pcm_in) < 6400:  # < 200 ms: bo qua tieng click / nhieu ngan
            print(f"[SKIP] Cau qua ngan ({len(pcm_in)} B, {frames} khung, drop={drops}, to={d_to}, crc={d_crc})")
            self.send_ctrl(CMD_SET_STATE, STATE_IDLE)
            self.send_text("VoiceBridge 2026", "Status: IDLE")
            self.tel.send({"state": "IDLE"})
            return

        self.utt_id += 1
        wav_out = (os.path.join(self.save_dir, f"utt_{self.utt_id:03d}.wav")
                   if self.save_dir else os.path.join(ROOT_DIR, "build", "last_utt.wav"))
        write_wav_int16(wav_out, pcm_in)
        peak_db, rms_db = calc_peak_rms_dbfs(pcm_in)
        self.tel.send({"peak_db": round(peak_db, 1), "rms_db": round(rms_db, 1)})
        print(f"[UTT #{self.utt_id}] {len(pcm_in)} B ({len(pcm_in)/32000.0:.2f} s) | "
              f"frames={frames} drop={drops} to={d_to} crc={d_crc} | "
              f"Peak={peak_db:.1f} RMS={rms_db:.1f} dBFS -> {wav_out}")
        self.t_voice_end = self.ai.tail.t_voice_end or self.t_speech_end
        t_http0 = time.perf_counter()
        try:
            fut, early = self.ai.finish(pcm_in)
            while not fut.done():
                self.drain_uart()
                time.sleep(0.002)
            data = fut.result()
        except Exception as exc:
            print(f"[ERROR] Loi goi server: {exc}")
            self.send_ctrl(CMD_SET_STATE, STATE_ERROR)
            self.send_text("Status: ERROR", "Check server.py")
            self.tel.send({"state": "ERROR"})
            time.sleep(1.5)
            self.send_ctrl(CMD_SET_STATE, STATE_IDLE)
            self.send_text("VoiceBridge 2026", "Status: IDLE")
            self.tel.send({"state": "IDLE"})
            return

        http_ms = (time.perf_counter() - t_http0) * 1000.0
        lang = str(data.get("lang") or "Tiếng Việt")
        vi_text = str(data.get("vi_raw") or data.get("vi_text", ""))
        en_text = str(data.get("en_text", ""))
        tts_pcm = base64.b64decode(data["pcm_b64"])
        print(f"  [{lang}] '{vi_text}' -> '{en_text}' | cho them={http_ms:.0f} ms "
              f"{'GUI SOM' if early else 'gui thuong'}, {self.ai.calls} lan goi "
              f"(STT={data.get('stt_ms')} MT={data.get('mt_ms')} TTS={data.get('tts_ms')} ms)")

        if en_text == "(no speech)":
            self.send_ctrl(CMD_SET_STATE, STATE_IDLE)
            self.send_text("VoiceBridge 2026", "Status: IDLE")
            self.tel.send({"state": "IDLE"})
            return

        self.start_lcd_scroll(str(data.get("lcd_text") or en_text))
        self.tel.send({"state": "SPEAK", "utterance": {
            "lang": lang, "vi_raw": vi_text, "en_text": en_text, "dur_s": len(pcm_in) / 32000.0,
            **{k: float(data.get(k, 0.0)) for k in ("stt_ms", "tts_ms", "total_ms")}}})
        if tts_pcm:
            self.stream_tts_audio(tts_pcm)
        else:
            print("[WARN] Khong co tieng de phat, chi hien chu tren LCD.")
            self._on_event(0x05)  # Ve IDLE nhu khi phat xong

    def run_forever(self) -> None:
        self.send_ctrl(CMD_LCD_CLEAR, 0)
        time.sleep(0.05)
        self.send_text("VoiceBridge 2026", "Status: IDLE")
        self.send_ctrl(CMD_BEEP, 80)
        print("Bridge da san sang! Gat SW[15:12] = 0000 (Mode 0) va noi vao mic (hoac SW[4]=1 + BTNC).")
        while True:
            self.drain_uart()
            self.tick_lcd_scroll()
            if self.utt_ready:
                self.handle_utterance()
            elif self.saw_speech_end and (time.monotonic() - self.t_speech_end) > 0.25:
                # Phong truong hop roi khung co bit2 cuoi
                self.handle_utterance()
            else:
                time.sleep(0.002)


def build_argparser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(description="Cau noi UART <-> FastAPI cho VoiceBridge Mode 0")
    p.add_argument("--port", required=True, help="Cong COM tren Windows (vd: COM16)")
    p.add_argument("--baud", type=int, default=2000000, help="Toc do baud (mac dinh 2000000)")
    p.add_argument("--server", default="http://127.0.0.1:8000", help="URL FastAPI server")
    p.add_argument("--chunk", type=int, default=512, help="Kich thuoc chunk AUDIO_DOWN (mac dinh 512 B)")
    p.add_argument("--save-dir", default=None, help="Thu muc luu file WAV tung cau (tuy chon)")
    p.add_argument("--no-early", action="store_true", help="Tat gui dich som (chay nhu ban cu)")
    return p


def main() -> int:
    args = build_argparser().parse_args()
    with open_serial(args.port, args.baud, timeout=0.02) as ser:
        bridge = VoiceBridgeHost(ser, args.server, args.chunk, args.save_dir, not args.no_early)
        try:
            bridge.run_forever()
        except KeyboardInterrupt:
            print("\nDa dung uart_bridge.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
