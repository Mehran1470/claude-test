"""جواب دادن با صدا با pyttsx3 (موتور محلی ویندوز). اگر صدا نباشد، فقط متن نشان داده می‌شود."""

import threading

_lock = threading.Lock()


def _pick_voice(engine, preferred: str):
    voices = engine.getProperty("voices")
    if preferred:
        for v in voices:
            if preferred.lower() in (v.name or "").lower():
                return v.id
    for v in voices:
        text = f"{v.name} {v.id}".lower()
        if "persian" in text or "farsi" in text or "dari" in text or "fa-ir" in text or "fa_ir" in text:
            return v.id
    return None


def _speak_blocking(text: str, settings: dict):
    try:
        import pyttsx3
    except ImportError:
        return
    with _lock:
        try:
            engine = pyttsx3.init()
            engine.setProperty("rate", int(settings["tts_rate"]))
            voice_id = _pick_voice(engine, settings.get("tts_voice", ""))
            if voice_id:
                engine.setProperty("voice", voice_id)
            engine.say(text)
            engine.runAndWait()
            engine.stop()
        except Exception:
            # صدا نباشد یا موتور خطا بدهد، برنامه نباید از کار بیفتد
            pass


def speak(text: str, settings: dict):
    if not settings.get("tts_enabled") or not text:
        return
    threading.Thread(target=_speak_blocking, args=(text, settings), daemon=True).start()
