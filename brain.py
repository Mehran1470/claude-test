"""اجرای مدل بینایی-زبانی روی خود سیستم با llama-cpp-python. بدون Ollama."""

import json

import llama_cpp.llama_chat_format as chat_format
from llama_cpp import Llama

import models

SYSTEM_PROMPT = """تو یک عامل کنترل کامپیوتر هستی. کاربر دستور صوتی یا متنی می‌دهد و تو در هر بار فقط یک قدم برمی‌داشی.
به تصویر صفحه‌ی فعلی نگاه کن و فقط یک شیء JSON برگردان. هیچ متن اضافه، توضیح یا markdown ننویس.
مختصات x و y را بر اساس پیکسل‌های همین تصویر بده. ابعاد تصویر در پیام کاربر آمده است.

اقدام‌های مجاز (یکی را انتخاب کن):
{"action":"click","x":int,"y":int}
{"action":"double_click","x":int,"y":int}
{"action":"right_click","x":int,"y":int}
{"action":"type","text":"متن"}
{"action":"hotkey","keys":["ctrl","s"]}
{"action":"press","key":"enter"}
{"action":"scroll","amount":-300}
{"action":"wait","seconds":1}
{"action":"done","say":"جواب کوتاه فارسی"}

همه‌ی اقدام‌ها این دو فیلد اضافه را هم دارند:
"say": یک جمله‌ی کوتاه فارسی درباره‌ی کاری که انجام می‌دهی.
"risky": true اگر کار برگشت‌ناپذیر است (حذف، ارسال پیام یا ایمیل، خرید، پرداخت، تغییر تنظیمات سیستم، بستن برنامه با تغییرات ذخیره‌نشده). در غیر این صورت false.

اگر دستور مبهم است یا نمی‌دانی چه کنی، با action=done و say، از کاربر سؤال بپرس.
"""

_llm = None
_key = None


def _get_llm(settings: dict) -> Llama:
    """مدل را فقط یک بار لود می‌کند. اگر تنظیمات مدل عوض شود، دوباره لود می‌شود."""
    global _llm, _key
    key = (settings["brain_file"], settings["vision_file"], settings["gpu_layers"], settings["context_size"])
    if _llm is not None and _key == key:
        return _llm

    brain_path, vision_path = models.brain_paths(settings)
    # برای Qwen2.5-VL اگر هندلر مخصوص نسخه‌ی جدید موجود باشد از آن استفاده می‌کنیم،
    # وگرنه از Llava16ChatHandler که با فایل mmproj کار می‌کند.
    handler_cls = getattr(chat_format, "Qwen25VLChatHandler", None) or chat_format.Llava16ChatHandler
    handler = handler_cls(clip_model_path=vision_path, verbose=False)

    _llm = Llama(
        model_path=brain_path,
        chat_handler=handler,
        n_ctx=settings["context_size"],
        n_gpu_layers=settings["gpu_layers"],
        verbose=False,
    )
    _key = key
    return _llm


def _parse(text: str) -> dict:
    text = text.strip()
    try:
        return json.loads(text)
    except ValueError:
        start, end = text.find("{"), text.rfind("}")
        if start != -1 and end > start:
            return json.loads(text[start:end + 1])
        raise


def decide(settings: dict, task: str, history: list, png_b64: str, size: tuple) -> dict:
    """اقدام بعدی را از مدل می‌گیرد و به صورت dict برمی‌گرداند."""
    llm = _get_llm(settings)
    width, height = size
    messages = [{"role": "system", "content": SYSTEM_PROMPT}]
    messages.extend(history)
    messages.append({
        "role": "user",
        "content": [
            {"type": "image_url", "image_url": {"url": f"data:image/png;base64,{png_b64}"}},
            {"type": "text", "text": f"دستور کاربر: {task}\nابعاد تصویر: {width}x{height}\nاقدام بعدی را به صورت JSON بده."},
        ],
    })

    output = llm.create_chat_completion(
        messages=messages,
        response_format={"type": "json_object"},
        temperature=0.2,
        max_tokens=300,
    )
    return _parse(output["choices"][0]["message"]["content"])
