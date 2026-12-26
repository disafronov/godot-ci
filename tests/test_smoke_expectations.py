#!/usr/bin/env python3
"""Unit tests for smoke-test version expectation derivation."""

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import smoke_expectations as expectations  # noqa: E402


SCRIPT = Path(__file__).with_name("smoke_expectations.py")


def write_inputs(
    root: Path,
    *,
    godot_tag: str = "4.7.2",
    gdtoolkit_pin: str = "gdtoolkit==4.8.0",
    lock_version: str | None = None,
) -> None:
    """Write minimal declared build inputs into a test root directory."""
    (root / "Dockerfile").write_text(
        "FROM ghcr.io/astral-sh/uv:0.14.0 AS uv\n\n"
        f"FROM barichello/godot-ci:{godot_tag}@sha256:{'0' * 64}\n",
        encoding="utf-8",
    )
    (root / "pyproject.toml").write_text(
        "[project]\n"
        'name = "godot-ci"\n'
        'version = "0.1.0"\n'
        'requires-python = ">=3.12"\n'
        f'dependencies = ["{gdtoolkit_pin}"]\n\n'
        "[tool.uv]\n"
        "package = false\n",
        encoding="utf-8",
    )
    resolved_version = lock_version or gdtoolkit_pin.rsplit("==", 1)[-1]
    (root / "uv.lock").write_text(
        "version = 1\n"
        "revision = 5\n\n"
        "[[package]]\n"
        'name = "gdtoolkit"\n'
        f'version = "{resolved_version}"\n',
        encoding="utf-8",
    )


def run_cli(*args: str) -> subprocess.CompletedProcess[str]:
    """Run the helper CLI and return the completed process."""
    return subprocess.run(
        [sys.executable, str(SCRIPT), *args],
        check=False,
        capture_output=True,
        text=True,
    )


class DeriveExpectationsTest(unittest.TestCase):
    """Tests for deriving expectations from declared build inputs."""

    def test_derives_godot_and_gdtoolkit_expectations(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            write_inputs(Path(tmp))
            derived = expectations.derive_expectations(Path(tmp))

        self.assertEqual(derived.godot_release, "4.7.2")
        self.assertEqual(derived.godot_version_prefix, "4.7.2.stable.official.")
        self.assertEqual(derived.godot_template_version, "4.7.2.stable")
        self.assertEqual(derived.godot_editor_settings, "editor_settings-4.7.tres")
        self.assertEqual(derived.gdtoolkit_version, "4.8.0")

    def test_legitimate_godot_tag_update_passes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            write_inputs(Path(tmp), godot_tag="4.8")
            derived = expectations.derive_expectations(Path(tmp))

        self.assertEqual(derived.godot_release, "4.8")
        self.assertEqual(derived.godot_template_version, "4.8.stable")
        self.assertEqual(derived.godot_editor_settings, "editor_settings-4.8.tres")
        self.assertTrue(
            expectations.godot_version_matches(
                "4.8.stable.official.abcdef123", derived.godot_release
            )
        )
        self.assertFalse(
            expectations.godot_version_matches(
                "4.7.2.stable.official.ed1daf0bf", derived.godot_release
            )
        )

    def test_legitimate_gdtoolkit_update_passes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            write_inputs(Path(tmp), gdtoolkit_pin="gdtoolkit==4.9.1")
            derived = expectations.derive_expectations(Path(tmp))

        self.assertEqual(derived.gdtoolkit_version, "4.9.1")
        self.assertTrue(
            expectations.gdtoolkit_version_matches(
                "4.9.1", derived.gdtoolkit_version
            )
        )
        self.assertFalse(
            expectations.gdtoolkit_version_matches(
                "4.8.0", derived.gdtoolkit_version
            )
        )

    def test_rejects_inconsistent_gdtoolkit_lock(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            write_inputs(Path(tmp), lock_version="4.9.0")
            with self.assertRaises(expectations.ExpectationError):
                expectations.derive_expectations(Path(tmp))

    def test_rejects_unpinned_gdtoolkit_declaration(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            write_inputs(Path(tmp), gdtoolkit_pin="gdtoolkit>=4.8.0")
            with self.assertRaises(expectations.ExpectationError):
                expectations.derive_expectations(Path(tmp))

    def test_rejects_unknown_godot_base_image(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            write_inputs(Path(tmp))
            (Path(tmp) / "Dockerfile").write_text(
                f"FROM ubuntu:24.04@sha256:{'0' * 64}\n",
                encoding="utf-8",
            )
            with self.assertRaises(expectations.ExpectationError):
                expectations.derive_expectations(Path(tmp))


class CommandLineTest(unittest.TestCase):
    """Tests for the CLI used by the image smoke script."""

    def test_derive_emits_expected_lines(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            write_inputs(Path(tmp))
            result = run_cli("derive", "--repo-root", tmp)

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            result.stdout.splitlines(),
            [
                "4.7.2",
                "4.7.2.stable",
                "editor_settings-4.7.tres",
                "4.8.0",
            ],
        )

    def test_check_godot_fails_on_mismatch_and_passes_on_match(self) -> None:
        mismatch = run_cli(
            "check-godot",
            "--release",
            "4.7.2",
            "--actual",
            "4.8.stable.official.abcdef123",
        )
        match = run_cli(
            "check-godot",
            "--release",
            "4.7.2",
            "--actual",
            "4.7.2.stable.official.ed1daf0bf",
        )

        self.assertNotEqual(mismatch.returncode, 0)
        self.assertEqual(match.returncode, 0, match.stderr)

    def test_check_gdtoolkit_fails_on_mismatch_and_passes_on_match(self) -> None:
        mismatch = run_cli(
            "check-gdtoolkit", "--expected", "4.8.0", "--actual", "4.5.0"
        )
        match = run_cli(
            "check-gdtoolkit", "--expected", "4.8.0", "--actual", "4.8.0"
        )

        self.assertNotEqual(mismatch.returncode, 0)
        self.assertEqual(match.returncode, 0, match.stderr)


if __name__ == "__main__":
    unittest.main()
