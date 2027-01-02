#!/usr/bin/env bash
# Smoke test for the preprovisioned Godot CI image.
#
# Runs inside the image as root. It requires no network access: it checks the
# baked toolchain and imports/exports a minimal project using the preinstalled
# Godot export templates. Expected Godot and gdtoolkit versions are derived
# from declared build inputs (Dockerfile and pyproject.toml/uv.lock).
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/.." && pwd)"
fixture_dir="${script_dir}/smoke"
expectations_script="${script_dir}/smoke_expectations.py"

fail() {
    echo "image smoke test failed: $*" >&2
    exit 1
}

require_command() {
    command -v "$1" >/dev/null 2>&1 || fail "missing command: $1"
}

if ! expectations_output="$(
    python3 "${expectations_script}" derive --repo-root "${repo_root}"
)"; then
    fail "could not derive version expectations from declared build inputs"
fi
mapfile -t expected <<< "${expectations_output}"
[[ "${#expected[@]}" -eq 4 ]] || fail "unexpected expectation derivation output"
godot_release="${expected[0]}"
templates_version="${expected[1]}"
editor_settings_file="${expected[2]}"
expected_gdtoolkit_version="${expected[3]}"
godot_version_prefix="${godot_release}.stable.official."

for command in bash godot make fc-match xvfb-run Xvfb lcov genhtml curl zstd unzip \
               python python3 uv gdformat gdlint pre-commit; do
    require_command "$command"
done
[[ -x /usr/bin/python3 ]] || fail "/usr/bin/python3 is missing"
[[ -r "/root/.config/godot/${editor_settings_file}" ]] \
    || fail "upstream Android editor settings are not readable: ${editor_settings_file}"
[[ -r /root/debug.keystore ]] \
    || fail "upstream Android debug keystore is not readable"

godot_version="$(godot --version | head -n 1)"
if ! python3 "${expectations_script}" check-godot \
        --release "${godot_release}" --actual "${godot_version}"; then
    fail "unexpected Godot version: ${godot_version} (expected ${godot_version_prefix}*)"
fi
echo "godot: ${godot_version}"

python_version="$(python3 --version)"
[[ "${python_version}" == "Python 3.12."* ]] \
    || fail "unexpected python3: ${python_version}"
[[ "$(python --version)" == "${python_version}" ]] \
    || fail "python and python3 resolve to different runtimes"
[[ "$(/usr/bin/python3 --version)" == "Python 3.12."* ]] \
    || fail "unexpected /usr/bin/python3: $(/usr/bin/python3 --version)"
installed_gdtoolkit_version="$(
    /usr/bin/python3 -c 'import importlib.metadata as metadata; print(metadata.version("gdtoolkit"))'
)" || fail "gdtoolkit is not installed"
/usr/bin/python3 -c 'import sysconfig, pathlib, gdtoolkit, lark; assert sysconfig.get_default_scheme() == "posix_local"; root = pathlib.Path(sysconfig.get_path("purelib")); assert root.is_relative_to("/usr/local"); assert pathlib.Path(gdtoolkit.__file__).is_relative_to(root); assert pathlib.Path(lark.__file__).is_relative_to(root)' \
    || fail "Python tooling is not installed in the local system scheme"
[[ "$(command -v gdformat)" == "/usr/local/bin/gdformat" ]] || fail "unexpected gdformat location"
[[ "$(command -v gdlint)" == "/usr/local/bin/gdlint" ]] || fail "unexpected gdlint location"
if ! python3 "${expectations_script}" check-gdtoolkit \
        --expected "${expected_gdtoolkit_version}" \
        --actual "${installed_gdtoolkit_version}"; then
    fail "gdtoolkit ${installed_gdtoolkit_version} != ${expected_gdtoolkit_version}"
fi
[[ "$(gdformat --version)" == "gdformat ${expected_gdtoolkit_version}" ]] \
    || fail "unexpected gdformat: $(gdformat --version)"
[[ "$(gdlint --version)" == "gdlint ${expected_gdtoolkit_version}" ]] \
    || fail "unexpected gdlint: $(gdlint --version)"
expected_pre_commit_version="$(python3 - "${repo_root}" <<'PY'
import sys
import tomllib
from pathlib import Path

