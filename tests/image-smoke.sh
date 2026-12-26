#!/usr/bin/env bash
# Smoke test for the preprovisioned Godot CI image.
#
# Runs inside the image as root or as an unprivileged UID. It requires no
# network access: it checks the baked toolchain and imports/exports a minimal
# project using the preinstalled Godot export templates.
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fixture_dir="${script_dir}/smoke"

expected_godot_version="4.7.2.stable.official.ed1daf0bf"
templates_version="4.7.2.stable"
expected_gdtoolkit_version="4.5.0"

fail() {
    echo "image smoke test failed: $*" >&2
    exit 1
}

require_command() {
    command -v "$1" >/dev/null 2>&1 || fail "missing command: $1"
}

# GitHub Actions job containers use HOME=/github/home. Both the home and every
# XDG directory must stay writable for root and for unprivileged job users.
[[ "${HOME:-}" == "/github/home" ]] || fail "HOME is '${HOME:-}', expected /github/home"
for variable in HOME XDG_CONFIG_HOME XDG_CACHE_HOME XDG_DATA_HOME XDG_STATE_HOME; do
    directory="${!variable:-}"
    [[ -n "$directory" ]] || fail "${variable} is not set"
    [[ -d "$directory" ]] || fail "${variable} directory does not exist: ${directory}"
    probe="${directory}/.image-smoke-$$"
    : >"${probe}" || fail "${variable} directory is not writable: ${directory}"
    rm -f "${probe}"
done

for command in bash godot make fc-match xvfb-run Xvfb lcov genhtml curl zstd unzip \
               python python3 python3.13 pip pip3 uv gdformat gdlint; do
    require_command "$command"
done
[[ -x /usr/bin/python3 ]] || fail "/usr/bin/python3 is missing"
[[ -r "${XDG_CONFIG_HOME}/godot/editor_settings-4.7.tres" ]] \
    || fail "Android editor settings are not readable"
[[ -r /root/debug.keystore ]] \
    || fail "upstream Android debug keystore is not readable"

godot_version="$(godot --version | head -n 1)"
[[ "${godot_version}" == "${expected_godot_version}" ]] \
    || fail "unexpected Godot version: ${godot_version}"
echo "godot: ${godot_version}"

python_version="$(python3 --version)"
[[ "${python_version}" == "Python 3.13."* ]] \
    || fail "unexpected python3: ${python_version}"
[[ "$(python --version)" == "${python_version}" ]] \
    || fail "python and python3 resolve to different runtimes"
[[ "$(/usr/bin/python3 --version)" == "Python 3.12."* ]] \
    || fail "unexpected /usr/bin/python3: $(/usr/bin/python3 --version)"
python3 - "${expected_gdtoolkit_version}" <<'PY'
import importlib.metadata as metadata
import sys

version = metadata.version("gdtoolkit")
if version != sys.argv[1]:
    raise SystemExit(f"gdtoolkit {version} != {sys.argv[1]}")
PY
[[ "$(gdformat --version)" == "gdformat ${expected_gdtoolkit_version}" ]] \
    || fail "unexpected gdformat: $(gdformat --version)"
[[ "$(gdlint --version)" == "gdlint ${expected_gdtoolkit_version}" ]] \
    || fail "unexpected gdlint: $(gdlint --version)"
uv --version | grep -Eq '^uv [0-9]+\.[0-9]+\.[0-9]+ ' \
    || fail "unexpected uv: $(uv --version)"
echo "python: ${python_version}, gdtoolkit: ${expected_gdtoolkit_version}, uv: $(uv --version)"

templates_dir="${XDG_DATA_HOME}/godot/export_templates/${templates_version}"
[[ -d "${templates_dir}" ]] || fail "export templates not found at ${templates_dir}"
for template in android_debug.apk android_release.apk ios.zip macos.zip \
                linux_debug.x86_64 linux_release.x86_64 \
                windows_release_x86_64.exe web_release.zip version.txt; do
    [[ -s "${templates_dir}/${template}" ]] \
        || fail "missing export template: ${template}"
done
template_count="$(find -L "${templates_dir}" -maxdepth 1 -type f | wc -l)"
[[ "${template_count}" -eq 35 ]] \
    || fail "expected 35 export templates, found ${template_count}"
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
