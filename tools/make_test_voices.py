#!/usr/bin/env python3
"""Tao bo WAV tieng Viet cho tools/bench_models.py bang lenh `say` (chi chay tren macOS).

Mo phong doan tieng FPGA gui len: 0,3 s pre-roll + cau noi + 0,7 s im, on nen nhe.
"""
import json, os, subprocess, sys, tempfile, warnings

import numpy as np
from scipy.io import wavfile

ROOT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT_DIR, "tools"))
from record_wav import write_wav_int16

VOICE_DIR = os.path.join(ROOT_DIR, "tests", "voices")
warnings.filterwarnings("ignore", category=wavfile.WavFileWarning)
SR = 16000

with open(os.path.join(VOICE_DIR, "cases.json"), encoding="utf-8") as fh:
    cases = json.load(fh)
rng = np.random.default_rng(2026)
for c in cases:
    with tempfile.TemporaryDirectory() as td:
        tmp = os.path.join(td, "v.wav")
        subprocess.run(["say", "-v", "Linh", "-o", tmp, "--file-format=WAVE",
                        f"--data-format=LEI16@{SR}", c["vi"]], check=True)
        _, x = wavfile.read(tmp)
    x = x.astype(np.float64)
    if x.size == 0 or np.max(np.abs(x)) < 100:
        sys.exit(f"Giong Linh khong ra tieng: {c['vi']}")
    loud = np.flatnonzero(np.abs(x) > 0.01 * np.max(np.abs(x)))
    x = x[loud[0]:loud[-1] + 1] * (6000.0 / np.max(np.abs(x)))
    x = np.concatenate([np.zeros(int(0.3 * SR)), x, np.zeros(int(0.7 * SR))])
    x += rng.normal(0, 20, x.size)
    write_wav_int16(os.path.join(VOICE_DIR, c["wav"]), x.astype("<i2").tobytes())
    print(f"{c['wav']}: {x.size / SR:.2f} s")
