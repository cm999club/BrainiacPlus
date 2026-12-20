# Pass: the rename is done, every other function survived, tests green.
set -e
for i in $(seq 1 30); do
  grep -q "def square_area_$i(side):" shapes.py || { echo "square_area_$i lost"; exit 1; }
done
grep -q "def circle_area(radius)" shapes.py || { echo "not renamed"; exit 1; }
python3 -m unittest -q test_shapes
