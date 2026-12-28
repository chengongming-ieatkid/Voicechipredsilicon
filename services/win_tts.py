"""Giong doc Windows: SAPI5 cho tieng Anh, WinRT (giong "An") cho tieng Viet.

Giong tieng Viet cua Windows khong hien trong SAPI5 nen phai goi Windows.Media.SpeechSynthesis.
Cai giong: Settings > Time & language > Speech > Add voices > Vietnamese.
"""
from __future__ import annotations

import atexit, json, subprocess, threading
from typing import Optional

_WORKER_SCRIPT = r"""
Add-Type -AssemblyName System.Speech
$s = New-Object System.Speech.Synthesis.SpeechSynthesizer
$en = $s.GetInstalledVoices() | Where-Object { $_.VoiceInfo.Culture.Name -like 'en-*' } | Select-Object -First 1
if ($en) { $s.SelectVoice($en.VoiceInfo.Name) }
$s.Rate = 0
$fmt = New-Object System.Speech.AudioFormat.SpeechAudioFormatInfo(
    16000,
    [System.Speech.AudioFormat.AudioBitsPerSample]::Sixteen,
    [System.Speech.AudioFormat.AudioChannel]::Mono
)
$script:w = $null
function Get-ViSynth {
    if ($script:w) { return $script:w }
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    $t = [Windows.Media.SpeechSynthesis.SpeechSynthesizer, Windows.Media.SpeechSynthesis, ContentType=WindowsRuntime]
    $st = [Windows.Media.SpeechSynthesis.SpeechSynthesisStream, Windows.Media.SpeechSynthesis, ContentType=WindowsRuntime]
    $v = $t::AllVoices | Where-Object { $_.Language -like 'vi*' } | Select-Object -First 1
    if (-not $v) { throw 'NO_VI_VOICE' }
    $m = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
        $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and
        $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } | Select-Object -First 1
    $script:asTask = $m.MakeGenericMethod($st)
    $o = $t::new()
    $o.Voice = $v
    $script:w = $o
    return $o
}
function Save-Vi([string]$text, [string]$path) {
    $o = Get-ViSynth
    $task = $script:asTask.Invoke($null, @($o.SynthesizeTextToStreamAsync($text)))
    $stream = $task.GetAwaiter().GetResult()
    $src = [System.IO.WindowsRuntimeStreamExtensions]::AsStreamForRead($stream)
    $dst = [System.IO.File]::Create($path)
    try { $src.CopyTo($dst) } finally { $dst.Dispose(); $src.Dispose() }
}
[Console]::Out.WriteLine("READY")
[Console]::Out.Flush()
while ($true) {
    $line = [Console]::In.ReadLine()
    if ($null -eq $line -or $line -eq "__EXIT__") { break }
    try {
        $req = $line | ConvertFrom-Json
        if ($req.lang -eq 'vi') {
            Save-Vi ([string]$req.text) ([string]$req.wav)
        } else {
            $s.SetOutputToWaveFile($req.wav, $fmt)
            $s.Speak([string]$req.text)
            $s.SetOutputToNull()
        }
        [Console]::Out.WriteLine("OK")
    } catch {
        [Console]::Out.WriteLine("ERR:" + ($_.Exception.Message -replace '\s+', ' '))
    }
    [Console]::Out.Flush()
}
$s.Dispose()
"""


class WarmWindowsTTS:
    """Giu 1 tien trinh PowerShell chay nong de tranh tre khoi dong .NET."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._proc: Optional[subprocess.Popen] = None
        atexit.register(self.close)

    def _ensure_started(self) -> None:
        if self._proc is not None and self._proc.poll() is None:
            return
        self._proc = subprocess.Popen(
            ["powershell", "-NoProfile", "-Command", _WORKER_SCRIPT],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True, encoding="utf-8", bufsize=1,
        )
        assert self._proc.stdout is not None
        ready = self._proc.stdout.readline().strip()
        if ready != "READY":
            err = self._proc.stderr.read() if self._proc.stderr else ""
            self.close()
            raise RuntimeError(f"Khong khoi dong duoc giong doc Windows: {ready} {err}")

    def synth_wav(self, text: str, wav_path: str, lang: str = "en") -> None:
        with self._lock:
            self._ensure_started()
            assert self._proc is not None and self._proc.stdin and self._proc.stdout
            # ensure_ascii: chu co dau di qua ong lenh duoi dang \uXXXX, khong phu thuoc bang ma
            req = json.dumps({"text": text, "wav": wav_path, "lang": lang}, ensure_ascii=True)
            self._proc.stdin.write(req + "\n")
            self._proc.stdin.flush()
            reply = self._proc.stdout.readline().strip()
            if reply == "OK":
                return
            if "NO_VI_VOICE" in reply:  # Tien trinh van tot, chi thieu giong
                raise RuntimeError("May chua cai giong tieng Viet: Settings > Time & language > "
                                   "Speech > Add voices > Vietnamese, roi chay lai server.py")
            self.close()
            raise RuntimeError(f"Giong doc Windows loi: {reply}")

    def close(self) -> None:
        if self._proc is not None:
            try:
                if self._proc.stdin and self._proc.poll() is None:
                    self._proc.stdin.write("__EXIT__\n")
                    self._proc.stdin.flush()
                self._proc.wait(timeout=2)
            except Exception:
                self._proc.kill()
            self._proc = None
