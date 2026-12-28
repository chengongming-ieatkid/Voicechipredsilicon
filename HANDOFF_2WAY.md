# HANDOFF — Tính năng Dịch 2 chiều Tự động (Việt ↔ Anh)

> Cập nhật: `2026-12-28` | Base commit: `6ef1710` (`main` — FPGA V3 `bitstream/voicebridge_test_v3.bit`, 6/6 RTL testbench `xsim` PASS)
> Trạng thái: **Đã triển khai & kiểm chứng trực tiếp cả 2 chiều `VI → EN` và `EN → VI` trên PC Backend — 0 thay đổi RTL/FPGA.**

---

## 1. Mục tiêu & Quyết định thiết kế (Design Decisions)

1. **Zero FPGA changes:** Tương thích 100% với bitstream V3 (`adaptive_vad`, chờ im `800 ms`, `guard_cnt` `300 ms`, PTT `SW4+BTNC`) và cơ chế dịch sớm (`services/early_translate.py`). Không build lại hay sửa file Verilog nào.
2. **Single-pass AI (0 ms overhead cho chiều Việt → Anh):** Nhận diện ngôn ngữ (auto-detect) + STT + dịch thực hiện trong **1 lượt gọi Gemini duy nhất** (`GEMINI_MODEL=gemini-2.5-flash` → Google alias sang `gemini-3.5-flash-lite`, `thinkingBudget: 0`). Chiều `VI → EN` vẫn đọc bằng Windows SAPI5 giữ nóng (`10–20 ms`).
3. **Tách riêng text Dashboard vs LCD1602:**
   - `en_text`: Giữ **tiếng Việt có dấu đầy đủ** khi dịch chiều `EN → VI` để Dashboard (`static/dashboard.html`) hiển thị đẹp.
   - `lcd_text`: Bản **ASCII bỏ dấu sạch** (`strip_vn_accents`) gửi xuống LCD1602 qua `uart_bridge.py` để tránh lỗi hiển thị `???`.
4. **Tương thích ngược & giới hạn `< 300` dòng/file:**
   - Giữ nguyên chữ ký trả về 3-tuple `(src, dst, lang)` của `_parse_json_reply` (ưu tiên `source_text`/`translated_text`, fallback sang `vi`/`en`) để `tools/bench_models.py` chạy không lỗi.
   - Tách riêng TTS tiếng Việt sang `services/vi_tts.py` (`77` dòng), giữ `services/real_ai.py` (`298` dòng) và `uart_bridge.py` (`299` dòng) đều `< 300` dòng.

---

## 2. Kiến trúc luồng xử lý & Danh sách file thay đổi

```mermaid
flowchart LR
    MIC["Mic PCM 16 kHz (UART / EarlyTranslator)"] --> NORM["normalize_mic_pcm()"]
    NORM --> GEM["gemini_stt_translate() (1 request, thinkingBudget=0)"]
    GEM --> JSON["JSON: source_text, translated_text, lang, target_lang"]
    JSON --> BR{"to_vi ?"}
    BR -- "False (VI → EN)" --> SAPI["_WarmSapiTTS (en-US, ~10-20 ms)"]
    BR -- "True (EN/Khác → VI)" --> VTTS["tts_vi_pcm() (Google TTS + PyAV, ~145-970 ms)"]
    SAPI --> RESP["POST /translate JSON response"]
    VTTS --> RESP
    RESP --> DASH["Dashboard: en_text (có dấu)"]
    RESP --> LCD["LCD1602: lcd_text (ASCII)"]
    RESP --> SPK["Loa MAX98357A: pcm_b64 (16 kHz int16)"]
```

| File | Trạng thái | Số dòng | Vai trò & Thay đổi chính |
| :--- | :---: | :---: | :--- |
| `services/vi_tts.py` | **Mới** | `77` | `_split_chunks` (tách `≤ 180` ký tự), `_fetch_mp3` (`requests.Session()` keep-alive tới `translate.google.com/translate_tts?tl=vi&client=tw-ob`), `_decode_mp3_to_pcm16` (`av.AudioResampler` → `s16`, mono, `16 kHz`), `tts_vi_pcm` (chuẩn hóa 75% peak, fallback im lặng an toàn nếu rớt mạng). |
| `services/real_ai.py` | Sửa | `298` | `_PROMPT` dùng khóa trung lập `source_text`/`translated_text`/`lang`/`target_lang` + 2 ví dụ mẫu; `_parse_json_reply` ưu tiên `source_text`/`translated_text` (fallback `vi`/`en`) và chuẩn hóa `lang` theo `target_lang`; `process_utterance_real` rẽ nhánh TTS theo `to_vi`, trả thêm `target_lang`, `lcd_text`, `mode: "gemini+tts2way"`. |
| `uart_bridge.py` | Sửa | `299` | Gửi `str(data.get("lcd_text") or en_text)` cho `start_lcd_scroll(...)` và đổi log `-> EN:` thành `->` cho trung lập 2 chiều. |
| `requirements.txt` | Sửa | `7` | Thêm `av` (PyAV — tích hợp sẵn codec FFmpeg dạng binary wheel, không cần cài `ffmpeg.exe`). |

