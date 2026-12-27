"""Django: ``models.TextField(validators=[validate_clean])``.

For your own settings: ``validators=[CleanValidator(languages=["ar", "en"], min_severity=2)]``.
"""
from django.core.exceptions import ValidationError
from django.utils.deconstruct import deconstructible
from django.utils.translation import gettext_lazy as _

from mohazab import Mohazab, check

MAX_LENGTH = 20_000  # matching costs CPU time, and Django runs validators even past max_length


def _validate(value, check, max_length):
    if len(value) > max_length:
        raise ValidationError(_("This text is too long."), code="max_length")
    if check(value):
        raise ValidationError(_("Please remove inappropriate language."), code="profanity")


def validate_clean(value):
    _validate(value, check, MAX_LENGTH)


@deconstructible
class CleanValidator:
    """Takes the options of ``Mohazab``, plus ``max_length``. Works in migrations."""

    def __init__(self, max_length=MAX_LENGTH, **options):
        self.max_length, self.options, self._filter = max_length, options, Mohazab(**options)

    def __call__(self, value):
        _validate(value, self._filter.check, self.max_length)

    def __eq__(self, other):
        return (isinstance(other, CleanValidator)
                and (self.max_length, self.options) == (other.max_length, other.options))

    __hash__ = None
