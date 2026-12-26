#!/usr/bin/env python3
"""Derive image smoke-test expectations from declared build inputs.

The Dockerfile declares the upstream Godot CI base image tag, and
pyproject.toml/uv.lock declare the pinned gdtoolkit version. The smoke test
uses these declarations instead of duplicating fixed versions in the script.
"""

from __future__ import annotations

import argparse
import re
import sys
import tomllib
from dataclasses import dataclass
from pathlib import Path

GODOT_IMAGE_REPOSITORY = "barichello/godot-ci"
GODOT_RELEASE_PATTERN = re.compile(r"^[0-9]+\.[0-9]+(?:\.[0-9]+)*$")
GDTOOLKIT_VERSION_PATTERN = re.compile(r"^[0-9]+(?:\.[0-9]+)*$")
GDTOOLKIT_DEPENDENCY_PATTERN = re.compile(
    r"^\s*gdtoolkit\s*==\s*([0-9]+(?:\.[0-9]+)*)\s*$"
)
GODOT_BUILD_PATTERN = re.compile(r"^[0-9a-f]+$")


class ExpectationError(ValueError):
    """Raised when declared build inputs cannot define valid expectations."""


@dataclass(frozen=True)
class Expectations:
    """Version expectations derived from declared build inputs."""

    godot_release: str
    godot_template_version: str
    godot_editor_settings: str
    gdtoolkit_version: str

    @property
    def godot_version_prefix(self) -> str:
        """Return the stable official Godot version prefix for the release."""
        return f"{self.godot_release}.stable.official."


def _read_text(path: Path) -> str:
    """Read a UTF-8 text file or raise ExpectationError."""
    try:
        return path.read_text(encoding="utf-8")
    except OSError as exc:
        raise ExpectationError(f"cannot read {path}: {exc}") from exc


def _parse_godot_release(dockerfile: Path) -> str:
    """Extract the Godot release tag declared by the Dockerfile base image."""
    dockerfile_text = _read_text(dockerfile)
    godot_tags: list[str] = []

    for raw_line in dockerfile_text.splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#"):
            continue
        fields = line.split()
        if fields[0].upper() != "FROM":
            continue
        arguments = [field for field in fields[1:] if not field.startswith("--")]
        if not arguments:
            raise ExpectationError(f"invalid FROM instruction in {dockerfile}: {line}")
        image_reference = arguments[0]
        image_without_digest = image_reference.split("@", 1)[0]
        repository, separator, tag = image_without_digest.rpartition(":")
        if not separator:
            continue
        repository = repository.removeprefix("docker.io/")
        if repository == GODOT_IMAGE_REPOSITORY:
            godot_tags.append(tag)

    if not godot_tags:
        raise ExpectationError(
            f"no {GODOT_IMAGE_REPOSITORY} base image tag found in {dockerfile}"
        )

    unique_tags = set(godot_tags)
    if len(unique_tags) != 1:
        raise ExpectationError(
            f"conflicting {GODOT_IMAGE_REPOSITORY} tags in {dockerfile}: "
            f"{', '.join(sorted(unique_tags))}"
        )

    godot_release = unique_tags.pop()
    if not GODOT_RELEASE_PATTERN.fullmatch(godot_release):
        raise ExpectationError(
            f"invalid Godot release tag in {dockerfile}: {godot_release}"
        )
    return godot_release


def _parse_gdtoolkit_from_pyproject(pyproject: Path) -> str:
    """Extract the exact gdtoolkit pin declared in pyproject.toml."""
    try:
        pyproject_data = tomllib.loads(_read_text(pyproject))
    except tomllib.TOMLDecodeError as exc:
        raise ExpectationError(f"invalid TOML in {pyproject}: {exc}") from exc

    project = pyproject_data.get("project")
    dependencies = project.get("dependencies") if isinstance(project, dict) else None
    if not isinstance(dependencies, list):
        raise ExpectationError(f"missing project.dependencies list in {pyproject}")

    pinned_versions: list[str] = []
    for dependency in dependencies:
        if not isinstance(dependency, str):
            continue
        match = GDTOOLKIT_DEPENDENCY_PATTERN.fullmatch(dependency)
        if match:
            pinned_versions.append(match.group(1))

    if not pinned_versions:
        raise ExpectationError(
            f"exact gdtoolkit pin not found in project.dependencies in {pyproject}"
        )
    if len(pinned_versions) != 1:
        raise ExpectationError(f"multiple gdtoolkit pins found in {pyproject}")
    return pinned_versions[0]