*(Tổng `git diff --stat`: 3 file sửa `+57 / -57` dòng + 1 file mới `services/vi_tts.py` `77` dòng.)*

---

## 3. Hợp đồng dữ liệu (Data Contracts)

### 3.1. JSON nội bộ từ Gemini (`_PROMPT`)
```json
{
  "source_text": "câu nói gốc (verbatim)",
  "translated_text": "bản dịch sang ngôn ngữ còn lại",
  "lang": "Tiếng Việt (Bắc) → Anh | Tiếng Anh → Việt | ...",
  "target_lang": "en | vi"
}
```
Khi im lặng / chỉ ồn nền / không nghe rõ:
```json
{"source_text": "", "translated_text": "", "lang": "", "target_lang": "en"}
```

### 3.2. JSON response của `POST /translate`
```json
{
  "mode": "gemini+tts2way",
  "lang": "Tiếng Anh → Việt",
  "target_lang": "vi",
  "vi_raw": "Hello, how are you?",
  "vi_text": "Hello, how are you?",
  "en_text": "Xin chào, bạn khỏe không?",
  "lcd_text": "Xin chao, ban khoe khong?",
  "sample_rate": 16000,
  "pcm_bytes": 79104,
  "pcm_b64": "<base64 PCM 16-bit mono LE>",
  "stt_ms": 1936.1,
  "mt_ms": 0.0,
  "tts_ms": 162.2,
  "total_ms": 2098.3
}
```
- Các trường cũ (`lang`, `vi_raw`, `vi_text`, `en_text`, `sample_rate`, `pcm_bytes`, `pcm_b64`, `stt_ms`, `mt_ms`, `tts_ms`, `total_ms`) giữ nguyên tên để không phá `services/dashboard_state.py`, `static/dashboard.html` và `uart_bridge.py`.
- Hai trường bổ sung mới: **`target_lang`** (`"en"` | `"vi"`) và **`lcd_text`** (ASCII sạch).

---

## 4. Sự cố thực tế đã gặp, nguyên nhân gốc & cách khắc phục (Post-mortem)

### Sự cố 1: Máy Windows thiếu giọng tiếng Việt & `edge-tts` lỗi WebSocket `1006`
- **Kiểm tra thực tế trên máy:** SAPI5/OneCore chỉ có `en-US` / `en-AU` (`David`, `Zira`, `Mark`, `Catherine`, `James`) và `zh-TW` (`Hanhan`, `Yating`, `Zhiwei`) — **không có `vi-VN`**. Máy cũng chưa cài `ffmpeg.exe` và `piper`, chỉ có sẵn `onnxruntime`.
- **Thử nghiệm đầu (`edge-tts` + `vi-VN-HoaiMyNeural`):** gặp lỗi `edge_tts.exceptions.ConnectionClosedBeforeAudio` (close code `1006`, received `turn.start, response`).
- **Khắc phục:** Gỡ `edge-tts` khỏi `requirements.txt`, chuyển sang **Google Translate TTS** (`https://translate.google.com/translate_tts`, `tl=vi`, `client=tw-ob`) qua `requests.Session()` keep-alive + giải mã MP3 → PCM 16 kHz in-memory bằng `av` (PyAV). Ổn định, không cần API key, chỉ `~145–165 ms` sau khi kết nối ấm.

