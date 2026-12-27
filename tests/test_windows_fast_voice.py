from types import SimpleNamespace

import numpy as np

from backend import model_download as md, offline
from backend.device_fallback import build_kokoro, resolve_device
from backend.render import chunk_cache_key
from pipeline.onnx_synth import OnnxSynthesizer
from pipeline.synth import PRESET_VOICES


def test_fast_profile_never_requires_the_spacy_model(monkeypatch, tmp_path):
    env = {"T2A_FAST_ENGINE": "onnx", "HF_HOME": str(tmp_path)}

    def language_not_used():
        raise AssertionError("spaCy model should never be checked in the Windows fast profile")

    monkeypatch.setattr(md, "language_ready", language_not_used)
    monkeypatch.setattr(md, "repo_ready", lambda root, repo: repo == md.ONNX_REPO)
    assert md.models_ready(env=env)
    assert offline.models_cached(env)
    assert {f.rel for f in md.MANIFEST[md.ONNX_REPO][1]} == {
        md.ONNX_MODEL, *(f"voices/{voice}.bin" for voice in PRESET_VOICES)
    }


def test_four_gigabyte_pc_gets_the_processor_voice(monkeypatch, tmp_path):
    from backend import hardware
    import pipeline.onnx_synth

    settings = tmp_path / "settings.json"
    hardware.write_settings(settings, hardware._report("NVIDIA 4 GB", 4, "nvidia-smi", free_vram_gb=3))
    decision = resolve_device({}, settings_path=settings)
    assert decision.device == "cpu" and not decision.studio

    monkeypatch.setenv("T2A_FAST_ENGINE", "onnx")
    monkeypatch.setattr(pipeline.onnx_synth, "OnnxSynthesizer", lambda *args: args)
    assert build_kokoro(decision.default_voice, 1, decision.device) == ("af_heart", "a", 1.0)
    assert chunk_cache_key("af_heart", 1, "Hello")["engine"] == "kokoro-onnx"


def test_phonemes_over_the_graph_limit_are_all_rendered():
    calls = []

    class Session:
        def run(self, outputs, inputs):
            calls.append(inputs)
            return [np.ones((1, 200), dtype=np.float32)]

    synth = OnnxSynthesizer.__new__(OnnxSynthesizer)
    synth.pronouncer = SimpleNamespace(phonemize=lambda text: ["a" * 511 + "bbb"])
    synth.british = False
    synth.vocab = {"a": 1, "b": 2}
    synth.session = Session()
    synth.styles = np.zeros((510, 256), dtype=np.float32)
    synth.speed = 1.1
    audio = synth.synth_chunk("Long input")
    assert len(calls) == 2
    assert [int(i) for call in calls for i in call["input_ids"][0, 1:-1]] == [1] * 511 + [2] * 3
    assert audio.size > 400


def test_windows_setup_keeps_studio_off_even_on_a_capable_pc(monkeypatch, tmp_path):
    import importlib.util
    import os
    import sys
    from pathlib import Path

    source = Path(__file__).resolve().parents[1] / "windows" / "windows_app.py"
    spec = importlib.util.spec_from_file_location("windows_app", source)
    installer = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(installer)
    monkeypatch.setattr(installer, "APP", tmp_path)
    monkeypatch.chdir(tmp_path)
    monkeypatch.setattr("sys.path", sys.path.copy())
    monkeypatch.setattr("os.environ", os.environ.copy())
    monkeypatch.setenv("T2A_DEVICE", "cuda")
    monkeypatch.delenv("T2A_SETUP_CPU_ONLY", raising=False)
    installer.configure()

    def unexpected_gpu_check(*args, **kwargs):
        raise AssertionError("Windows Setup must not check or install Studio")

    decision = resolve_device(torch_module=SimpleNamespace(cuda=SimpleNamespace(
        is_available=unexpected_gpu_check)))
    assert decision.device == "cpu" and not decision.studio
    assert "This Windows Setup" in decision.reason
    assert not hasattr(installer, "install_studio")


def test_windows_setup_leaves_legacy_shortcut_and_removes_only_owned_files():
    from pathlib import Path

    windows = Path(__file__).resolve().parents[1] / "windows"
    setup = (windows / "setup.nsi").read_text(encoding="utf-8")
    assert '$DESKTOP\\Text2Audio.lnk' not in setup
    assert "RMDir /r" not in setup
    assert '$1 <> 0x10' in setup
    assert "GetFullPathNameW" in setup
    assert 'CheckOwnership' in setup
    assert '!insertmacro RemovePayload' in setup
    readme = (windows.parent / "README.md").read_text(encoding="utf-8")
    assert "Open **Text2Audio (Windows)** from Start" in readme


