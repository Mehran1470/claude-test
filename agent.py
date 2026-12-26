"""حلقه‌ی اصلی: صفحه را ببین، تصمیم بگیر، اجرا کن، تکرار کن. در پایان جواب را بگو."""

import json
import threading
import time

import actions
import brain


def _is_risky(act: dict) -> bool:
    if act.get("risky") is True:
        return True
    if act.get("action") == "hotkey" and "delete" in [str(k).lower() for k in act.get("keys", [])]:
        return True
    return False


def run_task(settings: dict, task: str, ui, stop: threading.Event, past=None) -> str:
    """
    ui: شیء با متدهای say(text) و state(text) و reply(text) و confirm(text) و draw(x, y)
    past: لیست (دستور، جواب) از نوبت‌های قبلی همین گفتگو
    برمی‌گرداند: جواب نهایی (برای حافظه‌ی گفتگو)
    """
    history = []
    if past:
        turns = past[-int(settings["history_turns"]):]
        recap = "\n".join(f"کاربر: {t}\nتو: {r}" for t, r in turns)
        history.append({"role": "user", "content": f"گفتگوی قبلی:\n{recap}"})
        history.append({"role": "assistant", "content": "باشه، متوجه شدم."})

    max_steps = int(settings["max_steps"])
    width = int(settings["screen_width"])
    speed = float(settings["mouse_speed"])

    for _ in range(max_steps):
        if stop.is_set():
            ui.reply("متوقف شد.")
            return "متوقف شد."

        if actions.user_moved_mouse():
            ui.reply("ماوس دست تو بود، من متوقف شدم.")
            return "ماوس دست کاربر بود؛ متوقف شد."

        ui.state("در حال فکر کردن...")
        b64, sent_size, real_size = actions.capture(width)

        try:
            act = brain.decide(settings, task, history, b64, sent_size)
        except Exception as exc:
            msg = f"خطا در مدل: {exc}"
            ui.reply(msg)
            return msg

        history.append({"role": "assistant", "content": json.dumps(act, ensure_ascii=False)})
        kind = act.get("action")
        message = act.get("say", "")

        if kind == "done":
            reply = message or "تمام شد."
            ui.reply(reply)
            return reply

        if message:
            ui.say(message)

        if settings["confirm_risky"] and _is_risky(act):
            if not ui.confirm(f"اجازه می‌دی؟\n{message}"):
                ui.reply("لغو شد.")
                return "لغو شد."

        if kind in ("click", "double_click", "right_click") and settings["show_drawing"]:
            sx = real_size[0] / sent_size[0]
            sy = real_size[1] / sent_size[1]
            ui.draw(int(float(act["x"]) * sx), int(float(act["y"]) * sy))
            time.sleep(0.7)

        ui.state("در حال انجام کار...")
        try:
            actions.execute(act, sent_size, real_size, speed)
        except Exception as exc:
            msg = f"خطا در اجرای {kind}: {exc}"
            ui.reply(msg)
            return msg

        history.append({"role": "user", "content": "نتیجه: اقدام انجام شد. وضعیت جدید صفحه در تصویر بعدی است."})

    msg = "به حداکثر تعداد قدم رسیدم و متوقف شدم."
    ui.reply(msg)
    return msg
