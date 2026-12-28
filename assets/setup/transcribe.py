"""One WAV to text with whisper.cpp (pywhispercpp), for BrainiacPlus.

Takes whisper-cli's flags, so the app calls both the same way:
transcribe.py -m <model> -f <wav> -l <language> [-nt] [--no-prints]
Only the transcript goes to stdout, in UTF-8.
"""

import argparse
import sys

from pywhispercpp.model import Model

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
print(" ".join(s.text.strip() for s in model.transcribe(args.wav, language=args.language)))
