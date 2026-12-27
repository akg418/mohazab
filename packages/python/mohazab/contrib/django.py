"""Django: ``models.TextField(validators=[validate_clean])``."""
from django.core.exceptions import ValidationError
from django.utils.translation import gettext_lazy as _

from mohazab import check


MAX_LENGTH = 20_000  # matching costs CPU time, and Django runs validators even past max_length


def validate_clean(value):
    if len(value) > MAX_LENGTH:
        raise ValidationError(_("This text is too long."), code="max_length")
    if check(value):
        raise ValidationError(_("Please remove inappropriate language."), code="profanity")
