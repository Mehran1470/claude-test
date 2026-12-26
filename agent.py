"""حلقه‌ی اصلی: صفحه را ببین، تصمیم بگیر، اجرا کن، تکرار کن."""

import json
import threading

import actions
import brain


def _is_risky(act: dict) -> bool:
    if act.get("risky") is True:
        return True
    if act.get("action") == "hotkey" and "delete" in [str(k).lower() for k in act.get("keys", [])]:
        return True
    return False


def run_task(settings: dict, task: str, say, confirm, stop: threading.Event):
    """
    say(text): پیام را به کاربر نشان می‌دهد.
    confirm(text) -> bool: از کاربر تأیید می‌گیرد.
    stop: وقتی ست شود، کار متوقف می‌شود.
    """
    history = []
    max_steps = int(settings["max_steps"])
    width = int(settings["screen_width"])
    speed = float(settings["mouse_speed"])

    for _ in range(max_steps):
        if stop.is_set():
            say("متوقف شد.")
            return

        if actions.user_moved_mouse():
            say("ماوس دست تو بود، من متوقف شدم.")
            return

        b64, sent_size, real_size = actions.capture(width)

        try:
            act = brain.decide(settings, task, history, b64, sent_size)
        except Exception as exc:
            say(f"خطا در مدل: {exc}")
            return

        history.append({"role": "assistant", "content": json.dumps(act, ensure_ascii=False)})
        kind = act.get("action")
        message = act.get("say", "")

        if kind == "done":
            say(message or "تمام شد.")
            return

        if message:
            say(message)

        if settings["confirm_risky"] and _is_risky(act):
            if not confirm(f"اجازه می‌دهی؟\n{message}"):
                say("لغو شد.")
                return

        try:
            actions.execute(act, sent_size, real_size, speed)
        except Exception as exc:
            say(f"خطا در اجرای {kind}: {exc}")
            return

        history.append({"role": "user", "content": "نتیجه: اقدام انجام شد. وضعیت جدید صفحه در تصویر بعدی است."})

    say("به حداکثر تعداد قدم رسیدم و متوقف شدم.")
