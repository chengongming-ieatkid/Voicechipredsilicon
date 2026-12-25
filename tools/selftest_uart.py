#!/usr/bin/env python3
"""Cong cu tu kiem tra UART cho VoiceBridge Chip Challenge 2026 (Goi A)."""
from __future__ import annotations

import argparse, os, struct, sys, threading, time
from typing import List, Optional, Tuple

try:
    import serial
except ImportError:
    serial = None  # Cho phep import unit test parser/CRC khi chua cai pyserial

SYNC1, SYNC2, MAX_PAYLOAD = 0xA5, 0x5A, 1024
TYPE_TEXT, TYPE_CTRL, TYPE_STATUS, TYPE_PING, TYPE_PONG = 0x03, 0x04, 0x05, 0x7E, 0x7F
CMD_SET_STATE, CMD_SHOW_MS, CMD_LCD_CLEAR = 0x01, 0x03, 0x04


def crc8_calc(data: bytes) -> int:
    """Tinh CRC-8/SMBUS (da thuc 0x07, khoi tao 0x00, MSB truoc)."""
    crc = 0x00
    for byte in data:
        crc ^= byte
        for _ in range(8):
            crc = (((crc << 1) ^ 0x07) if (crc & 0x80) else (crc << 1)) & 0xFF
    return crc


def pack_frame(ftype: int, seq: int, payload: bytes = b"", bad_crc: bool = False) -> bytes:
    """Dong goi khung A5 5A | TYPE | SEQ | LEN_H | LEN_L | PAYLOAD | CRC8."""
    if len(payload) > MAX_PAYLOAD:
        raise ValueError(f"Payload vuot qua {MAX_PAYLOAD} byte: {len(payload)}")
    body = struct.pack(">BBH", ftype & 0xFF, seq & 0xFF, len(payload)) + payload
    crc = crc8_calc(body) ^ (0xFF if bad_crc else 0x00)
    return bytes((SYNC1, SYNC2)) + body + bytes((crc,))


class FrameParser:
    """Parser khung theo do dai, tu dong bo lai tu A5 va timeout 5 ms."""

    def __init__(self, timeout_s: float = 0.005) -> None:
        self.timeout_s = timeout_s
        self.state = "SYNC1"
        self.ftype = self.seq = self.len_h = self.length = 0
        self.payload = bytearray()
        self.last_rx_time = 0.0
        self.crc_errors = self.len_errors = self.timeouts = 0

    def reset(self) -> None:
        self.state = "SYNC1"
        self.payload.clear()

    def feed(self, data: bytes, now: Optional[float] = None) -> List[Tuple[int, int, bytes]]:
        ts = time.monotonic() if now is None else now
        frames: List[Tuple[int, int, bytes]] = []
        if self.state != "SYNC1" and (ts - self.last_rx_time) > self.timeout_s:
            self.timeouts += 1
            self.reset()
        for b in data:
            self.last_rx_time = ts
            if self.state == "SYNC1":
                if b == SYNC1:
                    self.state = "SYNC2"
            elif self.state == "SYNC2":
                if b == SYNC2:
                    self.state = "TYPE"
                elif b != SYNC1:
                    self.state = "SYNC1"
            elif self.state == "TYPE":
                self.ftype, self.state = b, "SEQ"
            elif self.state == "SEQ":
                self.seq, self.state = b, "LEN_H"
            elif self.state == "LEN_H":
                self.len_h, self.state = b, "LEN_L"
            elif self.state == "LEN_L":
                full_len = (self.len_h << 8) | b
                if full_len > MAX_PAYLOAD:
                    self.len_errors += 1
                    self.state = "SYNC2" if b == SYNC1 else "SYNC1"
                elif full_len == 0:
                    self.length = 0
                    self.payload.clear()
                    self.state = "CRC"
                else:
                    self.length = full_len
                    self.payload.clear()
                    self.state = "PAYLOAD"
            elif self.state == "PAYLOAD":
                self.payload.append(b)
                if len(self.payload) >= self.length:
                    self.state = "CRC"
            elif self.state == "CRC":
                body = struct.pack(">BBH", self.ftype, self.seq, self.length) + bytes(self.payload)
                if crc8_calc(body) == b:
                    frames.append((self.ftype, self.seq, bytes(self.payload)))
                    self.state = "SYNC1"
                else:
                    self.crc_errors += 1
                    self.state = "SYNC2" if b == SYNC1 else "SYNC1"
        return frames


def parse_status(payload: bytes) -> Optional[dict]:
    """Giai ma payload STATUS (9 byte)."""
    if len(payload) < 9:
        return None
    state, flags, fifo_free, sw, crc_err, ovf, und = struct.unpack(">BBHHBBB", payload[:9])
    return {"state": state, "flags": flags, "fifo_free": fifo_free, "sw": sw,
            "crc_err": crc_err, "overflow": ovf, "underrun": und}


