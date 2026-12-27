import unittest

try:
    from django.conf import settings
    settings.configured or settings.configure()
    from django.core.exceptions import ValidationError
    from django.db.migrations.writer import MigrationWriter
    from mohazab.contrib.django import CleanValidator, validate_clean
except ImportError:
    settings = None
try:
    from pydantic import TypeAdapter
    from mohazab.contrib.pydantic import CensoredStr, CleanStr, censored_str, clean_str
except ImportError:
    TypeAdapter = None

LONG = "a*" * 15_000


@unittest.skipUnless(settings, "django is not installed")
class DjangoTest(unittest.TestCase):
    def test_validators(self):
        strong = CleanValidator(languages=["ar", "en"], min_severity=2)
        validate_clean("hello")
        strong("you idiot")
        for validator, text in ((validate_clean, "you idiot"), (validate_clean, LONG), (strong, "shit"), (strong, LONG)):
            with self.assertRaises(ValidationError):
                validator(text)
        self.assertEqual(strong, CleanValidator(languages=["ar", "en"], min_severity=2))
        self.assertNotEqual(strong, CleanValidator())
        self.assertIn("min_severity=2", MigrationWriter.serialize(strong)[0])


@unittest.skipUnless(TypeAdapter, "pydantic is not installed")
class PydanticTest(unittest.TestCase):
    def test_types(self):
        run = lambda t, v: TypeAdapter(t).validate_python(v)
        self.assertEqual(run(clean_str(min_severity=2), "you idiot"), "you idiot")
        self.assertEqual(run(CensoredStr, "you idiot"), "you *****")
        self.assertEqual(run(censored_str(mask="#"), "you idiot"), "you #####")
        for t, v in ((CleanStr, "you idiot"), (CleanStr, LONG), (CensoredStr, LONG), (clean_str(min_severity=2), "shit"), (clean_str(max_length=3), "four")):
            with self.assertRaises(ValueError):
                run(t, v)
