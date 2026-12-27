"""Pydantic / FastAPI: annotate fields with ``CleanStr`` (rejects) or ``CensoredStr`` (masks).

For your own settings: ``Clean = clean_str(languages=["ar", "en"], min_severity=2)``.
"""
from typing import Annotated

from pydantic import AfterValidator

import mohazab

MAX_LENGTH = 20_000  # matching costs CPU time


def _limit(value: str, max_length: int) -> str:
    if len(value) > max_length:
        raise ValueError("text is too long")
    return value


def _clean(check, max_length):
    def validate(value: str) -> str:
        if check(_limit(value, max_length)):
            raise ValueError("inappropriate language")
        return value
    return AfterValidator(validate)


def _censored(censor, max_length):
    return AfterValidator(lambda value: censor(_limit(value, max_length)))


def clean_str(max_length: int = MAX_LENGTH, **options):
    """A ``str`` type that rejects profanity. Takes the options of ``Mohazab``."""
    return Annotated[str, _clean(mohazab.Mohazab(**options).check, max_length)]


def censored_str(max_length: int = MAX_LENGTH, **options):
    """A ``str`` type that masks profanity. Takes the options of ``Mohazab``."""
    return Annotated[str, _censored(mohazab.Mohazab(**options).censor, max_length)]


CleanStr = Annotated[str, _clean(mohazab.check, MAX_LENGTH)]
CensoredStr = Annotated[str, _censored(mohazab.censor, MAX_LENGTH)]
