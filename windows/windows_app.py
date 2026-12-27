"""Set up or start the destination-owned Windows copy."""
import json
import os
import re
import stat
from pathlib import Path
import subprocess
import sys


ROOT = Path(sys.executable).resolve().parent.parent
APP = ROOT / "app"
USER = ROOT / "user"
SETTINGS = USER / "data" / "settings.json"


def configure():
    sys.path.insert(0, str(APP))
    os.chdir(APP)
    os.environ.update({
        "T2A_FAST_ENGINE": "onnx",
        "T2A_WINDOWS_SETUP": "1",
        "T2A_SETTINGS_PATH": str(SETTINGS),
        "T2A_LIBRARY_DIR": str(USER / "library"),
        "T2A_PRON_PATH": str(USER / "data" / "pronunciations.json"),
        "T2A_CONSENT_PATH": str(USER / "data" / "clone-consent.json"),
        "T2A_CACHE_DIR": str(USER / "data" / "chunk-cache"),
        "T2A_VOICES_DIR": str(USER / "voices"),
        "T2A_LOG_DIR": str(USER / "logs"),
        "T2A_INSTALL_LOG": str(USER / "logs" / "install.log"),
        "HF_HOME": str(ROOT / "models"),
        "HF_HUB_CACHE": str(ROOT / "models" / "hub"),
        "HUGGINGFACE_HUB_CACHE": str(ROOT / "models" / "hub"),
        "PATH": str(ROOT / "audio") + os.pathsep + os.environ.get("PATH", ""),
    })


def setup():
    from backend import model_download as md
    from backend.launch_checks import _log_line
    from backend.device_fallback import build_kokoro
    from scripts.install_support import Reporter, make_progress, open_install_log

    log_path, written = open_install_log()
    rep = Reporter(lambda message: print(message, flush=True), log_path if written else None)
    try:
        rep.say("Getting the fast voices ready (about 100 MB).")
        md.install(include_chatterbox=False, progress=make_progress(rep))
        rep.say("Checking that Text2Audio can make audio on this computer.")
        import shutil
        if not shutil.which("ffmpeg") or not shutil.which("ffprobe"):
            raise RuntimeError("The included audio tools are missing")
        subprocess.run(["ffmpeg", "-version"], check=True, stdout=subprocess.DEVNULL,
                       stderr=subprocess.PIPE)
        build_kokoro("af_heart", 1, "cpu").synth_chunk_with_retry("Text2Audio is ready.")
        rep.say("Text2Audio is ready. Open the Text2Audio shortcut to get started.")
        return 0
    except (md.DownloadError, md.InstallBusy, md.DiskSpaceError) as exc:
        rep.say(str(exc))
        rep.say("Open Text2Audio Setup again to continue. It keeps the parts already downloaded.")
        return 1
    except Exception as exc:
        import traceback
        rep.raw(traceback.format_exc())
        if (getattr(exc, "winerror", None) in (577, 1260, 4551)
                or "application control policy" in str(exc).lower()):
            rep.say("Windows blocked a file Text2Audio needs. Keep Windows security on. "
                    "Share the setup log with Text2Audio support.")
        else:
            rep.say("Text2Audio couldn't check its audio tools. Run Setup again. "
                    "If it stops here again, share the setup log with Text2Audio support.")
        return 1
    finally:
        rep.say(_log_line(log_path, written and rep.log_ok))


def remove_books(library):
    def is_link(path):
        status = path.lstat()
        return (stat.S_ISLNK(status.st_mode) or
                bool(getattr(status, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT))

    if not library.is_dir() or any(is_link(path) for path in (library, library.parent)):
        return
    for book in library.iterdir():
        if not re.fullmatch(r"[a-f0-9]{10}", book.name) or is_link(book) or not book.is_dir():
            continue
        manifest = book / "manifest.json"
        if not manifest.is_file() or is_link(manifest):
            continue
        try:
            meta = json.loads(manifest.read_text(encoding="utf-8"))
        except (UnicodeError, ValueError):
            continue
        if not isinstance(meta, dict) or meta.get("id") != book.name:
            continue
        wav = book / "wav"
        names = meta.get("wavFiles")
        if isinstance(names, list) and wav.is_dir() and not is_link(wav):
            for name in names:
                if isinstance(name, str) and re.fullmatch(r"wav[/\\]chapter_\d{3,}\.wav", name):
                    (wav / name.replace("\\", "/").split("/")[-1]).unlink(missing_ok=True)
            if not any(wav.iterdir()):
                wav.rmdir()
        if meta.get("coverFile") == "cover.jpg":
            (book / "cover.jpg").unlink(missing_ok=True)
        for name in ("book.m4b", "manifest.json"):
            (book / name).unlink(missing_ok=True)
        if not any(book.iterdir()):
            book.rmdir()


def main():
    if sys.argv[1:] == ["remove-books"]:
        remove_books(USER / "library")
        return 0
    configure()
    if sys.argv[1:] == ["setup"]:
        return setup()
    from server import main as start
    print("Text2Audio opens in your browser. Keep this window open while you listen.")
    start()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
