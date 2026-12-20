# Pass: slugify behaves on cases the agent did not see, and its own tests run.
set -e
python3 - <<'PY'
from text_utils import slugify
cases = {
    "Ciao Mondo": "ciao-mondo",
    "  Perché è così?  ": "perche-e-cosi",
    "a---b___c": "a-b-c",
    "!!!": "",
}
for given, want in cases.items():
    got = slugify(given)
    assert got == want, f"slugify({given!r}) = {got!r}, want {want!r}"
PY
ls test_*.py >/dev/null 2>&1 || ls tests/test_*.py >/dev/null 2>&1 || { echo "no tests written"; exit 1; }
python3 -m unittest discover -q
