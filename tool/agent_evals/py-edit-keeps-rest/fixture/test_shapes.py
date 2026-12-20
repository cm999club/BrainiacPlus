import math
import unittest

from shapes import circle_area, describe, square_area_30


class ShapesTest(unittest.TestCase):
    def test_circle(self):
        self.assertAlmostEqual(circle_area(radius=2), math.pi * 4)

    def test_describe(self):
        self.assertEqual(describe(1), "circle of area 3.14")

    def test_squares_still_there(self):
        self.assertEqual(square_area_30(3), 9)


if __name__ == "__main__":
    unittest.main()
