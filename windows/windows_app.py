"""Set up or start the destination-owned Windows copy."""
from dataclasses import replace
import os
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


def install_studio(rep, hardware, md):
    if os.environ.get("T2A_SETUP_CPU_ONLY") == "1":
        hardware.write_settings(SETTINGS, hardware._report(None, None, "none"))
        rep.say("The fast voices will run on your processor.")
        return
    pre = hardware.detect_gpu()
    rep.say(pre.message)
    if not pre.usable:
        hardware.write_settings(SETTINGS, pre)
        return
    ready = hardware.detect_gpu(post_install=True)
    if ready.usable and md.repo_ready(md.hub_cache(), md.CHATTERBOX_REPO):
        hardware.write_settings(SETTINGS, ready)
        return
    hardware.write_settings(SETTINGS, replace(pre, usable=False,
                            message="The fast voices are ready. Run Setup to add the studio voice."))
    rep.say("Adding the studio voice for your graphics card. This is a large one-time download.")
    pip = [sys.executable, "-m", "pip", "--isolated", "--disable-pip-version-check",
           "--cache-dir", str(ROOT / "downloads"), "install", "--no-input",
           "--no-build-isolation", "--resume-retries", "5"]
    try:
        subprocess.run(pip + ["--index-url", "https://download.pytorch.org/whl/cu124",
                              "torch==2.6.0", "torchaudio==2.6.0"], check=True)
        subprocess.run(pip + ["--index-url", "https://pypi.org/simple", "chatterbox-tts==0.1.7"],
                       check=True)
        post = hardware.detect_gpu(post_install=True)
        if post.usable:
            from scripts.install_support import make_progress
            md.install(include_chatterbox=True, progress=make_progress(rep))
        hardware.write_settings(SETTINGS, post)
        rep.say(post.message)
    except (OSError, subprocess.SubprocessError, md.DiskSpaceError, md.DownloadError, md.InstallBusy) as exc:
        rep.raw(str(exc))
        rep.say("The fast voices are ready. To finish adding the studio voice, run Setup again.")


def setup():
    from backend import hardware, model_download as md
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
        install_studio(rep, hardware, md)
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


def main():
    configure()
    if sys.argv[1:] == ["setup"]:
        return setup()
    from server import main as start
    print("Text2Audio opens in your browser. Keep this window open while you listen.")
    start()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
