"""Validate the response envelope shared by the offline release probes."""

from __future__ import annotations

import json


class ReplayError(ValueError):
    """A child result did not satisfy the replay protocol."""


def parse_rows(output: str, expressions: list[str]) -> list[dict]:
    if not expressions:
        raise ReplayError("no expressions were submitted")
    try:
        rows = json.loads(output)
    except json.JSONDecodeError as exc:
        raise ReplayError(f"child output is not one JSON report: {exc.msg}") from exc
    if not isinstance(rows, list):
        raise ReplayError("child report is not a JSON array")
    if len(rows) != len(expressions):
        raise ReplayError(f"expected {len(expressions)} result rows, got {len(rows)}")
    for number, (expression, row) in enumerate(zip(expressions, rows), 1):
        if not isinstance(row, dict) or row.get("expr") != expression:
            raise ReplayError(f"row {number} does not identify expression {expression!r}")
        if type(row.get("ok")) is not bool:
            raise ReplayError(f"row {number} has no boolean ok flag")
    return rows


def same_json_value(actual: object, expected: object) -> bool:
    # Python treats True == 1 and False == 0, including inside lists and maps.
    if type(actual) is not type(expected):
        return False
    if isinstance(actual, list):
        return len(actual) == len(expected) and all(
            same_json_value(a, b) for a, b in zip(actual, expected)
        )
    if isinstance(actual, dict):
        return actual.keys() == expected.keys() and all(
            same_json_value(actual[key], expected[key]) for key in actual
        )
    return actual == expected