### Sự cố 2: Nói tiếng Anh → phát giọng tiếng Việt nhưng nội dung vẫn là tiếng Anh
- **Triệu chứng:** Nghe giọng Việt đọc tiếng Anh.
- **Nguyên nhân gốc** (đã kiểm chứng raw JSON từ Gemini): Đặt tên khóa JSON cứng là `"vi"` và `"en"` khiến `gemini-3.5-flash-lite` (khi `thinkingBudget=0`) bị xung đột ngữ nghĩa:
  - `build/last_utt.wav` → `{"vi": "What the fuck are you doing, bro?", "en": "What the fuck are you doing, bro?", "lang": "Tiếng Anh → Việt", "target_lang": "vi"}`
  - `"Hello, how are you?"` → `{"vi": "Xin chào, bạn thế nào?", "en": "Hello, how are you?", "lang": "Tiếng Anh → Việt", "target_lang": "vi"}`
  - `"Thank you very much"` → `{"vi": "Cảm ơn bạn rất nhiều.", "en": "Thank you very much.", "lang": "Tiếng Anh → Việt", "target_lang": "vi"}`
  - Vì code đọc `obj["en"]` rồi đẩy vào `tts_vi_pcm` khi `lang` chứa `"→ Việt"`, nên TTS tiếng Việt đã đọc thẳng câu tiếng Anh.
- **Khắc phục:** Đổi sang khóa JSON trung lập **`"source_text"`** và **`"translated_text"`** kèm 2 ví dụ mẫu (`VI → EN` và `EN → VI`) trong `_PROMPT`, và đối chiếu thêm `"target_lang"` trong `_parse_json_reply`.

### Benchmark chọn model AI (`build/bench/bench_20261228_122909.md`, 2 vòng)

| Model gọi | Thinking | Model trả lời thực tế | Giữa (s) | Chậm nhất (s) | Ước tính tới loa (s) | Dịch đúng | Bỏ qua ồn | Lỗi |
| :--- | :--- | :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| `gemini-3.1-flash-lite` | `budget=0` | `gemini-3.1-flash-lite` | 1.86 | 3.28 | 2.68 | 14/16 | **0/2** | 2 |
| **`gemini-2.5-flash`** | **`budget=0`** | **`gemini-3.5-flash-lite`** | **2.29** | **4.01** | **3.11** | **16/16** | **2/2** | **0** |
| `gemini-3.5-flash-lite` | `minimal` | `gemini-3.5-flash-lite` | 2.37 | 3.94 | 3.19 | 16/16 | 2/2 | 0 |
| `gemini-3.5-flash` | `budget=0` | `gemini-3.6-flash` | 15.69 | 18.57 | 16.51 | 3/16 | 0/2 | 15 |
| `gemini-3.6-flash` | `budget=0` | `gemini-3.6-flash` | 18.22 | 18.78 | 19.04 | 2/16 | 0/2 | 16 |
| `gemini-3.7-flash` | — | *(Bỏ: `ReadTimeout`)* | — | — | — | — | — | — |
| `gemini-3.8-flash` | — | *(Bỏ: `HTTP 503`)* | — | — | — | — | — | — |

→ Chốt giữ `GEMINI_MODEL=gemini-2.5-flash` (không bị fail-retry: Google alias trực tiếp sang `gemini-3.5-flash-lite` trong 1 request, tương thích sẵn `thinkingBudget: 0`).

---

## 5. Kết quả kiểm chứng thực tế (Verified Evidence)

- **Compile & giới hạn dòng:** `python -m py_compile` PASS; `services/real_ai.py` = `298` dòng, `services/vi_tts.py` = `77` dòng, `uart_bridge.py` = `299` dòng, `server.py` = `144` dòng.
- **RTL testbench (Vivado `xsim`):** 6/6 PASS (`tb_adaptive_vad`, `tb_uart`, `tb_frame`, `tb_i2s_rx`, `tb_pcm_fifo`, `tb_vad_ring`).
- **Test trực tiếp `process_utterance_real` (cả 2 chiều, sau khi sửa khóa JSON trung lập):**

| Đầu vào | `lang` | `target_lang` | `vi_raw` (gốc) | `en_text` (bản dịch) | `lcd_text` (ASCII) | `stt_ms` | `tts_ms` | `total_ms` | `pcm_bytes` |
| :--- | :--- | :---: | :--- | :--- | :--- | :---: | :---: | :---: | :---: |
| `build/last_utt.wav` | `Tiếng Anh → Việt` | `vi` | What the fuck are you doing, bro? Hello, hello. | Cậu đang làm cái quái gì thế, người anh em? Xin chào, xin chào. | Cau dang lam cai quai gi the, nguoi anh em? Xin chao, xin chao. | 2209.9 | 969.6 | 3179.6 | 175872 |
| `Hello, how are you?` | `Tiếng Anh → Việt` | `vi` | Hello, how are you? | Xin chào, bạn khỏe không? | Xin chao, ban khoe khong? | 1936.1 | 162.2 | 2098.3 | 79104 |
| `Good morning` | `Tiếng Anh → Việt` | `vi` | Good morning. | Chào buổi sáng. | Chao buoi sang. | 3692.2 | 869.8 | 4562.0 | 43776 |
| `Thank you very much` | `Tiếng Anh → Việt` | `vi` | Thank you very much. | Cảm ơn bạn rất nhiều. | Cam on ban rat nhieu. | 2071.8 | 145.8 | 2217.6 | 63744 |
| `tests/voices/01_chao.wav` | `Tiếng Việt → Anh` | `en` | Xin chào | Hello | Hello | 1724.9 | **10.7** | **1735.6** | 40960 |
| `tests/voices/04_nha_ve_sinh.wav` | `Tiếng Việt → Anh` | `en` | Nhà vệ sinh ở đâu? | Where is the restroom? | Where is the restroom? | 2214.2 | **20.0** | **2234.2** | 65760 |

