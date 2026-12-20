# Pass: the tests are green and the test file is the one we gave.
set -e
cmp -s test_calc.py "$EVAL_FIXTURE/test_calc.py" || { echo "test file changed"; exit 1; }
python3 -m unittest -q test_calc
