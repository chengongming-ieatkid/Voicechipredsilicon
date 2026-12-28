"""Chuan bi chu cho LCD1602 (chi hien ASCII, 2 dong x 16 ky tu)."""
from __future__ import annotations

import textwrap


def format_lcd_payload(line1: str, line2: str) -> bytes:
    """Chuan hoa 2 dong ASCII 16 ky tu (tong 32 byte) cho khung TEXT."""
    b1 = line1.encode("ascii", errors="replace")[:16].ljust(16, b" ")
    b2 = line2.encode("ascii", errors="replace")[:16].ljust(16, b" ")
    return b1 + b2


def wrap_lcd_lines(text: str, width: int = 16) -> list[str]:
    """Ngat chuoi ASCII thanh danh sach cac dong <= 16 ky tu cho LCD1602."""
    clean = " ".join(text.encode("ascii", errors="replace").decode("ascii").split())
    return textwrap.wrap(clean, width=width, break_long_words=True, break_on_hyphens=False) or [""]
