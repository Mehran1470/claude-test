"""شنیدن صدا و تبدیل آن به متن فارسی با faster-whisper."""

import os

import sounddevice as sd
from faster_whisper import WhisperModel

import config

_model = None
_model_name = None
SAMPLE_RATE = 16000


def ensure(settings: dict) -> WhisperModel:
    """مدل را لود می‌کند. اگر نبود، faster-whisper خودش از اینترنت دانلودش می‌کند."""
    global _model, _model_name
    name = settings["whisper_model"]
    if _model is None or _model_name != name:
        _model = WhisperModel(
            name,
            device="auto",
            compute_type="default",
            download_root=os.path.join(config.MODELS_DIR, "whisper"),
        )
        _model_name = name
    return _model


def listen(settings: dict) -> str:
    """چند ثانیه از میکروفون ضبط می‌کند و متن فارسی برمی‌گرداند."""
    frames = int(settings["record_seconds"] * SAMPLE_RATE)
    audio = sd.rec(frames, samplerate=SAMPLE_RATE, channels=1, dtype="float32")
    sd.wait()

    model = ensure(settings)
    segments, _info = model.transcribe(
        audio.flatten(),
        language="fa",
        beam_size=5,
        vad_filter=True,
    )
    return " ".join(seg.text.strip() for seg in segments).strip()
