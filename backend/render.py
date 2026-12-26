"""Orchestrate the TTS pipeline into a finished audiobook + manifest."""
import datetime
import os
import shutil
import subprocess

import numpy as np
import soundfile as sf

from pipeline.parse import parse_chapters
from pipeline.chunk import chunk_paragraphs
from pipeline.synth import Synthesizer, PRESET_VOICES, SAMPLE_RATE
from pipeline.synth import SENTENCE_GAP, PARAGRAPH_GAP
from pipeline.assemble import write_wav, build_m4b, DEFAULT_BITRATE
from pipeline.normalize import normalize_text
from pipeline.clone_synth import ClonedSynthesizer, NeuralSynthesizer
from pipeline.engines import DEFAULT_ENGINE, STUDIO_VOICES

WAV_SUBDIR = "wav"


class RenderCancelled(Exception):
    """Raised when the user cancels a background render."""


def _default_synth_factory(voice_id, speed):
    return Synthesizer(voice=voice_id, lang_code=PRESET_VOICES[voice_id], speed=float(speed))


class UnknownVoiceError(ValueError):
    """voice id is neither a preset nor a valid stored clone.

    The API boundary maps this to HTTP 422."""

    def __init__(self, voice_id):
        super().__init__(voice_id)
        self.voice_id = voice_id


def engine_for(voice_id) -> str:
    """Which engine narrates this voice: Kokoro presets, otherwise the neural engine."""
    if voice_id in PRESET_VOICES:
        return "kokoro"
    if voice_id in STUDIO_VOICES:
        return STUDIO_VOICES[voice_id]["engine"]
    return DEFAULT_ENGINE


def chunk_cache_key(voice_id, speed, text) -> dict:
    """Cache key for one narrated chunk.

    Kokoro keeps the 1.4 key, so existing Kokoro caches stay valid. Neural voices
    include the engine and a new version: a 1.4 clone was narrated by F5-TTS
    (CC-BY-NC-4.0), and that audio must never be reused for a 1.5 render of the
    same voice id."""
    engine = engine_for(voice_id)
    if engine == "kokoro":
        if os.environ.get("T2A_FAST_ENGINE") == "onnx":
            return {"version": 1, "engine": "kokoro-onnx", "voice": voice_id,
                    "speed": float(speed), "text": text}
        return {"version": 1, "voice": voice_id, "speed": float(speed), "text": text}
    return {"version": 2, "engine": engine, "voice": voice_id, "speed": float(speed),
            "text": text}


def validate_voice(voice_id, voice_store) -> None:
    """Raise UnknownVoiceError unless voice_id is a preset, a studio voice or a stored clone."""
    if voice_id in PRESET_VOICES or voice_id in STUDIO_VOICES:
        return
    if voice_store.get(voice_id) is None:
        raise UnknownVoiceError(voice_id)


def resolve_synthesizer(voice_id, speed, voice_store, factory=_default_synth_factory):
    """Return a ready synthesizer for voice_id.

    Kokoro preset -> in-process Kokoro; studio voice or clone -> the neural engine
    (Chatterbox) in its worker. Raises UnknownVoiceError (never KeyError) otherwise.
    """
    if voice_id in PRESET_VOICES:
        return factory(voice_id, speed)
    if voice_id in STUDIO_VOICES:
        return NeuralSynthesizer(voice=voice_id, speed=float(speed))
    meta = voice_store.get(voice_id)
    if meta is None:
        raise UnknownVoiceError(voice_id)
    return ClonedSynthesizer(voice_store.ref_path(voice_id), meta.get("refText", ""), float(speed))


def _wav_dir(library, job_id: str) -> str:
    d = os.path.join(library.new_dir(job_id), WAV_SUBDIR)
    os.makedirs(d, exist_ok=True)
    return d


def _chapter_meta(chapter_wavs):
    meta, start = [], 0
    for title, wp in chapter_wavs:
        info = sf.info(wp)
        dur = int(round(info.frames / info.samplerate * 1000))
        meta.append({"title": title, "startMs": start, "endMs": start + dur})
        start += dur
    return meta


