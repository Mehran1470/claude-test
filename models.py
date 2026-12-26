"""دانلود مدل‌ها از Hugging Face و بررسی اینکه نصب شده‌اند یا نه."""

import os

from huggingface_hub import hf_hub_download

import config


def brain_paths(settings: dict) -> tuple:
    return (
        os.path.join(config.MODELS_DIR, settings["brain_file"]),
        os.path.join(config.MODELS_DIR, settings["vision_file"]),
    )


def brain_ready(settings: dict) -> bool:
    return all(os.path.isfile(p) for p in brain_paths(settings))


def download_brain(settings: dict, status) -> None:
    os.makedirs(config.MODELS_DIR, exist_ok=True)
    for name in (settings["brain_file"], settings["vision_file"]):
        target = os.path.join(config.MODELS_DIR, name)
        if os.path.isfile(target):
            status(f"{name} از قبل نصب است.")
            continue
        status(f"در حال دانلود {name} ... ممکن است چند دقیقه طول بکشد.")
        hf_hub_download(
            repo_id=settings["brain_repo"],
            filename=name,
            local_dir=config.MODELS_DIR,
        )
    status("مدل مغز آماده است.")


def download_whisper(settings: dict, status) -> None:
    import speech  # وارد کردن تنبل، تا برنامه بدون این بخش هم بالا بیاید

    status(f"در حال دانلود مدل صدا ({settings['whisper_model']}) ...")
    speech.ensure(settings)
    status("مدل صدا آماده است.")