def test_removing_books_leaves_unrelated_files_and_legacy_books(tmp_path):
    import importlib.util
    from pathlib import Path

    source = Path(__file__).resolve().parents[1] / "windows" / "windows_app.py"
    spec = importlib.util.spec_from_file_location("windows_app", source)
    installer = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(installer)
    library = tmp_path / "new"
    book = library / "abcdef0123"
    book.mkdir(parents=True)
    (book / "manifest.json").write_text(
        '{"id":"abcdef0123","coverFile":"cover.jpg",'
        '"wavFiles":["wav/chapter_001.wav","../legacy.m4b"]}')
    wav = book / "wav"
    wav.mkdir()
    (wav / "chapter_001.wav").write_bytes(b"finished chapter")
    (wav / "chapter_002.wav").write_bytes(b"unrelated recording")
    (book / "book.m4b").write_bytes(b"finished")
    (book / "cover.jpg").write_bytes(b"cover")
    extra = book / "manuscript.txt"
    extra.write_bytes(b"keep me")
    legacy = tmp_path / "legacy.m4b"
    legacy.write_bytes(b"older book")

    installer.remove_books(library)

    assert not (book / "book.m4b").exists()
    assert not (book / "cover.jpg").exists()
    assert not (book / "manifest.json").exists()
    assert not (wav / "chapter_001.wav").exists()
    assert (wav / "chapter_002.wav").read_bytes() == b"unrelated recording"
    assert extra.read_bytes() == b"keep me"
    assert legacy.read_bytes() == b"older book"


def test_removing_books_preserves_covers_the_manifest_does_not_claim(tmp_path):
    import importlib.util
    import json
    from pathlib import Path

    source = Path(__file__).resolve().parents[1] / "windows" / "windows_app.py"
    spec = importlib.util.spec_from_file_location("windows_app", source)
    installer = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(installer)
    covers = []
    for book_id, extra in (
        ("abcde00001", {}),
        ("abcde00002", {"coverFile": None}),
        ("abcde00003", {"coverFile": "other.jpg"}),
    ):
        book = tmp_path / book_id
        book.mkdir()
        (book / "manifest.json").write_text(json.dumps({"id": book_id, **extra}), encoding="utf-8")
        (book / "book.m4b").write_bytes(b"finished")
        cover = book / "cover.jpg"
        cover.write_bytes(b"personal cover")
        covers.append(cover)

    installer.remove_books(tmp_path)

    for cover in covers:
        assert cover.read_bytes() == b"personal cover"
        assert not (cover.parent / "book.m4b").exists()
        assert not (cover.parent / "manifest.json").exists()


def test_windows_setup_stages_copyleft_and_voice_notices():
    from pathlib import Path

    windows = Path(__file__).resolve().parents[1] / "windows"
    notices = windows / "notices"
    source = (notices / "SOURCE-AND-NOTICES.txt").read_text(encoding="utf-8")
    for item in ("ffmpeg-9.0.3.tar.xz", "4870adfa25b1a32b4361592f1be8a40337c58d6c",
                 "phonemizer-fork", "libsndfile", "num2words", "Misaki", "1939ad2a"):
        assert item in source
    for licence in ("GPL-3.0.txt", "LGPL-2.1.txt", "Apache-2.0.txt", "espeakng-loader-MIT.txt"):
        assert (notices / licence).stat().st_size > 500
    build = (windows / "build.ps1").read_text(encoding="utf-8")
    assert "'notices'" in build
    assert "'BUILD-CONFIG.txt'" in build

def test_windows_setup_uses_source_built_audio_and_designated_crt():
    from pathlib import Path

    windows = Path(__file__).resolve().parents[1] / "windows"
    build = (windows / "build.ps1").read_text(encoding="utf-8")
    assert "/GyanD/" not in build
    assert "libsndfile_x64.dll" in build
    assert "Microsoft.VC143.CRT" in build
    assert "VC_redist.x64-14.52" not in build
    assert "'Audio-Sources'" in build
    profile = (windows / "ffmpeg-profile.sh").read_text(encoding="utf-8")
    assert "--disable-autodetect" in profile
    assert "--disable-network" in profile
    assert "mp3_mf" in profile and "libmp3lame" not in profile
    audio_build = (windows / "build-audio-tools.ps1").read_text(encoding="utf-8")
    assert "-DENABLE_EXTERNAL_LIBS=OFF" in audio_build
    assert "-DENABLE_MPEG=OFF" in audio_build

