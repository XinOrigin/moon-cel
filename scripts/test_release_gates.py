#!/usr/bin/env python3
"""Focused regressions for the offline replay and archive validation."""

from __future__ import annotations

import json
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

import verify_package
from replay_gate import ReplayError, parse_rows, same_json_value


class ReplayGateTests(unittest.TestCase):
    expressions = ["first", "second"]
    rows = [
        {"expr": "first", "ok": True, "value": 0},
        {"expr": "second", "ok": False, "error": "type error"},
    ]

    def test_complete_pretty_report(self) -> None:
        report = json.dumps(self.rows, indent=2).replace("\n", "\r\n")
        self.assertEqual(parse_rows(report, self.expressions), self.rows)

    def test_unusable_or_incomplete_report(self) -> None:
        malformed = ("", "[]", "{}", "[", json.dumps(self.rows[:1]), json.dumps(self.rows) + "\n[]")
        for report in malformed:
            with self.subTest(report=report), self.assertRaises(ReplayError):
                parse_rows(report, self.expressions)

    def test_mismatched_duplicate_or_ill_typed_rows(self) -> None:
        invalid = (
            list(reversed(self.rows)),
            [self.rows[0], self.rows[0]],
            [self.rows[0], {"expr": "second", "ok": 0}],
        )
        for rows in invalid:
            with self.subTest(rows=rows), self.assertRaises(ReplayError):
                parse_rows(json.dumps(rows), self.expressions)

    def test_json_boolean_is_not_a_number(self) -> None:
        self.assertFalse(same_json_value({"key": [False, 7]}, {"key": [0, 7]}))
        self.assertFalse(same_json_value(7.0, 7))
        self.assertTrue(same_json_value({"key": [False, 7]}, {"key": [False, 7]}))


class PackageGateTests(unittest.TestCase):
    def test_manifest_must_match_checkout(self) -> None:
        manifest = b'name = "XinOrigin/moon_cel"\nversion = "0.2.5"\nlicense = "Apache-2.0"\n'
        notice_fixture = (
            b"UNICODE LICENSE V3\nCopyright \xc2\xa9 1991-2026 Unicode, Inc.\n"
            b"Copyright 2009 The Go Authors.\n"
        )
        re2_fixture = (
            "// UNICODE LICENSE V3\n// Copyright © 1991-2026 Unicode, Inc.\n"
            "// Copyright 2009 The Go Authors.\n"
            "// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS\n".encode("utf-8")
        )
        with tempfile.TemporaryDirectory() as tmp, patch.object(verify_package, "ROOT", Path(tmp)):
            root = Path(tmp)
            for path in verify_package.IDENTICAL_TO_CHECKOUT:
                full = root / path
                full.parent.mkdir(parents=True, exist_ok=True)
                if path == "moon.mod":
                    full.write_bytes(manifest)
                elif path == "NOTICE":
                    full.write_bytes(notice_fixture)
                elif path == "regex/re2_unicode_generated.mbt":
                    full.write_bytes(re2_fixture)
                else:
                    full.write_bytes(b"fixture")
            archive = root / "module.zip"
            for old in (False, True):
                with zipfile.ZipFile(archive, "w") as packed:
                    for path in verify_package.IDENTICAL_TO_CHECKOUT:
                        data = (root / path).read_bytes()
                        if old and path == "moon.mod":
                            data = data.replace(b'0.2.5', b'0.2.4')
                        packed.writestr(path, data)
                if old:
                    with self.assertRaisesRegex(verify_package.GateError, "moon.mod differs"):
                        verify_package.check_contents(archive, "")
                else:
                    self.assertEqual(verify_package.check_contents(archive, ""), "0.2.5")

            # Missing Unicode-3.0 attribution in NOTICE must fail closed.
            (root / "NOTICE").write_bytes(b"Apache-2.0 only")
            with zipfile.ZipFile(archive, "w") as packed:
                for path in verify_package.IDENTICAL_TO_CHECKOUT:
                    packed.writestr(path, (root / path).read_bytes())
            with self.assertRaisesRegex(verify_package.GateError, "missing required third-party attribution"):
                verify_package.check_contents(archive, "")


if __name__ == "__main__":
    unittest.main()