def open_serial(port: str, baud: int, timeout: float = 0.05):
    if serial is None:
        raise RuntimeError("Chua cai pyserial. Chay: pip install pyserial")
    ser = serial.Serial(port=port, baudrate=baud, bytesize=8, parity="N", stopbits=1, timeout=timeout)
    if hasattr(ser, "set_buffer_size"):
        ser.set_buffer_size(rx_size=65536, tx_size=65536)
    ser.reset_input_buffer()
    ser.reset_output_buffer()
    return ser


def wait_for_frame(ser, parser: FrameParser, want_type: int, timeout_s: float = 1.0,
                   want_seq: Optional[int] = None) -> Optional[Tuple[int, int, bytes]]:
    deadline = time.monotonic() + timeout_s
    while time.monotonic() < deadline:
        chunk = ser.read(max(1, ser.in_waiting or 1))
        if not chunk:
            continue
        for ftype, seq, payload in parser.feed(chunk):
            if ftype == want_type and (want_seq is None or seq == want_seq):
                return ftype, seq, payload
    return None


def cmd_ping(args: argparse.Namespace) -> int:
    sizes, parser, rtts = [0, 16, 256, 1024], FrameParser(), []
    with open_serial(args.port, args.baud) as ser:
        for i in range(args.count):
            seq, plen = i & 0xFF, sizes[i % len(sizes)]
            payload = os.urandom(plen)
            t0 = time.perf_counter()
            ser.write(pack_frame(TYPE_PING, seq, payload))
            ser.flush()
            resp = wait_for_frame(ser, parser, TYPE_PONG, timeout_s=1.0, want_seq=seq)
            rtt_ms = (time.perf_counter() - t0) * 1000.0
            if resp is None or resp[2] != payload:
                print(f"[FAIL] PING #{i} (len={plen}, seq={seq}): khong nhan PONG khop")
                return 1
            rtts.append(rtt_ms)
            print(f"[OK]   PING #{i:02d} len={plen:4d} B  RTT={rtt_ms:.2f} ms")
    print(f"PASS: {len(rtts)}/{args.count} PONG khop (avg={sum(rtts)/len(rtts):.2f} ms, max={max(rtts):.2f} ms)")
    return 0


def cmd_echo(args: argparse.Namespace) -> int:
    total, chunk_sz = args.size, args.chunk
    tx_data, rx_buf, read_err, stop_rx = os.urandom(total), bytearray(), [], threading.Event()
    with open_serial(args.port, args.baud, timeout=0.05) as ser:
        def reader() -> None:
            try:
                while len(rx_buf) < total and not stop_rx.is_set():
                    data = ser.read(min(chunk_sz, total - len(rx_buf)))
                    if data:
                        rx_buf.extend(data)
            except Exception as exc:
                read_err.append(str(exc))

        t_rx = threading.Thread(target=reader, daemon=True)
        t0 = time.perf_counter()
        t_rx.start()
        for off in range(0, total, chunk_sz):
            ser.write(tx_data[off : off + chunk_sz])
        ser.flush()
        deadline = t0 + max(15.0, (total * 12.0) / max(1, args.baud) + 10.0)
        while len(rx_buf) < total and time.perf_counter() < deadline:
            time.sleep(0.02)
        stop_rx.set()
        t_rx.join(timeout=1.0)
        elapsed = time.perf_counter() - t0
    if read_err:
        print(f"[FAIL] Loi doc COM: {read_err[0]}")
        return 1
    if len(rx_buf) != total:
        print(f"[FAIL] Thieu byte: nhan {len(rx_buf)}/{total} B")
        return 1
    if bytes(rx_buf) != tx_data:
        for idx in range(total):
            if rx_buf[idx] != tx_data[idx]:
                print(f"[FAIL] Sai byte tai {idx}: tx=0x{tx_data[idx]:02X} rx=0x{rx_buf[idx]:02X}")
                break
        return 1
    print(f"PASS: Echo {total} B khop 100% trong {elapsed:.2f} s ({(total/1024.0)/max(1e-6,elapsed):.1f} KB/s)")
    return 0


