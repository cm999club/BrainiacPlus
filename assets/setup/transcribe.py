"""One WAV to text with whisper.cpp (pywhispercpp), for BrainiacPlus.

Takes whisper-cli's flags, so the app calls both the same way:
transcribe.py -m <model> -f <wav> -l <language> [-nt] [--no-prints]
Only the transcript goes to stdout, in UTF-8.
"""

import argparse
import sys
import wave

import numpy as np
from pywhispercpp.model import Model

RATE = 16000


def samples(path):
    """The WAV at whisper's 16 kHz, mono.

    pywhispercpp reads only 16 kHz by itself and looks for a system ffmpeg
    for the rest, which a new computer does not have.
    """
    with wave.open(path, "rb") as wav:
        if wav.getsampwidth() != 2:
            raise SystemExit("the WAV must be 16-bit")
        rate, channels = wav.getframerate(), wav.getnchannels()
        raw = wav.readframes(wav.getnframes())
    audio = np.frombuffer(raw, dtype="<i2").astype(np.float32) / 32768
    audio = audio.reshape(-1, channels).mean(axis=1)
    size = round(len(audio) * RATE / rate)
    if rate != RATE and size:
        spectrum = np.fft.rfft(audio)
        audio = np.fft.irfft(spectrum[: size // 2 + 1], size) * (size / len(audio))
    return np.ascontiguousarray(audio, dtype=np.float32)


flags = argparse.ArgumentParser(add_help=False, allow_abbrev=False)
flags.add_argument("-m", dest="model", required=True)
flags.add_argument("-f", dest="wav", required=True)
flags.add_argument("-l", dest="language", default="it")
args, _ = flags.parse_known_args()

model = Model(
    args.model,
    redirect_whispercpp_logs_to=None,
    print_progress=False,
    print_realtime=False,
)
sys.stdout.reconfigure(encoding="utf-8")
heard = model.transcribe(samples(args.wav), language=args.language)
print(" ".join(s.text.strip() for s in heard))
