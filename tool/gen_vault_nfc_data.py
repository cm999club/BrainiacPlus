# Generates lib/features/ai_assistant/vault/vault_nfc_data.dart: the
# canonical decompositions, combining classes and composition exclusions that
# NFC needs (UAX #15), from Python's own unicodedata. No download: the data
# ships with Python. Run from the repository root:
#
#   python3 -I tool/gen_vault_nfc_data.py > lib/features/ai_assistant/vault/vault_nfc_data.dart
#
# The output is already as `dart format` leaves it. Hangul syllables are left
# out on purpose: NFC composes and decomposes them by arithmetic
# (vault_nfc.dart).
import unicodedata, sys
SB, SC = 0xAC00, 11172
dec = []; ccc = {}; excl = []
for cp in range(0x110000):
    if SB <= cp < SB + SC or 0xD800 <= cp <= 0xDFFF: continue
    c = chr(cp)
    k = unicodedata.combining(c)
    if k: ccc[cp] = k
    d = unicodedata.decomposition(c)
    if d and not d.startswith('<'):
        parts = [int(x, 16) for x in d.split()]
        dec.append([cp] + parts)
        if len(parts) == 2 and unicodedata.normalize('NFC', c) != c:
            excl.append(cp)
ranges = []
for cp in sorted(ccc):
    if ranges and cp == ranges[-1][1] + 1 and ccc[cp] == ranges[-1][2]:
        ranges[-1][1] = cp
    else:
        ranges.append([cp, cp, ccc[cp]])
def h(x): return '%X' % x
dec_s = ';'.join(' '.join(h(x) for x in e) for e in dec)
ccc_s = ';'.join((h(a) if a == b else h(a) + '-' + h(b)) + ' ' + h(k) for a, b, k in ranges)
excl_s = ';'.join(h(x) for x in excl)
def chunk(s, width=70):
    out = []; line = ''
    for tok in s.split(';'):
        piece = tok + ';'
        if len(line) + len(piece) > width:
            out.append(line); line = ''
        line += piece
    if line: out.append(line)
    out[-1] = out[-1].rstrip(';')
    return out
def emit(name, s, doc, last=False):
    print('/// ' + doc)
    print('const String %s =' % name)
    lines = chunk(s)
    for i, l in enumerate(lines):
        end = ';' if i == len(lines) - 1 else ''
        print("    '%s'%s" % (l, end))
    if not last:
        print()
print('// GENERATED from Python %s unicodedata (Unicode %s): do not edit by hand.' % (sys.version.split()[0], unicodedata.unidata_version))
print('// Regenerate with tool/gen_vault_nfc_data.py.')
print()
print("part of 'vault_nfc.dart';")
print()
emit('_decompositions', dec_s, 'Canonical decompositions: `code point` then its parts, hexadecimal.')
emit('_combiningClasses', ccc_s, 'Canonical combining classes other than 0: `first[-last] class`, hexadecimal.')
emit('_compositionExclusions', excl_s, 'Two-part decompositions that never recompose (composition exclusions).', last=True)