def _parse_gdtoolkit_from_lock(uv_lock: Path) -> str:
    """Extract the resolved gdtoolkit version from uv.lock."""
    try:
        lock_data = tomllib.loads(_read_text(uv_lock))
    except tomllib.TOMLDecodeError as exc:
        raise ExpectationError(f"invalid TOML in {uv_lock}: {exc}") from exc

    packages = lock_data.get("package")
    if not isinstance(packages, list):
        raise ExpectationError(f"missing package list in {uv_lock}")

    versions = [
        package.get("version")
        for package in packages
        if isinstance(package, dict)
        and package.get("name") == "gdtoolkit"
        and isinstance(package.get("version"), str)
    ]
    if len(versions) != 1:
        raise ExpectationError(f"expected one gdtoolkit package in {uv_lock}")

    resolved_version = versions[0]
    if not GDTOOLKIT_VERSION_PATTERN.fullmatch(resolved_version):
        raise ExpectationError(
            f"invalid gdtoolkit version in {uv_lock}: {resolved_version}"
        )
    return resolved_version


def derive_expectations(repo_root: Path) -> Expectations:
    """Derive smoke-test expectations from a repository checkout."""
    godot_release = _parse_godot_release(repo_root / "Dockerfile")
    declared_gdtoolkit = _parse_gdtoolkit_from_pyproject(
        repo_root / "pyproject.toml"
    )
    locked_gdtoolkit = _parse_gdtoolkit_from_lock(repo_root / "uv.lock")
    if declared_gdtoolkit != locked_gdtoolkit:
        raise ExpectationError(
            "gdtoolkit declaration mismatch: "
            f"pyproject.toml pins {declared_gdtoolkit} "
            f"but uv.lock resolves {locked_gdtoolkit}"
        )

    major, minor, *_ = godot_release.split(".")
    return Expectations(
        godot_release=godot_release,
        godot_template_version=f"{godot_release}.stable",
        godot_editor_settings=f"editor_settings-{major}.{minor}.tres",
        gdtoolkit_version=declared_gdtoolkit,
    )


def godot_version_matches(actual: str, release: str) -> bool:
    """Return whether an installed Godot version matches the declared release."""
    if not GODOT_RELEASE_PATTERN.fullmatch(release):
        return False
    version_prefix = f"{release}.stable.official."
    if not actual.startswith(version_prefix):
        return False
    build_id = actual[len(version_prefix) :]
    return bool(GODOT_BUILD_PATTERN.fullmatch(build_id))


def gdtoolkit_version_matches(actual: str, expected: str) -> bool:
    """Return whether an installed gdtoolkit version matches the declaration."""
    return actual == expected


def _build_parser() -> argparse.ArgumentParser:
    """Build the command-line parser."""
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)

    derive_parser = subparsers.add_parser(
        "derive", help="print derived expectations, one per line"
    )
    derive_parser.add_argument(
        "--repo-root",
        type=Path,
        default=Path(__file__).resolve().parent.parent,
        help="repository root containing Dockerfile, pyproject.toml and uv.lock",
    )

    godot_parser = subparsers.add_parser(
        "check-godot", help="check the installed Godot version"
    )
    godot_parser.add_argument("--release", required=True)
    godot_parser.add_argument("--actual", required=True)

    gdtoolkit_parser = subparsers.add_parser(
        "check-gdtoolkit", help="check the installed gdtoolkit version"
    )
    gdtoolkit_parser.add_argument("--expected", required=True)
    gdtoolkit_parser.add_argument("--actual", required=True)
    return parser


def main(argv: list[str] | None = None) -> int:
    """Run the helper CLI."""
    args = _build_parser().parse_args(argv)

    if args.command == "derive":
        try:
            derived = derive_expectations(args.repo_root)
        except ExpectationError as exc:
            print(f"smoke expectation error: {exc}", file=sys.stderr)
            return 1
        print(derived.godot_release)
        print(derived.godot_template_version)
        print(derived.godot_editor_settings)
        print(derived.gdtoolkit_version)
        return 0

    if args.command == "check-godot":
        return 0 if godot_version_matches(args.actual, args.release) else 1

    if args.command == "check-gdtoolkit":
        return 0 if gdtoolkit_version_matches(args.actual, args.expected) else 1

    raise AssertionError(f"unhandled command: {args.command}")


if __name__ == "__main__":
    sys.exit(main())
