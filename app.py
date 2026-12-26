"""برنامه‌ی اصلی Skydive: دستور، تنظیمات و دانلود مدل، کپشن پایین صفحه، صدا، و توقف با دو بار Esc."""

import os
import queue
import sys
import threading
import time
import tkinter as tk
from tkinter import messagebox, ttk

from pynput import keyboard

import agent
import config
import models
import speech

ui_queue = queue.Queue()
stop_event = threading.Event()
busy = {"value": False}
esc_times = []
settings = config.load()

WHISPER_CHOICES = ["tiny", "base", "small", "medium", "large-v3-turbo", "large-v3"]
INT_KEYS = {"gpu_layers", "context_size", "record_seconds", "max_steps", "screen_width"}
FLOAT_KEYS = {"mouse_speed"}
BOOL_KEYS = {"confirm_risky"}


def resource(rel: str) -> str:
    """مسیر فایل‌های همراه را هم در اجرای عادی و هم داخل EXE پیدا می‌کند."""
    base = getattr(sys, "_MEIPASS", os.path.dirname(os.path.abspath(__file__)))
    return os.path.join(base, rel)


# ---------- توقف با دو بار Esc ----------
def _on_key(key):
    if key == keyboard.Key.esc:
        now = time.time()
        esc_times.append(now)
        esc_times[:] = [t for t in esc_times if now - t < 0.6]
        if len(esc_times) >= 2:
            esc_times.clear()
            stop_event.set()
            ui_queue.put(("say", "توقف شد (دو بار Esc)."))


keyboard.Listener(on_press=_on_key, daemon=True).start()


# ---------- پیام به رابط ----------
def say(text: str):
    ui_queue.put(("say", text))


def status(text: str):
    ui_queue.put(("status", text))


def confirm(text: str) -> bool:
    ev = threading.Event()
    holder = {}
    ui_queue.put(("confirm", text, ev, holder))
    ev.wait()
    return holder.get("ok", False)


# ---------- اجرای کار در پس‌زمینه ----------
def run_worker(fn):
    if busy["value"]:
        say("کار قبلی هنوز تمام نشده.")
        return
    busy["value"] = True

    def wrapper():
        try:
            fn()
        except Exception as exc:
            say(f"خطا: {exc}")
        finally:
            busy["value"] = False
            ui_queue.put(("refresh", None))

    threading.Thread(target=wrapper, daemon=True).start()


def run_task(text: str):
    stop_event.clear()
    agent.run_task(settings, text, say, confirm, stop_event)


def start_task(text: str):
    text = text.strip()
    if not text:
        return
    say(f"دستور: {text}")
    run_worker(lambda: run_task(text))


def start_voice():
    def job():
        say("در حال گوش دادن...")
        text = speech.listen(settings).strip()
        if not text:
            say("چیزی نشنیدم.")
            return
        say(f"شنیدم: {text}")
        run_task(text)

    run_worker(job)


def start_download():
    def job():
        models.download_brain(settings, status)
        models.download_whisper(settings, status)

    run_worker(job)


