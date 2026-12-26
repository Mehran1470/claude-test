"""تنظیمات برنامه: مقادیر پیش‌فرض، و خواندن و ذخیره‌ی تنظیمات کاربر."""

import json
import os

APP_NAME = "Skydive"
DATA_DIR = os.path.join(os.environ.get("APPDATA") or os.path.expanduser("~"), APP_NAME)
MODELS_DIR = os.path.join(DATA_DIR, "models")
SETTINGS_FILE = os.path.join(DATA_DIR, "settings.json")

DEFAULTS = {
    # مدل مغز: متن + تصویر، با فایل بینایی (mmproj) جدا
    "brain_repo": "second-state/Qwen2.5-VL-7B-Instruct-GGUF",
    "brain_file": "Qwen2.5-VL-7B-Instruct-Q4_K_M.gguf",
    "vision_file": "Qwen2.5-VL-7B-Instruct-vision.gguf",
    "gpu_layers": -1,        # -1 یعنی همه‌ی لایه‌ها روی کارت گرافیک، 0 یعنی فقط CPU
    "context_size": 4096,

    # صدا
    "whisper_model": "medium",
    "record_seconds": 5,
    "tts_enabled": True,    # جواب را با صدا بخواند
    "tts_rate": 170,
    "tts_voice": "",        # بخشی از اسم صدا؛ خالی = خودکار (صدای فارسی اگر نصب باشد)

    # کنترل و امنیت
    "mouse_speed": 1.0,      # 0.2 تا 3
    "max_steps": 25,
    "screen_width": 1280,    # عرض تصویری که به مدل می‌رود
    "confirm_risky": True,   # قبل از کارهای برگشت‌ناپذیر تأیید بگیرد
    "show_drawing": True,    # قبل از کلیک، هدف را روی صفحه نشان بدهد

    # ظاهر و گفتگو
    "theme": "dark",         # dark / light / system
    "show_pill": True,       # نوار شناور پایین صفحه
    "history_turns": 5,      # چند نوبت گفتگوی قبلی به مدل داده شود
}


def load() -> dict:
    settings = dict(DEFAULTS)
    try:
        with open(SETTINGS_FILE, encoding="utf-8") as f:
            settings.update(json.load(f))
    except (OSError, ValueError):
        pass
    return settings


def save(settings: dict) -> None:
    os.makedirs(DATA_DIR, exist_ok=True)
    with open(SETTINGS_FILE, "w", encoding="utf-8") as f:
        json.dump(settings, f, ensure_ascii=False, indent=2)
