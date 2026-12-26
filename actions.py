"""گرفتن اسکرین‌شات و اجرای اقدام‌ها روی ماوس و کیبورد."""

import base64
import io
import time

import pyautogui
import pyperclip
from PIL import Image

pyautogui.FAILSAFE = True  # ماوس به گوشه‌ی بالا-چپ برود، برنامه متوقف می‌شود

_last_pos = None  # آخرین نقطه‌ای که خود برنامه ماوس را برده


def capture(width: int):
    """اسکرین‌شات کوچک‌شده را به صورت base64 برمی‌گرداند."""
    img = pyautogui.screenshot().convert("RGB")
    real_w, real_h = img.size
    send_h = int(real_h * width / real_w)
    small = img.resize((width, send_h), Image.LANCZOS)

    buf = io.BytesIO()
    small.save(buf, format="PNG")
    return base64.b64encode(buf.getvalue()).decode("ascii"), (width, send_h), (real_w, real_h)


def user_moved_mouse() -> bool:
    """اگر کاربر ماوس را خودش تکان داده باشد True می‌دهد."""
    if _last_pos is None:
        return False
    x, y = pyautogui.position()
    lx, ly = _last_pos
    return abs(x - lx) > 40 or abs(y - ly) > 40


def execute(act: dict, sent_size: tuple, real_size: tuple, speed: float):
    global _last_pos
    speed = max(speed, 0.1)
    pyautogui.PAUSE = 0.1 / speed

    kind = act.get("action")
    if kind in ("click", "double_click", "right_click"):
        sx = real_size[0] / sent_size[0]
        sy = real_size[1] / sent_size[1]
        x = int(float(act["x"]) * sx)
        y = int(float(act["y"]) * sy)
        pyautogui.moveTo(x, y, duration=0.3 / speed)
        _last_pos = (x, y)
        if kind == "click":
            pyautogui.click()
        elif kind == "double_click":
            pyautogui.doubleClick()
        else:
            pyautogui.rightClick()

    elif kind == "type":
        # pyautogui.write با فارسی کار نمی‌کند، پس از کلیپ‌بورد paste می‌کنیم
        pyperclip.copy(act["text"])
        pyautogui.hotkey("ctrl", "v")

    elif kind == "hotkey":
        pyautogui.hotkey(*act["keys"])

    elif kind == "press":
        pyautogui.press(act["key"])

    elif kind == "scroll":
        pyautogui.scroll(int(act["amount"]))

    elif kind == "wait":
        time.sleep(min(float(act.get("seconds", 1)), 5))