def _convert_cover(source, destination):
    if os.environ.get("T2A_WINDOWS_SETUP") == "1":
        with open(source, "rb") as cover:
            png = cover.read(8) == b"\x89PNG\r\n\x1a\n"
        if png:
            # PNG uses the Windows inbox image decoder. The small FFmpeg build
            # can handle JPEG and WebP without an external compression library.
            command = (
                "$ErrorActionPreference = 'Stop'; "
                "Add-Type -AssemblyName System.Drawing; "
                "$cover = [Drawing.Image]::FromFile($env:T2A_COVER_INPUT); "
                "try { $cover.Save($env:T2A_COVER_OUTPUT, [Drawing.Imaging.ImageFormat]::Jpeg) } "
                "finally { $cover.Dispose() }"
            )
            subprocess.run(
                [os.path.join(os.environ["SystemRoot"], "System32", "WindowsPowerShell", "v1.0", "powershell.exe"),
                 "-NoProfile", "-NonInteractive", "-Command", command],
                env={**os.environ, "T2A_COVER_INPUT": source, "T2A_COVER_OUTPUT": destination},
                check=True, capture_output=True, text=True,
            )
            return
    subprocess.run(["ffmpeg", "-y", "-i", source, "-frames:v", "1", destination],
                   check=True, capture_output=True, text=True)


def render_audiobook(*, book_text, voice, speed, title, author, cover_path,
                     library, job_id, emit, synth_factory=_default_synth_factory,
                     custom_rules=None, cancelled=lambda: False, chunk_cache=None) -> dict:
    chapters = parse_chapters(book_text, default_title=title or "Audiobook")
    workdir = library.new_dir(job_id)
    try:
        return _render_into(workdir, chapters, voice=voice, speed=speed, title=title,
                            author=author, cover_path=cover_path, library=library,
                            job_id=job_id, emit=emit, synth_factory=synth_factory,
                            custom_rules=custom_rules, cancelled=cancelled,
                            chunk_cache=chunk_cache)
    except Exception:
        shutil.rmtree(workdir, ignore_errors=True)
        raise


def _render_into(workdir, chapters, *, voice, speed, title, author, cover_path,
                 library, job_id, emit, synth_factory, custom_rules=None,
                 cancelled=lambda: False, chunk_cache=None) -> dict:
    synth = synth_factory(voice, float(speed))
    wav_dir = _wav_dir(library, job_id)

    n = len(chapters)
    prepared = [(ch, chunk_paragraphs(normalize_text(ch.text, custom_rules))) for ch in chapters]
    total_chunks = max(1, sum(len(p) for _, paragraphs in prepared for p in paragraphs))
    completed_chunks = 0
    chapter_wavs = []
    wav_files = []
    try:
        for i, (ch, paragraphs) in enumerate(prepared):
            if cancelled():
                raise RenderCancelled("render cancelled")
            emit({"type": "progress", "chapterIndex": i, "chapterCount": n,
                  "chapterTitle": ch.title,
                  "percent": round(completed_chunks / total_chunks * 90)})
            rel = os.path.join(WAV_SUBDIR, f"chapter_{i + 1:03d}.wav")
            wav_path = os.path.join(workdir, rel)
            if hasattr(synth, "synth_chunk_with_retry"):
                wrote_audio = False
                with sf.SoundFile(wav_path, mode="w", samplerate=SAMPLE_RATE,
                                  channels=1, subtype="PCM_16") as wav:
                    for pi, paragraph in enumerate(paragraphs):
                        for ci, chunk in enumerate(paragraph):
                            if cancelled():
                                raise RenderCancelled("render cancelled")
                            if wrote_audio:
                                gap = PARAGRAPH_GAP if ci == 0 and pi > 0 else SENTENCE_GAP
                                wav.write(np.zeros(int(gap * SAMPLE_RATE), dtype=np.float32))
                            cache_key = chunk_cache_key(voice, speed, chunk)
                            audio = chunk_cache.get(cache_key) if chunk_cache else None
                            if audio is None:
                                audio = synth.synth_chunk_with_retry(chunk)
                                if chunk_cache:
                                    chunk_cache.put(cache_key, audio)
                            wav.write(audio)
                            wrote_audio = True
                            completed_chunks += 1
                            emit({"type": "progress", "chapterIndex": i,
                                  "chapterCount": n, "chapterTitle": ch.title,
                                  "chunksDone": completed_chunks,
                                  "chunkCount": total_chunks,
                                  "percent": round(completed_chunks / total_chunks * 90)})
                    if not wrote_audio:
                        wav.write(np.zeros(int(0.5 * SAMPLE_RATE), dtype=np.float32))
            else:
                # Compatibility for third-party/testing synthesizers implementing
                # only the former chapter-at-once interface.
                audio = synth.synth_paragraphs(paragraphs)
                if len(audio) == 0:
                    audio = np.zeros(int(0.5 * SAMPLE_RATE), dtype=np.float32)
                write_wav(audio, wav_path)
                completed_chunks += sum(len(p) for p in paragraphs)
            chapter_wavs.append((ch.title, os.path.join(workdir, rel)))
            wav_files.append(rel)
    finally:
        # Deterministically tear down the synthesizer (e.g. the engine subprocess)
        # rather than waiting for garbage collection.
        if hasattr(synth, "close"):
            synth.close()

    cover_dest = None
    if cover_path:
        cover_dest = os.path.join(workdir, "cover.jpg")
        _convert_cover(cover_path, cover_dest)
        if os.path.abspath(cover_path) != os.path.abspath(cover_dest):
            try:
                os.remove(cover_path)
            except OSError:
                pass

    if cancelled():
        raise RenderCancelled("render cancelled")
    emit({"type": "progress", "chapterIndex": n - 1, "chapterCount": n,
          "chapterTitle": "Assembling audiobook", "percent": 92})
    out = library.audio_path(job_id)
    build_m4b(chapter_wavs, out, book_title=title or None, author=author or None,
              cover=cover_dest, master=True, bitrate=DEFAULT_BITRATE)

    chapters_meta = _chapter_meta(chapter_wavs)
    total_ms = chapters_meta[-1]["endMs"] if chapters_meta else 0

    manifest = {
        "id": job_id, "title": title or "Audiobook", "author": author or "",
        "voice": voice, "speed": float(speed),
        "created": datetime.datetime.now().isoformat(timespec="seconds"),
        "durationSeconds": round(total_ms / 1000, 1), "sizeBytes": os.path.getsize(out),
        "chapters": chapters_meta, "coverFile": "cover.jpg" if cover_dest else None,
        "wavKept": True, "wavFiles": wav_files, "bitrate": DEFAULT_BITRATE, "mastered": True,
        "engine": engine_for(voice),
    }
    library.save_manifest(job_id, manifest)
    emit({"type": "done", "libraryId": job_id, "percent": 100})
    return manifest


