"""Chieu dich: chon bang SW5/SW6 (PC doc tu khung STATUS, khong can nap lai FPGA)."""
from __future__ import annotations

VI2EN, EN2VI, AUTO = "vi2en", "en2vi", "auto"
ALL = (VI2EN, EN2VI, AUTO)
LCD_NAMES = {VI2EN: "Viet -> Anh", EN2VI: "Anh -> Viet", AUTO: "Viet <-> Anh"}

_JSON_RULE = (
    "Do NOT invent or guess words if the audio is only silence, noise, clicks, or unintelligible; "
    "in that case return {\"src\": \"\", \"vi\": \"\", \"en\": \"\", \"lang\": \"\"}. "
    "Return ONLY valid JSON: {\"src\": \"vi\" or \"en\", \"vi\": \"...\", \"en\": \"...\", \"lang\": \"...\"}. "
    "\"vi\" is always the Vietnamese text (with proper diacritics) and \"en\" is always the English text."
)
PROMPT_EN2VI = (
    "You are an expert English to Vietnamese speech translator. The speaker talks in English, "
    "possibly with a Vietnamese accent. Transcribe the exact speech into \"en\" and translate it "
    "faithfully into natural spoken Vietnamese into \"vi\". Set \"src\" to \"en\" and \"lang\" to "
    "\"Tiếng Anh\". " + _JSON_RULE
)
PROMPT_AUTO = (
    "You are an expert interpreter between Vietnamese (any regional accent) and English. "
    "First decide which of the two languages the speaker used and set \"src\" to \"vi\" or \"en\". "
    "If a Vietnamese sentence contains a few English words it is still \"vi\". If a very short "
    "utterance could be either language, choose \"vi\". Transcribe the exact speech in its own "
    "language and translate it faithfully into natural speech in the other one. Set \"lang\" to "
    "\"Tiếng Anh\" for English, or \"Tiếng Việt (Bắc)\", \"Tiếng Việt (Trung)\", "
    "\"Tiếng Việt (Nam)\", \"Tiếng Việt\" for Vietnamese. " + _JSON_RULE
)


def from_switches(sw: int) -> str:
    """SW6 = Anh -> Viet; SW5 = tu nhan biet; ca hai o duoi = Viet -> Anh."""
    if sw & (1 << 6):
        return EN2VI
    return AUTO if sw & (1 << 5) else VI2EN


def source_lang(direction: str, src: str, lang: str) -> str:
    """Tieng nguoi noi da dung: 'vi' hoac 'en'."""
    if direction != AUTO:
        return "en" if direction == EN2VI else "vi"
    src = src.strip().lower()
    if src in ("vi", "en"):
        return src
    return "en" if "anh" in lang.lower() or "english" in lang.lower() else "vi"
