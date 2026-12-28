"""Xac dinh chieu dich va chan truong hop Gemini tra lai nguyen cau goc."""
from __future__ import annotations

import re


def label(lang: str, target: str, has_text: bool) -> str:
    """Nhan thong nhat '<tieng goc> → Việt|Anh'; tin target_lang truoc, nhan chu chi de du phong."""
    if not has_text:
        return ""
    target, low = target.strip().lower(), lang.lower()
    if target not in ("vi", "en"):
        tail = re.split(r"→|->|sang", low)[-1]
        target = "vi" if ("việt" in tail or "viet" in tail) and tail != low else "en"
    base = re.split(r"\s*(?:→|->|sang)\s*", lang.strip())[0].strip()
    return f"{base or ('Tiếng Anh' if target == 'vi' else 'Tiếng Việt')} → {'Việt' if target == 'vi' else 'Anh'}"


def is_to_vi(lang: str) -> bool:
    return lang.endswith("→ Việt")


def untranslated(src: str, dst: str) -> bool:
    """Ban dich trung cau goc (tu 2 tu tro len; 1 tu co the la ten rieng)."""
    a, b = (re.findall(r"\w+", s.lower()) for s in (src, dst))
    return len(a) >= 2 and a == b