root = Path(sys.argv[1])
project = tomllib.loads((root / "pyproject.toml").read_text())
lock = tomllib.loads((root / "uv.lock").read_text())
pins = [dep.removeprefix("pre-commit==") for dep in project["project"]["dependencies"] if dep.startswith("pre-commit==")]
versions = [pkg["version"] for pkg in lock["package"] if pkg["name"] == "pre-commit"]
assert len(pins) == 1 and pins == versions
print(pins[0])
PY
)" || fail "inconsistent pre-commit declaration"
[[ "$(command -v pre-commit)" == "/usr/local/bin/pre-commit" ]] || fail "unexpected pre-commit location"
[[ "$(pre-commit --version)" == "pre-commit ${expected_pre_commit_version}" ]] || fail "unexpected pre-commit version"
[[ "$(/usr/bin/python3 -m pre_commit --version)" == "pre-commit ${expected_pre_commit_version}" ]] || fail "pre-commit is not available to system Python"
uv --version | grep -Eq '^uv [0-9]+\.[0-9]+\.[0-9]+ ' \
    || fail "unexpected uv: $(uv --version)"
echo "python: ${python_version}, gdtoolkit: ${installed_gdtoolkit_version}, uv: $(uv --version)"

templates_dir="/root/.local/share/godot/export_templates/${templates_version}"
[[ -d "${templates_dir}" ]] || fail "export templates not found at ${templates_dir}"
for template in android_debug.apk android_release.apk ios.zip macos.zip \
                linux_debug.x86_64 linux_release.x86_64 \
                windows_release_x86_64.exe web_release.zip version.txt; do
    [[ -s "${templates_dir}/${template}" ]] \
        || fail "missing export template: ${template}"
done
template_count="$(find "${templates_dir}" -maxdepth 1 -type f | wc -l)"
echo "export templates: ${template_count} files at ${templates_dir}"

make --version | head -n 1 | grep -q '^GNU Make ' || fail "unexpected make"
fc-match --version 2>&1 | grep -q '^fontconfig version ' || fail "unexpected fontconfig"
lcov --version | grep -q '^lcov: LCOV version ' || fail "unexpected lcov"
genhtml --version | grep -q '^genhtml: LCOV version ' || fail "unexpected genhtml"
curl --version | head -n 1 | grep -q '^curl ' || fail "unexpected curl"
zstd --version >/dev/null || fail "zstd failed"
unzip -v >/dev/null || fail "unzip failed"
xvfb-run -a sh -c 'test -n "${DISPLAY}"' || fail "xvfb-run failed"

work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT

printf 'extends Node\n' >"${work}/smoke.gd"
cat >"${work}/lcov.info" <<'EOF'
TN:
SF:smoke.gd
DA:1,1
LF:1
LH:1
end_of_record
EOF
(
    cd "${work}"
    genhtml "${work}/lcov.info" --output-directory "${work}/coverage-html" --quiet
)
[[ -s "${work}/coverage-html/index.html" ]] \
    || fail "genhtml did not produce coverage-html/index.html"
echo "coverage: genhtml report generated"

project="${work}/project"
cp -a "${fixture_dir}" "${project}"
mkdir -p "${project}/build/web"

if ! xvfb-run -a godot --path "${project}" --editor --import \
        >"${work}/import.log" 2>&1; then
    cat "${work}/import.log" >&2
    fail "minimal project import failed"
fi
echo "project import: ok under Xvfb"

if ! godot --headless --path "${project}" --export-release Linux \
        "${project}/build/smoke.x86_64" >"${work}/linux-export.log" 2>&1; then
    cat "${work}/linux-export.log" >&2
    fail "Linux export failed"
fi
[[ -s "${project}/build/smoke.x86_64" ]] || fail "Linux binary was not exported"
[[ -s "${project}/build/smoke.pck" ]] || fail "Linux PCK was not exported"
if ! "${project}/build/smoke.x86_64" --headless --quit \
        >"${work}/linux-run.log" 2>&1; then
    cat "${work}/linux-run.log" >&2
    fail "exported Linux binary did not start"
fi

if ! godot --headless --path "${project}" --export-release Web \
        "${project}/build/web/index.html" >"${work}/web-export.log" 2>&1; then
    cat "${work}/web-export.log" >&2
    fail "Web export failed"
fi
for file in index.html index.js index.wasm index.pck; do
    [[ -s "${project}/build/web/${file}" ]] \
        || fail "Web export is missing ${file}"
done
echo "exports: Linux binary runs, Web payload is complete"
echo "image smoke test passed"
