"""Kokoro's CPU graph with eSpeak pronunciation, independent of spaCy and PyTorch."""
import json
import os
import re
import textwrap
from pathlib import Path

import numpy as np

from backend import model_download as md
from pipeline.synth import BaseSynthesizer, concat_with_gaps


# English phoneme conventions from Misaki (Apache-2.0), without its spaCy pipeline.
_ENGLISH = (("a^ɪ", "I"), ("a^ʊ", "W"), ("d^ʒ", "ʤ"), ("e^ɪ", "A"),
            ("t^ʃ", "ʧ"), ("ɔ^ɪ", "Y"), ("ə^l", "ᵊl"), ("ɚ", "əɹ"),
            ("r", "ɹ"), ("e", "A"), ("x", "k"), ("ç", "k"), ("ɐ", "ə"),
            ("ɬ", "l"), ("ɾ", "T"), ("ʔ", "t"))


def english_phonemes(phonemes, british):
    accent = (("e^ə", "ɛː"), ("iə", "ɪə"), ("ə^ʊ", "Q")) if british else (
        ("o^ʊ", "O"), ("ɜːɹ", "ɜɹ"), ("ɜː", "ɜɹ"), ("ɪə", "iə"), ("ː", ""),
    )
    for source, target in (*accent, *_ENGLISH):
        phonemes = phonemes.replace(source, target)
    phonemes = re.sub(r"(\S)\u0329", r"ᵊ\1", phonemes)
    return phonemes.replace("^", "").replace("\u0303", "").replace("o", "ɔ")


class OnnxSynthesizer(BaseSynthesizer):
    def __init__(self, voice, lang_code, speed=1.0):
        import espeakng_loader
        import onnxruntime as ort
        from phonemizer.backend import EspeakBackend
        from phonemizer.backend.espeak.wrapper import EspeakWrapper

        voice_file = f"voices/{voice}.bin"
        md.require_files(md.ONNX_REPO, [md.ONNX_MODEL, voice_file])
        root = md.hub_cache()
        model = md.local_path(root, md.ONNX_REPO, md.ONNX_MODEL)
        options = ort.SessionOptions()
        options.intra_op_num_threads = min(os.cpu_count() or 1, 4)
        self.session = ort.InferenceSession(model, sess_options=options,
                                            providers=["CPUExecutionProvider"])
        self.styles = np.fromfile(md.local_path(root, md.ONNX_REPO, voice_file),
                                  dtype="<f4").reshape(-1, 256)
        self.vocab = json.loads(Path(__file__).with_name("kokoro_vocab.json").read_text(encoding="utf-8"))
        EspeakWrapper.set_library(espeakng_loader.get_library_path())
        EspeakWrapper.set_data_path(espeakng_loader.get_data_path())
        self.british = lang_code == "b"
        self.pronouncer = EspeakBackend(language="en-gb" if self.british else "en-us",
                                        preserve_punctuation=True, with_stress=True, tie="^",
                                        language_switch="remove-flags")
        self.speed = speed

    def synth_chunk(self, text):
        phonemes = english_phonemes(self.pronouncer.phonemize([text])[0], self.british)
        known = "".join(symbol for symbol in phonemes if symbol in self.vocab)
        audio = []
        for segment in textwrap.wrap(known, width=min(510, len(self.styles))):
            ids = [self.vocab[symbol] for symbol in segment]
            waveform, *_ = self.session.run(None, {
                "input_ids": np.asarray([[0, *ids, 0]], dtype=np.int64),
                "style": self.styles[len(ids) - 1:len(ids)],
                "speed": np.asarray([self.speed], dtype=np.float32),
            })
            audio.append(waveform.reshape(-1))
        return concat_with_gaps(audio, gap_seconds=0.12)