def cmd_crc(args: argparse.Namespace) -> int:
    parser = FrameParser()
    with open_serial(args.port, args.baud) as ser:
        st_b = wait_for_frame(ser, parser, TYPE_STATUS, timeout_s=1.0)
        if st_b is None:
            print("[FAIL] Khong nhan STATUS truoc khi thu (kiem tra SW[15:12] != 1)")
            return 1
        sb = parse_status(st_b[2])
        assert sb is not None
        print(f"STATUS truoc: crc_err={sb['crc_err']} sw=0x{sb['sw']:04X}")
        for i in range(args.count):
            ser.write(b"\x11\xA5\x00" + pack_frame(TYPE_PING, i & 0xFF, os.urandom(12), bad_crc=True))
            ser.flush()
            time.sleep(0.01)
        ser.write(pack_frame(TYPE_PING, 0xAA, b"RECOVER"))
        ser.flush()
        pong = wait_for_frame(ser, parser, TYPE_PONG, timeout_s=1.0, want_seq=0xAA)
        if pong is None or pong[2] != b"RECOVER":
            print("[FAIL] FPGA khong phuc hoi PING/PONG sau khung sai CRC")
            return 1
        time.sleep(0.05)
        st_a = wait_for_frame(ser, parser, TYPE_STATUS, timeout_s=1.0)
        if st_a is None:
            print("[FAIL] Khong nhan STATUS sau khi thu")
            return 1
        sa = parse_status(st_a[2])
        assert sa is not None
        delta = (sa["crc_err"] - sb["crc_err"]) & 0xFF
        print(f"STATUS sau  : crc_err={sa['crc_err']} (tang +{delta})")
        if delta < args.count and sa["crc_err"] != 255:
            print(f"[FAIL] Ky vong crc_err tang >= {args.count}, thuc te +{delta}")
            return 1
    print(f"PASS: Bo dem CRC tang +{delta} va link phuc hoi PING/PONG thanh cong")
    return 0


def cmd_text(args: argparse.Namespace) -> int:
    parser = FrameParser()
    with open_serial(args.port, args.baud) as ser:
        if args.clear:
            ser.write(pack_frame(TYPE_CTRL, 0x01, struct.pack(">BH", CMD_LCD_CLEAR, 0)))
            ser.flush()
            time.sleep(0.05)
        line1 = args.line1.encode("ascii", errors="replace")[:16].ljust(16, b" ")
        line2 = args.line2.encode("ascii", errors="replace")[:16].ljust(16, b" ")
        ser.write(pack_frame(TYPE_TEXT, 0x02, line1 + line2))
        if args.show_ms is not None:
            ser.write(pack_frame(TYPE_CTRL, 0x03, struct.pack(">BH", CMD_SHOW_MS, args.show_ms & 0xFFFF)))
        ser.write(pack_frame(TYPE_PING, 0x55, b"LCD"))
        ser.flush()
        if wait_for_frame(ser, parser, TYPE_PONG, timeout_s=1.0, want_seq=0x55) is None:
            print("[FAIL] Khong nhan PONG xac nhan sau khi gui TEXT")
            return 1
    print(f"PASS: Da gui LCD: '{line1.decode()}' | '{line2.decode()}'")
    return 0


def build_argparser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(description="Selftest UART/Frame/LCD cho VoiceBridge Goi A")
    p.add_argument("--port", required=True, help="Cong COM tren Windows (vd: COM5)")
    p.add_argument("--baud", type=int, default=2000000, help="Toc do baud (mac dinh 2000000)")
    sub = p.add_subparsers(dest="cmd", required=True)
    sp_ping = sub.add_parser("ping", help="Kiem tra PING/PONG nhieu kich thuoc")
    sp_ping.add_argument("--count", type=int, default=10, help="So lan PING")
    sp_echo = sub.add_parser("echo", help="Mode 1: gui 1 MB ngau nhien va so sanh")
    sp_echo.add_argument("--size", type=int, default=1048576, help="Tong so byte")
    sp_echo.add_argument("--chunk", type=int, default=32768, help="Kich thuoc moi lan ghi")
    sp_crc = sub.add_parser("crc", help="Gui khung sai CRC8 de kiem tra bo dem loi")
    sp_crc.add_argument("--count", type=int, default=5, help="So khung sai CRC")
    sp_txt = sub.add_parser("text", help="Mode 6: gui 32 ky tu ASCII len LCD1602")
    sp_txt.add_argument("--line1", default="Hello Basys 3!", help="Dong 1 (toi da 16 ky tu)")
    sp_txt.add_argument("--line2", default="VoiceBridge OK", help="Dong 2 (toi da 16 ky tu)")
    sp_txt.add_argument("--clear", action="store_true", help="Gui CTRL LCD_CLEAR truoc")
    sp_txt.add_argument("--show-ms", type=int, default=None, help="Gui CTRL SHOW_MS (0..9999)")
    return p


def main() -> int:
    args = build_argparser().parse_args()
    return {"ping": cmd_ping, "echo": cmd_echo, "crc": cmd_crc, "text": cmd_text}[args.cmd](args)


if __name__ == "__main__":
    sys.exit(main())
