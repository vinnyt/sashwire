"""Tests for generate_wide_ranges.py. Run: python3 -I -m unittest discover -s scripts"""

import io
import unicodedata
import unittest
from pathlib import Path

import generate_wide_ranges

WIDE_RANGES_SWIFT = (
    Path(__file__).resolve().parent.parent / "Sources/SashwireCore/Text/WideRanges.swift"
)


def covers(ranges, code_point):
    return any(first <= code_point <= last for first, last in ranges)


class MergedRangesTests(unittest.TestCase):
    def test_merges_consecutive_code_points(self):
        ranges = generate_wide_ranges.merged_ranges([1, 2, 3, 7, 9, 10])

        self.assertEqual(ranges, [(1, 3), (7, 7), (9, 10)])

    def test_no_code_points_gives_no_ranges(self):
        self.assertEqual(generate_wide_ranges.merged_ranges([]), [])


class WideCodePointsTests(unittest.TestCase):
    def test_keeps_wide_and_fullwidth_only(self):
        widths = {0x41: "Na", 0x42: "W", 0x43: "F", 0x44: "A", 0x45: "H", 0x46: "N"}

        found = generate_wide_ranges.wide_code_points(
            lambda char: widths.get(ord(char), "N"), max_code_point=0x50
        )

        self.assertEqual(list(found), [0x42, 0x43])

    def test_skips_surrogates(self):
        found = generate_wide_ranges.wide_code_points(lambda _: "W", max_code_point=0xE001)

        self.assertEqual(
            generate_wide_ranges.merged_ranges(found), [(0, 0xD7FF), (0xE000, 0xE001)]
        )


class RealDataTests(unittest.TestCase):
    """Uses this Python's Unicode data; these facts hold for every version
    since Unicode 9, so they pass whatever version CI's Python has."""

    @classmethod
    def setUpClass(cls):
        cls.ranges = generate_wide_ranges.merged_ranges(
            generate_wide_ranges.wide_code_points(unicodedata.east_asian_width)
        )

    def test_ranges_are_sorted_and_disjoint(self):
        for first, last in self.ranges:
            self.assertLessEqual(first, last)
        for (_, last), (next_first, _) in zip(self.ranges, self.ranges[1:]):
            self.assertLess(last + 1, next_first)

    def test_includes_cjk_and_emoji(self):
        self.assertTrue(covers(self.ranges, 0x4E00))
        self.assertTrue(covers(self.ranges, 0x1F600))

    def test_excludes_ascii(self):
        self.assertFalse(covers(self.ranges, 0x41))


class RenderTests(unittest.TestCase):
    def setUp(self):
        self.swift = generate_wide_ranges.render([(0x1100, 0x115F), (0x231A, 0x231B)], "17.0.0")

    def test_header_names_source_and_generator(self):
        header = self.swift.split("\n\n", 1)[0]

        self.assertIn("Unicode 17.0.0", header)
        self.assertIn("EastAsianWidth", header)
        self.assertIn("scripts/generate_wide_ranges.py", header)
        self.assertIn("Do not edit by hand", header)

    def test_renders_swift_ranges_in_an_enum(self):
        self.assertIn("enum WideRanges {", self.swift)
        self.assertIn("    static let all: [ClosedRange<UInt32>] = [\n", self.swift)
        self.assertIn("        0x1100...0x115F,\n        0x231A...0x231B,\n    ]\n}\n", self.swift)


class MainTests(unittest.TestCase):
    def test_refuses_other_unicode_versions(self):
        stdout, stderr = io.StringIO(), io.StringIO()

        status = generate_wide_ranges.main(stdout, stderr, version="16.0.0")

        self.assertEqual(status, generate_wide_ranges.EXIT_WRONG_VERSION)
        self.assertEqual(stdout.getvalue(), "")
        self.assertIn("17.0.0", stderr.getvalue())
        self.assertIn("16.0.0", stderr.getvalue())

    def test_prints_the_table(self):
        stdout = io.StringIO()

        status = generate_wide_ranges.main(
            stdout,
            io.StringIO(),
            version="17.0.0",
            width_of=lambda char: "W" if char == "一" else "N",
        )

        self.assertEqual(status, generate_wide_ranges.EXIT_OK)
        self.assertIn("        0x4E00...0x4E00,\n", stdout.getvalue())

    @unittest.skipUnless(
        unicodedata.unidata_version == generate_wide_ranges.UNICODE_VERSION,
        "needs Python with Unicode 17.0.0 data",
    )
    def test_committed_table_matches_the_generator(self):
        stdout = io.StringIO()

        generate_wide_ranges.main(stdout, io.StringIO())

        self.assertEqual(WIDE_RANGES_SWIFT.read_text(encoding="utf-8"), stdout.getvalue())


if __name__ == "__main__":
    unittest.main()