def remaster(library, id, *, bitrate=DEFAULT_BITRATE, master=True) -> dict:
    m = library.get(id)
    if m is None:
        raise FileNotFoundError(f"no such audiobook: {id}")
    if not m.get("wavKept") or not m.get("wavFiles"):
        raise ValueError("source audio was purged; re-render required to re-master")
    workdir = library.new_dir(id)
    chapter_wavs = [(c["title"], os.path.join(workdir, rel))
                    for c, rel in zip(m["chapters"], m["wavFiles"])]
    out = library.audio_path(id)
    build_m4b(chapter_wavs, out, book_title=m["title"] or None, author=m["author"] or None,
              cover=os.path.join(workdir, m["coverFile"]) if m.get("coverFile") else None,
              master=master, bitrate=bitrate)
    m["bitrate"] = bitrate
    m["mastered"] = master
    m["sizeBytes"] = os.path.getsize(out)
    library.save_manifest(id, m)
    return m


def purge_wavs(library, id) -> dict:
    m = library.get(id)
    if m is None:
        raise FileNotFoundError(f"no such audiobook: {id}")
    shutil.rmtree(os.path.join(library.new_dir(id), WAV_SUBDIR), ignore_errors=True)
    m["wavKept"] = False
    m["wavFiles"] = []
    library.save_manifest(id, m)
    return m


def retag_audio(library, id, title: str, author: str) -> None:
    """Update container tags without re-encoding audio or losing chapters."""
    source = library.audio_path(id)
    if not os.path.isfile(source):
        raise FileNotFoundError(source)
    temp = source + ".retag.m4b"
    cmd = ["ffmpeg", "-y", "-i", source, "-map", "0:a", "-map", "0:v?", "-map_metadata", "0",
           "-metadata", f"title={title}", "-metadata", f"artist={author}",
           "-codec", "copy", temp]
    try:
        subprocess.run(cmd, check=True, capture_output=True, text=True)
        os.replace(temp, source)
    finally:
        if os.path.exists(temp):
            os.remove(temp)
