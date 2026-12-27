"""Django: ``models.TextField(validators=[validate_clean])``."""
from django.core.exceptions import ValidationError
from django.utils.translation import gettext_lazy as _

from mohazab import check


def validate_clean(value):
    if check(value):
        raise ValidationError(_("Please remove inappropriate language."), code="profanity")
