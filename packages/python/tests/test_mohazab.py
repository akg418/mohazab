import json
import timeit
import pathlib
import unittest

from mohazab import Mohazab, censor, check
from mohazab.score import score

SPEC = pathlib.Path(__file__).resolve().parents[3] / "spec"
CASES = SPEC / "conformance.json"


class Tests(unittest.TestCase):
    def test_conformance(self):
        f = Mohazab()
        for text, expected in json.loads(CASES.read_text("utf-8")):
            got = [[m.word, m.match, m.language, m.severity, m.category, m.directed] for m in f.find(text)]
            self.assertEqual(got, expected, text)

    def test_option_cases(self):
        names = {"minSeverity": "min_severity", "maskStyle": "mask_style"}
        for options, text, expected, masked in json.loads((SPEC / "options.json").read_text("utf-8")):
            f = Mohazab(**{names.get(k, k): v for k, v in options.items()})
            got = [[m.word, m.match, m.language, m.severity, m.category, m.directed] for m in f.find(text)]
            self.assertEqual((got, f.censor(text)), (expected, masked), (options, text))
        with self.assertRaises(ValueError): Mohazab(categories=["xx"])

    def test_time_grows_linearly(self):
        f = Mohazab()
        for s in "b ", "و ", "草", "a":
            f.find(s * 1000)
            for _ in range(5):  # a busy machine gets more tries
                small, big = (min(timeit.repeat(lambda: f.find(s * n), number=1, repeat=3)) for n in (1000, 8000))
                if big / small < 24: break  # 8 when linear, 64 when quadratic
            else: self.fail(f"{s!r}: {big / small}")

    def test_score(self):
        for text, expected in json.loads((SPEC / "scores.json").read_text("utf-8")):
            self.assertAlmostEqual(score(text), expected, 3, text)

    def test_options(self):
        self.assertFalse(Mohazab(languages=["ar"]).check("fuck"))
        self.assertTrue(Mohazab(languages=["tr"]).check("bok"))
        self.assertFalse(check("bok"))
        self.assertFalse(Mohazab(min_severity=3).check("damn"))
        self.assertTrue(Mohazab(words=["foobar"]).check("f00bar"))
        self.assertFalse(Mohazab(allow=["damn"]).check("damn"))
        with self.assertRaises(ValueError): Mohazab(languages=["xx"])

    def test_censor(self):
        self.assertEqual(censor("what the fuck"), "what the ****")
        self.assertEqual(censor("what the fuck", "[x]"), "what the [x]")
        self.assertEqual(censor("what the fuck", lambda m: m.language), "what the en")


if __name__ == "__main__":
    unittest.main()
