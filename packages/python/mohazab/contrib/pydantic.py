"""Pydantic / FastAPI: annotate fields with ``CleanStr`` (rejects) or ``CensoredStr`` (masks)."""
from typing import Annotated

from pydantic import AfterValidator

from mohazab import censor, check


def _clean(value: str) -> str:
    if check(value):
        raise ValueError("inappropriate language")
    return value


CleanStr = Annotated[str, AfterValidator(_clean)]
CensoredStr = Annotated[str, AfterValidator(lambda v: censor(v))]
