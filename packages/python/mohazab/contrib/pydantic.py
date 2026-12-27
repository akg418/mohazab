"""Pydantic / FastAPI: annotate fields with ``CleanStr`` (rejects) or ``CensoredStr`` (masks)."""
from typing import Annotated

from pydantic import AfterValidator

from mohazab import censor, check


MAX_LENGTH = 20_000  # matching costs CPU time


def _limit(value: str) -> str:
    if len(value) > MAX_LENGTH:
        raise ValueError("text is too long")
    return value


def _clean(value: str) -> str:
    _limit(value)
    if check(value):
        raise ValueError("inappropriate language")
    return value


CleanStr = Annotated[str, AfterValidator(_clean)]
CensoredStr = Annotated[str, AfterValidator(lambda v: censor(_limit(v)))]