# ---------- رابط کاربری ----------
def main():
    root = tk.Tk()
    root.title("Skydive")
    root.geometry("640x760")

    logo_small = None
    try:
        logo = tk.PhotoImage(file=resource(os.path.join("assets", "logo.png")))
        root.iconphoto(True, logo)
        logo_small = logo.subsample(8)  # حدود ۶۴ پیکسل برای سربرگ
    except tk.TclError:
        pass

    header = ttk.Frame(root)
    header.pack(fill="x", padx=10, pady=(10, 0))
    if logo_small is not None:
        tk.Label(header, image=logo_small).pack(side="right", padx=6)
    tk.Label(header, text="Skydive — دستیار صوتی محلی", font=("Tahoma", 14, "bold")).pack(side="right")

    nb = ttk.Notebook(root)
    nb.pack(fill="both", expand=True, padx=10, pady=10)
    cmd_tab = ttk.Frame(nb)
    set_tab = ttk.Frame(nb)
    nb.add(cmd_tab, text="دستور")
    nb.add(set_tab, text="تنظیمات")

    # ----- تب دستور -----
    entry = tk.Entry(cmd_tab, width=55, justify="right", font=("Tahoma", 12))
    entry.pack(padx=8, pady=8)

    def submit(_event=None):
        text = entry.get()
        entry.delete(0, "end")
        start_task(text)

    entry.bind("<Return>", submit)

    buttons = ttk.Frame(cmd_tab)
    buttons.pack(pady=4)
    ttk.Button(buttons, text="🎤 بگو", command=start_voice, width=12).pack(side="left", padx=4)
    ttk.Button(buttons, text="▶ اجرا", command=submit, width=12).pack(side="left", padx=4)
    ttk.Button(buttons, text="⏹ توقف", command=stop_event.set, width=12).pack(side="left", padx=4)

    log = tk.Text(cmd_tab, height=20, width=70, font=("Tahoma", 10))
    log.pack(padx=8, pady=8, fill="both", expand=True)

    # ----- کپشن شفاف پایین صفحه -----
    caption = tk.Toplevel(root)
    caption.overrideredirect(True)
    caption.attributes("-topmost", True)
    caption.attributes("-alpha", 0.85)
    caption.configure(bg="black")
    cap_label = tk.Label(caption, text="", fg="white", bg="black", font=("Tahoma", 16), wraplength=900)
    cap_label.pack(padx=20, pady=10)
    caption.update_idletasks()
    x = (caption.winfo_screenwidth() - caption.winfo_reqwidth()) // 2
    y = caption.winfo_screenheight() - caption.winfo_reqheight() - 80
    caption.geometry(f"+{x}+{y}")

    # ----- تب تنظیمات -----
    model_frame = ttk.LabelFrame(set_tab, text="مدل‌ها")
    model_frame.pack(fill="x", padx=10, pady=8)
    brain_status = tk.StringVar()
    ttk.Label(model_frame, textvariable=brain_status).pack(anchor="e", padx=8, pady=4)
    btns = ttk.Frame(model_frame)
    btns.pack(anchor="e", padx=8, pady=4)
    ttk.Button(btns, text="⬇ دانلود مدل‌ها", command=start_download).pack(side="left", padx=4)
    ttk.Button(btns, text="📁 پوشه‌ی مدل‌ها", command=lambda: open_models_folder()).pack(side="left", padx=4)

    form = ttk.Frame(set_tab)
    form.pack(fill="x", padx=10, pady=4)
    fields = {}

    def add(label, key, kind, **kw):
        row = len(fields)
        ttk.Label(form, text=label).grid(row=row, column=1, sticky="e", padx=6, pady=3)
        if kind == "entry":
            var = tk.StringVar(value=str(settings[key]))
            w = ttk.Entry(form, textvariable=var, width=42, justify="right")
        elif kind == "combo":
            var = tk.StringVar(value=str(settings[key]))
            w = ttk.Combobox(form, textvariable=var, values=kw["values"], width=39, justify="right")
        elif kind == "spin":
            var = tk.StringVar(value=str(settings[key]))
            w = ttk.Spinbox(form, from_=kw["from_"], to=kw["to"], textvariable=var, width=10)
        elif kind == "scale":
            var = tk.DoubleVar(value=float(settings[key]))
            w = ttk.Scale(form, from_=0.2, to=3.0, variable=var, length=220)
        else:  # check
            var = tk.BooleanVar(value=bool(settings[key]))
            w = ttk.Checkbutton(form, variable=var)
        w.grid(row=row, column=0, sticky="w", padx=6, pady=3)
        fields[key] = var

    add("ریپو مدل مغز (Hugging Face)", "brain_repo", "entry")
    add("فایل مدل مغز (GGUF)", "brain_file", "entry")
    add("فایل بینایی (mmproj)", "vision_file", "entry")
    add("لایه‌های روی GPU (-1 = همه، 0 = فقط CPU)", "gpu_layers", "spin", from_=-1, to=99)
    add("اندازه‌ی حافظه‌ی متن (context)", "context_size", "spin", from_=1024, to=16384)
    add("مدل تشخیص صدا (Whisper)", "whisper_model", "combo", values=WHISPER_CHOICES)
    add("مدت ضبط صدا (ثانیه)", "record_seconds", "spin", from_=2, to=15)
    add("سرعت ماوس", "mouse_speed", "scale")
    add("حداکثر قدم برای هر دستور", "max_steps", "spin", from_=5, to=100)
    add("عرض تصویر برای مدل (پیکسل)", "screen_width", "spin", from_=800, to=1920)
    add("قبل از کارهای خطرناک تأیید بگیر", "confirm_risky", "check")

    actions_bar = ttk.Frame(set_tab)
    actions_bar.pack(pady=10)
    ttk.Button(actions_bar, text="💾 ذخیره", command=lambda: save_clicked(), width=14).pack(side="left", padx=4)
    ttk.Button(actions_bar, text="↺ بازگشت به پیش‌فرض", command=lambda: reset_clicked(), width=20).pack(side="left", padx=4)

    settings_status = tk.StringVar(value="")
    ttk.Label(set_tab, textvariable=settings_status).pack(pady=4)

    def refresh_brain_status():
        if models.brain_ready(settings):
            brain_status.set("مدل مغز: نصب شده ✅")
        else:
            brain_status.set("مدل مغز: نصب نشده ❌ (دکمه‌ی دانلود را بزن)")

    def open_models_folder():
        os.makedirs(config.MODELS_DIR, exist_ok=True)
        try:
            os.startfile(config.MODELS_DIR)  # ویندوز
        except AttributeError:
            messagebox.showinfo("مسیر مدل‌ها", config.MODELS_DIR)

    def collect() -> dict:
        new = {}
        for key, var in fields.items():
            raw = var.get()
            try:
                if key in INT_KEYS:
                    new[key] = int(float(raw))
                elif key in FLOAT_KEYS:
                    new[key] = float(raw)
                elif key in BOOL_KEYS:
                    new[key] = bool(raw)
                else:
                    new[key] = str(raw).strip()
            except ValueError:
                raise ValueError(f"مقدار این بخش درست نیست: {raw}")
        return new

    def apply_to_form(values: dict):
        for key, var in fields.items():
            var.set(values[key])

    def save_clicked():
        try:
            new = collect()
        except ValueError as exc:
            messagebox.showerror("خطا", str(exc))
            return
        settings.clear()
        settings.update(new)
        config.save(settings)
        refresh_brain_status()
        settings_status.set("تنظیمات ذخیره شد.")

    def reset_clicked():
        apply_to_form(dict(config.DEFAULTS))
        save_clicked()

    refresh_brain_status()

    # ----- پیام‌ها از نخ‌های کاری -----
    def poll():
        try:
            while True:
                item = ui_queue.get_nowait()
                kind = item[0]
                if kind == "say":
                    log.insert("end", item[1] + "\n")
                    log.see("end")
                    cap_label.config(text=item[1])
                elif kind == "status":
                    settings_status.set(item[1])
                    log.insert("end", item[1] + "\n")
                    log.see("end")
                elif kind == "confirm":
                    _, text, ev, holder = item
                    holder["ok"] = messagebox.askyesno("تأیید", text, parent=root)
                    ev.set()
                elif kind == "refresh":
                    refresh_brain_status()
        except queue.Empty:
            pass
        root.after(100, poll)

    root.after(100, poll)
    root.mainloop()


if __name__ == "__main__":
    main()
