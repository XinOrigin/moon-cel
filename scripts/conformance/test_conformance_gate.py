#!/usr/bin/env python3
"""Mutation controls for the conformance gate, without MoonBit/Node builds."""
from __future__ import annotations

import contextlib
import gzip
import io
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

try:
    import run_conformance as runner
except ModuleNotFoundError:
    # Keep the documented repository-root unittest command importable too.
    from scripts.conformance import run_conformance as runner


def case_id(case: dict) -> str:
    return f"{case['suite']}/{case['section']}/{case['name']}"


def encode_expected_probe_value(value):
    """Restore Go omitempty Booleans, which the MoonBit probe emits explicitly."""
    if isinstance(value, list):
        return [encode_expected_probe_value(item) for item in value]
    if isinstance(value, dict):
        result = {key: encode_expected_probe_value(item) for key, item in value.items()}
        if result.get("kind") == "bool":
            result.setdefault("bool_val", False)
        return result
    return value


def encode_expected_rich_type(spec):
    """Convert exported TypeEnvType JSON to @checker.rich_type_to_json format."""
    if not isinstance(spec, dict):
        return "dyn"
    k = spec.get("kind")
    scalar = {
        "dyn": "dyn",
        "null": "null_type",
        "bool": "bool",
        "int": "int",
        "uint": "uint",
        "double": "double",
        "string": "string",
        "bytes": "bytes",
        "timestamp": "google.protobuf.Timestamp",
        "duration": "google.protobuf.Duration",
    }
    if k in scalar:
        return scalar[k]
    if k == "list":
        return {"list_type": encode_expected_rich_type(spec.get("elem"))}
    if k == "map":
        return {
            "map_type": {
                "key_type": encode_expected_rich_type(spec.get("key")),
                "value_type": encode_expected_rich_type(spec.get("val")),
            }
        }
    if k == "type":
        return {"type": encode_expected_rich_type(spec.get("elem"))}
    if k == "type_param":
        return {"type_param": spec.get("name", "")}
    if k == "optional":
        return {
            "abstract_type": {
                "name": "optional_type",
                "parameter_types": [encode_expected_rich_type(spec.get("elem"))],
            }
        }
    if k == "wrapper":
        return {"wrapper": encode_expected_rich_type(spec.get("elem"))}
    if k == "message":
        return {"message_type": spec.get("name", "")}
    if k == "abstract":
        return {
            "abstract_type": {
                "name": spec.get("name", ""),
                "parameter_types": [encode_expected_rich_type(p) for p in spec.get("params") or []],
            }
        }
    return "dyn"


class ConformanceGateTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.cases, cls.digest = runner.load_cases(runner.CASES_GZ_PATH)
        cls.runnable = [case for case in cls.cases if not case.get("skipped")]
        cls.case_by_id = {case_id(case): case for case in cls.runnable}

    def replay(self, mutate=None) -> tuple[int, str, str]:
        """Run main's full result-validation and scoring path, with a fake child."""
        rows = []
        for case in self.runnable:
            cid = case_id(case)
            if cid in runner.KNOWN_DIVERGENCE_BOOLS:
                actual = {"ok": True, "val": {"kind": "bool", "bool_val": runner.KNOWN_DIVERGENCE_BOOLS[cid]}}
            elif case["expect_kind"] == "value":
                actual = {"ok": True, "val": encode_expected_probe_value(case["expect_val"])}
            elif case["expect_kind"] == "typed_result":
                val = encode_expected_probe_value(case["expect_val"]) if case.get("expect_val") is not None else {"kind": "null"}
                actual = {"ok": True, "val": val}
                if case.get("expect_type") is not None:
                    actual["deduced_type"] = encode_expected_rich_type(case["expect_type"])
            elif case["expect_kind"] == "unknown":
                actual = {"ok": True, "val": {"kind": "unknown"}}
            else:
                actual = {"ok": False, "stage": "eval", "error": "synthetic valid CEL evaluation error"}
            rows.append({"id": cid, **actual})

        if mutate is not None:
            mutate({row["id"]: row for row in rows})

        def fake_subprocess(command, **kwargs):
            if command[0] == "fake-moon":
                return subprocess.CompletedProcess(command, 0, "", "")
            self.assertEqual(command[0], "fake-node")
            inputs = json.loads(kwargs["input"])
            self.assertEqual([row["id"] for row in inputs], [row["id"] for row in rows])
            return subprocess.CompletedProcess(command, 0, json.dumps(rows), "")

        with tempfile.TemporaryDirectory() as directory:
            out, err = io.StringIO(), io.StringIO()
            with contextlib.ExitStack() as stack:
                stack.enter_context(patch.object(runner, "REPO_ROOT", Path(directory)))
                stack.enter_context(patch.object(runner, "resolve_moon_env", return_value=("fake-moon", {})))
                stack.enter_context(patch.object(runner, "resolve_node", return_value="fake-node"))
                stack.enter_context(patch.object(runner.subprocess, "run", side_effect=fake_subprocess))
                stack.enter_context(contextlib.redirect_stdout(out))
                stack.enter_context(contextlib.redirect_stderr(err))
                rc = runner.main([])
            return rc, out.getvalue(), err.getvalue()

    def test_unchanged_scoring_with_exact_receipts(self) -> None:
        rc, out, err = self.replay()
        self.assertEqual(rc, 0, err)
        self.assertIn("2698/2702", out)
        self.assertIn("failing IDs and outcomes match the 4 registered divergences", out)
        self.assertEqual(self.digest, runner.CORPUS_SHA256)

    def test_harness_failures_cannot_hide_at_registered_ids(self) -> None:
        for stage in ("panic", "binding", "req"):
            with self.subTest(stage=stage):
                cid = next(iter(runner.KNOWN_DIVERGENCE_BOOLS))

                def mutate(rows):
                    rows[cid].update(ok=False, stage=stage, error="synthetic probe breakage")

                rc, out, err = self.replay(mutate)
                self.assertEqual(rc, 1)
                self.assertNotIn("REGRESSION GATE PASSED", out)
                self.assertIn("CONFORMANCE HARNESS FAILED", err)
                self.assertIn(cid, err)

    def test_registered_eval_failure_or_wrong_value_kind_cannot_pass(self) -> None:
        cid = next(iter(runner.KNOWN_DIVERGENCE_BOOLS))
        for replacement in (
            {"ok": False, "stage": "eval", "error": "synthetic CEL eval failure"},
            {"ok": True, "val": {"kind": "string", "val": "true"}},
        ):
            with self.subTest(replacement=replacement):
                rc, out, err = self.replay(lambda rows: rows[cid].update(replacement))
                self.assertEqual(rc, 1)
                self.assertIn("registered divergence outcome changed", err)
                self.assertIn(cid, err)

    def test_bool_is_not_a_numeric_truthiness_flag(self) -> None:
        cid = next(iter(runner.KNOWN_DIVERGENCE_BOOLS))
        for flag in (1, "true"):
            with self.subTest(flag=flag):
                rc, _, err = self.replay(
                    lambda rows: rows[cid].update(val={"kind": "bool", "bool_val": flag})
                )
                self.assertEqual(rc, 1)
                self.assertIn("malformed Boolean value", err)

    def test_omitted_fixture_bool_is_false_but_probe_must_tag_it(self) -> None:
        compact_false = {"kind": "bool"}
        self.assertTrue(runner.values_equal({"kind": "bool", "bool_val": False}, compact_false))
        self.assertFalse(runner.values_equal(compact_false, compact_false))
        self.assertFalse(runner.values_equal({"kind": "bool", "bool_val": 0}, compact_false))

    def test_invalid_success_stage_is_not_a_receipt(self) -> None:
        cid = next(iter(runner.KNOWN_DIVERGENCE_BOOLS))
        rc, _, err = self.replay(lambda rows: rows[cid].update(stage="check"))
        self.assertEqual(rc, 1)
        self.assertIn("successful row at unexpected stage", err)

    def test_optional_out_of_scope_does_not_hide_a_harness_fault(self) -> None:
        cid = next(case_id(case) for case in self.runnable if case["suite"] in runner.OPTIONAL_SUITES)
        rc, _, err = self.replay(
            lambda rows: rows[cid].update(ok=False, stage="panic", error="synthetic optional crash")
        )
        self.assertEqual(rc, 1)
        self.assertIn("CONFORMANCE HARNESS FAILED", err)
        self.assertIn(cid, err)

    def test_registered_xpass_needs_explicit_removal(self) -> None:
        cid = next(iter(runner.KNOWN_DIVERGENCE_BOOLS))
        rc, _, err = self.replay(
            lambda rows: rows[cid].update(val=encode_expected_probe_value(self.case_by_id[cid]["expect_val"]))
        )
        self.assertEqual(rc, 1)
        self.assertIn("XPASS", err)

    def test_new_failure_cannot_hide_behind_a_higher_total(self) -> None:
        repaired = list(runner.KNOWN_DIVERGENCE_BOOLS)[:2]
        cid = "basic/self_eval_zeroish/self_eval_int_zero"

        def mutate(rows):
            for case in repaired:
                rows[case].update(val=encode_expected_probe_value(self.case_by_id[case]["expect_val"]))
            rows[cid].update(val={"kind": "int", "val": "1"})

        rc, out, err = self.replay(mutate)
        self.assertEqual(rc, 1)
        self.assertIn("2699/2702", out)
        self.assertIn("unexpected failing IDs", err)
        self.assertIn(cid, err)

    def test_typed_result_mismatch_fails_gate(self) -> None:
        cid = next(case_id(case) for case in self.runnable if case["expect_kind"] == "typed_result")
        rc, out, err = self.replay(lambda rows: rows[cid].update(deduced_type="error_wrong"))
        self.assertEqual(rc, 1)
        self.assertIn("REGRESSION GATE FAILED", err)
        self.assertIn(cid, out)

    def test_corpus_digest_is_enforced_even_before_tool_discovery(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            repacked = Path(directory) / "cases.json.gz"
            repacked.write_bytes(gzip.compress(gzip.decompress(runner.CASES_GZ_PATH.read_bytes()), mtime=1))
            self.assertEqual(gzip.decompress(repacked.read_bytes()), gzip.decompress(runner.CASES_GZ_PATH.read_bytes()))
            with self.assertRaisesRegex(ValueError, "corpus SHA-256 mismatch"):
                runner.load_cases(repacked)
            err = io.StringIO()
            with contextlib.ExitStack() as stack:
                stack.enter_context(patch.object(runner, "CASES_GZ_PATH", repacked))
                resolve = stack.enter_context(patch.object(runner, "resolve_moon_env"))
                stack.enter_context(contextlib.redirect_stderr(err))
                self.assertEqual(runner.main([]), 1)
                resolve.assert_not_called()
            self.assertIn("corpus SHA-256 mismatch", err.getvalue())


if __name__ == "__main__":
    unittest.main()