def test_windows_setup_uses_the_system_mp3_encoder(monkeypatch, tmp_path):
    import zipfile
    from pathlib import Path
    from backend import quality

    class Library:
        def get(self, _):
            return {"wavKept": True, "wavFiles": ["one.wav"], "chapters": [{"title": "Chapter One"}]}

        def new_dir(self, _):
            return tmp_path

    def fake_ffmpeg(args):
        output = Path(args[-1])
        if output.suffix == ".wav":
            assert args[args.index("-c:a") + 1] == "pcm_s16le"
            assert args[args.index("-ac") + 1] == "2"
            output.write_bytes(b"normalized")
            return
        assert "-af" not in args
        assert Path(args[args.index("-i") + 1]).read_bytes() == b"normalized"
        assert args[args.index("-c:a") + 1] == "mp3_mf"
        assert args[args.index("-b:a") + 1] == "192k"
        assert args[args.index("-write_xing") + 1] == "0"
        output.write_bytes(b"fixture")

    monkeypatch.setenv("T2A_WINDOWS_SETUP", "1")
    monkeypatch.setattr(quality, "_run", fake_ffmpeg)
    archive = Path(quality.build_chapter_export(Library(), "book", "acx-review"))
    try:
        with zipfile.ZipFile(archive) as result:
            assert result.read("001_Chapter_One.mp3") == b"fixture"
    finally:
        archive.unlink()

def test_quality_checks_only_the_audio_when_a_book_has_cover_art(monkeypatch):
    from types import SimpleNamespace
    from backend import quality

    monkeypatch.setattr(quality, "_run", lambda _: SimpleNamespace(
        stdout='{"streams":[{"codec_type":"video"},{"codec_type":"audio","codec_name":"aac"}]}'
    ))

    def measure(args, **_):
        assert args[args.index("-map") + 1] == "0:a:0"
        return SimpleNamespace(stderr="mean_volume: -23.5 dB\nmax_volume: -4.0 dB")

    monkeypatch.setattr(quality.subprocess, "run", measure)
    result = quality.inspect_audio("covered-book.m4b")
    assert result["codec"] == "aac"
    assert result["meanDb"] == -23.5
    assert result["peakDb"] == -4.0


def test_bytecode_cleanup_compares_folder_attributes_as_numbers():
    from pathlib import Path

    setup = (Path(__file__).resolve().parents[1] / "windows" / "setup.nsi").read_text(encoding="utf-8")
    guard = setup.split("!macro BeginBytecodeDirectory", 1)[1].split("!macroend", 1)[0]
    assert "IntOp $1 $1 & 0x410" in guard
    assert "${If} $1 = 0x10" in guard


def test_setup_does_not_write_python_bytecode():
    from pathlib import Path

    setup = (Path(__file__).resolve().parents[1] / "windows" / "setup.nsi").read_text(encoding="utf-8")
    assert setup.count(r'python.exe" -B "$INSTDIR\app\windows_app.py"') == 2
    assert setup.count("python.exe\" '-B \"$INSTDIR\\app\\windows_app.py\"'") == 2


def test_removal_manifest_lists_only_bytecode_for_shipped_python_sources(tmp_path):
    import shutil
    import subprocess
    from pathlib import Path

    import pytest

    powershell = shutil.which("pwsh") or shutil.which("powershell")
    if not powershell:
        pytest.skip("PowerShell is required to generate the Windows payload manifest")
    payload = tmp_path / "payload"
    for relative in (
        "app/backend/shipped.py", "python/Lib/site-packages/package.py",
        "app/backend/__pycache__/unrelated.cpython-313.pyc", "user/data/helper.py",
        "application/other.py",
    ):
        file = payload / relative
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text("", encoding="utf-8")
    script = Path(__file__).resolve().parents[1] / "windows" / "payload-manifest.ps1"
    output = tmp_path / "payload.nsh"
    subprocess.run(
        [powershell, "-NoProfile", "-File", str(script), "-Payload", str(payload),
         "-Output", str(output), "-CacheTag", "cpython-313", "-CacheMagic", "01020304"],
        check=True, capture_output=True, text=True,
    )
    manifest = output.read_text(encoding="utf-8-sig")
    for index in range(4):
        assert f"!define PYTHON_MAGIC_{index} 0x0{index + 1}" in manifest
    cache_cleanup = manifest.split("!macro RemoveBytecode\n", 1)[1].split("!macroend", 1)[0]
    expected_lines = []
    for folder, source in (
        (r"app\backend", "shipped"), (r"python\Lib\site-packages", "package"),
    ):
        cache = f"$INSTDIR\\{folder}\\__pycache__"
        expected_lines.append(f'!insertmacro BeginBytecodeDirectory "{cache}"')
        for optimization in ("", ".opt-1", ".opt-2"):
            expected_lines.append(
                f'!insertmacro RemoveBytecodeFile "{cache}\\{source}.cpython-313{optimization}.pyc"'
            )
        expected_lines.append(f'!insertmacro EndBytecodeDirectory "{cache}"')
    assert sorted(line.strip() for line in cache_cleanup.splitlines()) == sorted(expected_lines)
    assert "unrelated.cpython-313.pyc" not in manifest
    assert r'!insertmacro RemoveFile "$INSTDIR\app\backend\shipped.py"' in manifest
    assert "RMDir /r" not in cache_cleanup