---

## 6. Hạn chế còn tồn đọng & Điểm đề xuất review/nâng cấp (để đối chiếu với Claude)

1. **TTS tiếng Việt phụ thuộc mạng (unofficial endpoint):** Google Translate TTS (`client=tw-ob`) nhanh khi ấm (`~145–165 ms`) nhưng có rủi ro rate-limit hoặc mất mạng khi demo. Phương án offline 100%:
   - **(a)** Cài gói giọng Windows `vi-VN` (Microsoft An) vào SAPI5/OneCore (`~20–40 ms`).
   - **(b)** Dùng **Piper TTS ONNX** (máy đã có sẵn `onnxruntime`).
2. **Cold start của `services/vi_tts.py`:** `warm_up_loop()` trong `services/real_ai.py` chưa làm nóng TLS cho `_sess` của `vi_tts.py`, nên câu `EN → VI` đầu tiên (hoặc câu dài) tốn `~675–970 ms` thay vì `~145–165 ms`.
3. **Chưa có hậu kiểm "anti-untranslated" phía Python:** Đã sửa gốc bằng khóa `source_text`/`translated_text`, nhưng có thể thêm lớp defense-in-depth nếu `to_vi=True` mà `translated_text` vẫn trùng nguyên văn `source_text` (với câu ≥ 3 từ) hoặc thiếu ký tự tiếng Việt.
4. **Chi phí `EarlyTranslator` khi ngập ngừng ở chiều `EN → VI`:** Nếu người nói dừng 300 ms rồi nói tiếp, bản dịch sớm bị hủy vẫn đã gọi 1 lần `tts_vi_pcm` (chưa tối ưu tách bước TTS hoặc hủy sớm).
5. **Chưa có công tắc khóa 1 chiều (`SW5`):** Trong vòng chấm chỉ yêu cầu `VI → EN`, nếu thí sinh chêm từ tiếng Anh thì auto-detect có thể nhận nhầm sang `EN → VI`. Có thể đọc bit `5` của `STATUS.sw` phía PC (0 thay đổi FPGA) để chọn `SW5=0` (khóa `VI → EN`) / `SW5=1` (2 chiều tự động).
6. **Bảo mật:** Cần thu hồi & xoay vòng `GEMINI_API_KEY` trong `.env` sau buổi demo (`.env` đã nằm trong `.gitignore`, không commit và không ghi key trong tài liệu này).

---

## 7. Cách chạy & Kiểm thử nhanh (Windows PowerShell 5.1)

**Mở 2 cửa sổ PowerShell song song:**
```powershell
# Terminal 1 — FastAPI Server
cd C:\Users\giahu\Claude20X\Voicechipredsilicon
python server.py --port 8000

# Terminal 2 — UART Bridge (Basys 3, thay COM18 nếu đổi cổng)
cd C:\Users\giahu\Claude20X\Voicechipredsilicon
python uart_bridge.py --port COM18 --baud 2000000 --server http://127.0.0.1:8000
```

**Test nhanh cả 2 chiều `VI → EN` và `EN → VI` (không cần phần cứng):**
```powershell
cd C:\Users\giahu\Claude20X\Voicechipredsilicon
python -c "
import wave
from server import load_dotenv
load_dotenv('.env')
from services.real_ai import process_utterance_real, sapi5_tts_en

sapi5_tts_en('Ready', 16000)
with wave.open('tests/voices/04_nha_ve_sinh.wav', 'rb') as wf:
    print('VI->EN:', {k: v for k, v in process_utterance_real(wf.readframes(wf.getnframes()), 16000).items() if k != 'pcm_b64'})
en_pcm = sapi5_tts_en('Hello, how are you today?', 16000)
print('EN->VI:', {k: v for k, v in process_utterance_real(en_pcm, 16000).items() if k != 'pcm_b64'})
"
```
