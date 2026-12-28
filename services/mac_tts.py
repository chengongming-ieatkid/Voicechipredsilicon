"""TTS tieng Anh tren macOS bang lenh `say` co san (thay SAPI5 cua Windows).

Doi giong: dat bien MAC_TTS_VOICE trong .env (xem danh sach: say -v '?').
"""
from __future__ import annotations

import os, subprocess


class MacSayTTS:
    """Cung giao dien synth_wav/close voi _WarmSapiTTS trong real_ai.py."""

    def synth_wav(self, text: str, wav_path: str) -> None:
        voice = os.getenv("MAC_TTS_VOICE", "Samantha").strip()
        # Dua van ban qua stdin de cau bat dau bang '-' khong bi hieu la tham so.
        proc = subprocess.run(
            ["say", "-v", voice, "-o", wav_path, "--file-format=WAVE",
             "--data-format=LEI16@16000", "-f", "-"],
            input=text, text=True, encoding="utf-8", capture_output=True, timeout=20,
        )
        if proc.returncode != 0 or not os.path.exists(wav_path):
            raise RuntimeError(f"Lenh say loi: {proc.stderr.strip()}")

    def close(self) -> None:
        pass
