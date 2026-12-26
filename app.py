"""Skydive: پنجره‌ی اصلی (گفتگو، تنظیمات)، نوار شناور وضعیت، نقاشی روی صفحه، صدا، و توقف با دو بار Esc."""

import os
import queue
import sys
import threading
import tkinter as tk
from tkinter import messagebox

import customtkinter as ctk
from PIL import Image
from pynput import keyboard

import agent
import config
import models
import speech
import voice_out

ui_queue = queue.Queue()
stop_event = threading.Event()
busy = {"value": False}
esc_times = []
settings = config.load()
session = []  # (دستور، جواب) برای ادامه‌ی گفتگو

WHISPER_CHOICES = ["tiny", "base", "small", "medium", "large-v3-turbo", "large-v3"]
THEME_CHOICES = ["dark", "light", "system"]
INT_KEYS = {"gpu_layers", "context_size", "record_seconds", "tts_rate", "max_steps", "screen_width", "history_turns"}
FLOAT_KEYS = {"mouse_speed"}
BOOL_KEYS = {"confirm_risky", "tts_enabled", "show_drawing", "show_pill"}


def resource(rel: str) -> str:
    base = getattr(sys, "_MEIPASS", os.path.dirname(os.path.abspath(__file__)))
    return os.path.join(base, rel)


# ---------- توقف با دو بار Esc ----------
def _on_key(key):
    if key == keyboard.Key.esc:
        import time

        now = time.time()
        esc_times.append(now)
        esc_times[:] = [t for t in esc_times if now - t < 0.6]
        if len(esc_times) >= 2:
            esc_times.clear()
            stop_event.set()
            ui_queue.put(("reply", "توقف شد (دو بار Esc)."))


keyboard.Listener(on_press=_on_key, daemon=True).start()


# ---------- رابط بین ایجنت و UI (همه از طریق صف به UI می‌روند) ----------
class UIBridge:
    def say(self, text):
        ui_queue.put(("say", text))

    def state(self, text):
        ui_queue.put(("state", text))

    def reply(self, text):
        ui_queue.put(("reply", text))
        voice_out.speak(text, settings)

    def confirm(self, text) -> bool:
        ev = threading.Event()
        holder = {}
        ui_queue.put(("confirm", text, ev, holder))
        ev.wait()
        return holder.get("ok", False)

    def draw(self, x, y):
        ui_queue.put(("draw", x, y))


ui = UIBridge()


def status(text: str):
    ui_queue.put(("status", text))


# ---------- اجرای کار در پس‌زمینه ----------
def run_worker(fn):
    if busy["value"]:
        ui.say("کار قبلی هنوز تمام نشده.")
        return
    busy["value"] = True

    def wrapper():
        try:
            fn()
        except Exception as exc:
            ui.reply(f"خطا: {exc}")
        finally:
            busy["value"] = False
            ui_queue.put(("idle", None))
            ui_queue.put(("refresh", None))

    threading.Thread(target=wrapper, daemon=True).start()


def run_task(text: str):
    stop_event.clear()
    reply = agent.run_task(settings, text, ui, stop_event, past=list(session))
    session.append((text, reply or ""))
    del session[:-20]


def start_task(text: str):
    text = text.strip()
    if not text:
        return
    ui_queue.put(("user", text))
    run_worker(lambda: run_task(text))


def start_voice():
    def job():
        ui.state("در حال گوش دادن...")
        text = speech.listen(settings).strip()
        if not text:
            ui.reply("چیزی نشنیدم.")
            return
        ui_queue.put(("user", text))
        run_task(text)

    run_worker(job)


def start_download():
    def job():
        models.download_brain(settings, status)
        models.download_whisper(settings, status)

    run_worker(job)


# ---------- رابط کاربری ----------
def main():
    ctk.set_appearance_mode(settings.get("theme", "dark"))
    ctk.set_default_color_theme("blue")

    app = ctk.CTk()
    app.title("Skydive")
    app.geometry("780x800")
    app.minsize(680, 640)

    logo_img = Image.open(resource(os.path.join("assets", "logo.png")))
    logo_ctk = ctk.CTkImage(light_image=logo_img, dark_image=logo_img, size=(44, 44))
    try:
        app.iconphoto(True, tk.PhotoImage(file=resource(os.path.join("assets", "logo.png"))))
    except tk.TclError:
        pass

    # ----- سربرگ -----
    header = ctk.CTkFrame(app, fg_color="transparent")
    header.pack(fill="x", padx=18, pady=(14, 0))
    ctk.CTkLabel(header, image=logo_ctk, text="").pack(side="right")
    ctk.CTkLabel(header, text="Skydive", font=("Segoe UI", 24, "bold")).pack(side="right", padx=10)
    ctk.CTkLabel(header, text="دستیار صوتی و کنترل کامپیوتر به صورت محلی",
                 text_color=("gray35", "gray70")).pack(side="left", padx=6)

    tabs = ctk.CTkTabview(app)
    tabs.pack(fill="both", expand=True, padx=18, pady=14)
    chat_tab = tabs.add("گفتگو")
    set_tab = tabs.add("تنظیمات")

    # ----- تب گفتگو -----
    chat = ctk.CTkTextbox(chat_tab, font=("Segoe UI", 14), wrap="word", corner_radius=14)
    chat.pack(fill="both", expand=True, padx=10, pady=(10, 6))
    chat.configure(state="disabled")

    def chat_append(text: str):
        chat.configure(state="normal")
        chat.insert("end", text + "\n\n")
        chat.see("end")
        chat.configure(state="disabled")

    input_row = ctk.CTkFrame(chat_tab, fg_color="transparent")
    input_row.pack(fill="x", padx=10, pady=(0, 10))
    entry = ctk.CTkEntry(input_row, placeholder_text="دستورت را بنویس یا بگو...", height=44,
                         corner_radius=22, justify="right", font=("Segoe UI", 14))
    entry.pack(side="left", fill="x", expand=True, padx=(0, 8))

    def submit(_event=None):
        text = entry.get()
        entry.delete(0, "end")
        start_task(text)

    entry.bind("<Return>", submit)
    ctk.CTkButton(input_row, text="🎤", width=48, height=44, corner_radius=22,
                  command=start_voice).pack(side="left", padx=3)
    ctk.CTkButton(input_row, text="➤", width=48, height=44, corner_radius=22,
                  command=submit).pack(side="left", padx=3)
    ctk.CTkButton(input_row, text="⏹", width=48, height=44, corner_radius=22,
                  fg_color="#b91c1c", hover_color="#991b1b",
                  command=stop_event.set).pack(side="left", padx=3)

    # ----- نوار شناور وضعیت -----
    pill = ctk.CTkToplevel(app)
    pill.overrideredirect(True)
    pill.attributes("-topmost", True)
    pill.configure(fg_color=("#e5e7eb", "#111827"))
    pill_state = ctk.CTkLabel(pill, text="آماده", font=("Segoe UI", 13, "bold"), text_color="#38bdf8")
    pill_state.pack(pady=(12, 0))
    pill_caption = ctk.CTkLabel(pill, text="", font=("Segoe UI", 15), wraplength=680)
    pill_caption.pack(padx=20, pady=(2, 12))
    pill.withdraw()

    def place_pill():
        pill.update_idletasks()
        w, h = 720, 100
        x = (app.winfo_screenwidth() - w) // 2
        y = app.winfo_screenheight() - h - 70
        pill.geometry(f"{w}x{h}+{x}+{y}")

    def set_pill_visible():
        if settings.get("show_pill", True):
            place_pill()
            pill.deiconify()
        else:
            pill.withdraw()

    # ----- نقاشی هدف روی صفحه -----
    def draw_highlight(x: int, y: int):
        ov = tk.Toplevel(app)
        ov.overrideredirect(True)
        ov.attributes("-topmost", True)
        sw, sh = app.winfo_screenwidth(), app.winfo_screenheight()
        ov.geometry(f"{sw}x{sh}+0+0")
        ov.configure(bg="black")
        ov.attributes("-transparentcolor", "black")
        canvas = tk.Canvas(ov, width=sw, height=sh, bg="black", highlightthickness=0)
        canvas.pack()
        r = 42
        canvas.create_oval(x - r, y - r, x + r, y + r, outline="#22d3ee", width=5)
        canvas.create_oval(x - 8, y - 8, x + 8, y + 8, fill="#22d3ee", outline="")
        ov.after(700, ov.destroy)

    # ----- تب تنظیمات -----
    model_card = ctk.CTkFrame(set_tab, corner_radius=14)
    model_card.pack(fill="x", padx=12, pady=(12, 6))
    brain_status = ctk.CTkLabel(model_card, text="", font=("Segoe UI", 14))
    brain_status.pack(anchor="e", padx=14, pady=(12, 6))

    def refresh_brain_status():
        if models.brain_ready(settings):
            brain_status.configure(text="مدل مغز: نصب شده ✅")
        else:
            brain_status.configure(text="مدل مغز: نصب نشده ❌")

    def open_models_folder():
        os.makedirs(config.MODELS_DIR, exist_ok=True)
        try:
            os.startfile(config.MODELS_DIR)
        except AttributeError:
            messagebox.showinfo("مسیر مدل‌ها", config.MODELS_DIR)

    btn_row = ctk.CTkFrame(model_card, fg_color="transparent")
    btn_row.pack(anchor="e", padx=14, pady=(0, 12))
    ctk.CTkButton(btn_row, text="دانلود مدل‌ها", command=start_download).pack(side="left", padx=4)
    ctk.CTkButton(btn_row, text="پوشه‌ی مدل‌ها", command=open_models_folder,
                  fg_color="gray40", hover_color="gray30").pack(side="left", padx=4)

    form = ctk.CTkScrollableFrame(set_tab, corner_radius=14)
    form.pack(fill="both", expand=True, padx=12, pady=6)
    getters = {}

    def row(label, key, kind, **kw):
        r = ctk.CTkFrame(form, fg_color="transparent")
        r.pack(fill="x", pady=4, padx=6)
        ctk.CTkLabel(r, text=label, font=("Segoe UI", 13)).pack(side="right", padx=6)
        if kind == "entry":
            w = ctk.CTkEntry(r, width=300, justify="right")
            w.insert(0, str(settings[key]))
            getters[key] = w.get
        elif kind == "option":
            w = ctk.CTkOptionMenu(r, values=kw["values"], width=300)
            w.set(str(settings[key]))
            getters[key] = w.get
        elif kind == "slider":
            w = ctk.CTkSlider(r, from_=0.2, to=3.0, width=300)
            w.set(float(settings[key]))
            getters[key] = w.get
        else:  # switch
            w = ctk.CTkSwitch(r, text="")
            w.select() if settings[key] else w.deselect()
            getters[key] = lambda w=w: bool(w.get())
        w.pack(side="left")

    row("ریپو مدل مغز (Hugging Face)", "brain_repo", "entry")
    row("فایل مدل مغز (GGUF)", "brain_file", "entry")
    row("فایل بینایی (mmproj)", "vision_file", "entry")
    row("لایه‌های GPU (-1 یعنی همه)", "gpu_layers", "entry")
    row("اندازه‌ی حافظه‌ی متن", "context_size", "entry")
    row("مدل تشخیص صدا", "whisper_model", "option", values=WHISPER_CHOICES)
    row("مدت ضبط صدا (ثانیه)", "record_seconds", "entry")
    row("جواب با صدا", "tts_enabled", "switch")
    row("سرعت گفتن صدا", "tts_rate", "entry")
    row("بخشی از اسم صدا (خالی = خودکار)", "tts_voice", "entry")
    row("سرعت ماوس", "mouse_speed", "slider")
    row("حداکثر قدم برای هر دستور", "max_steps", "entry")
    row("عرض تصویر برای مدل (پیکسل)", "screen_width", "entry")
    row("قبل از کارهای خطرناک تأیید بگیر", "confirm_risky", "switch")
    row("نقاشی هدف روی صفحه قبل از کلیک", "show_drawing", "switch")
    row("نوار شناور پایین صفحه", "show_pill", "switch")
    row("تعداد نوبت‌های حافظه‌ی گفتگو", "history_turns", "entry")
    row("ظاهر", "theme", "option", values=THEME_CHOICES)

    settings_status = ctk.CTkLabel(set_tab, text="", font=("Segoe UI", 13))
    settings_status.pack(pady=(2, 0))

    def collect() -> dict:
        new = {}
        for key, get in getters.items():
            raw = get()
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
                raise ValueError(f"مقدار برای {key} درست نیست: {raw}")
        return new

    def save_clicked():
        try:
            new = collect()
        except ValueError as exc:
            messagebox.showerror("خطا", str(exc))
            return
        settings.clear()
        settings.update(new)
        config.save(settings)
        ctk.set_appearance_mode(settings.get("theme", "dark"))
        set_pill_visible()
        refresh_brain_status()
        settings_status.configure(text="تنظیمات ذخیره شد.")

    def reset_clicked():
        for key, get in getters.items():
            pass
        settings.clear()
        settings.update(config.DEFAULTS)
        config.save(settings)
        app.destroy()
        main()

    save_row = ctk.CTkFrame(set_tab, fg_color="transparent")
    save_row.pack(pady=8)
    ctk.CTkButton(save_row, text="ذخیره", width=140, command=save_clicked).pack(side="left", padx=6)
    ctk.CTkButton(save_row, text="بازگشت به پیش‌فرض", width=180,
                  fg_color="gray40", hover_color="gray30", command=reset_clicked).pack(side="left", padx=6)

    refresh_brain_status()
    set_pill_visible()

    # ----- پیام‌ها از نخ‌های کاری -----
    def poll():
        try:
            while True:
                item = ui_queue.get_nowait()
                kind = item[0]
                if kind == "user":
                    chat_append(f"🧑 {item[1]}")
                elif kind == "say":
                    chat_append(f"• {item[1]}")
                    pill_caption.configure(text=item[1])
                elif kind == "reply":
                    chat_append(f"🤖 {item[1]}")
                    pill_caption.configure(text=item[1])
                    pill_state.configure(text="آماده")
                elif kind == "state":
                    pill_state.configure(text=item[1])
                elif kind == "idle":
                    pill_state.configure(text="آماده")
                elif kind == "status":
                    settings_status.configure(text=item[1])
                elif kind == "draw":
                    draw_highlight(item[1], item[2])
                elif kind == "confirm":
                    _, text, ev, holder = item
                    holder["ok"] = messagebox.askyesno("تأیید", text, parent=app)
                    ev.set()
                elif kind == "refresh":
                    refresh_brain_status()
        except queue.Empty:
            pass
        app.after(100, poll)

    app.after(100, poll)
    app.mainloop()


if __name__ == "__main__":
    main()
