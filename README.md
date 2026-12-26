# godot-ci

Preprovisioned Godot CI image for `disafronov/greed-is-not-good`, derived from
the upstream `barichello/godot-ci` image and published as
`ghcr.io/disafronov/godot-ci`.

The upstream image supplies the Godot editor, export templates, Android
SDK/NDK, Java, butler and the other base tools. This image only adds the
Linux packages and Python tooling that the game workflows need, so jobs no
longer provision them on every run.

## Image contents

- Linux/X11/GL/audio libraries, fontconfig, make, Xvfb, lcov, curl, zstd, and
  the system `python3` used by scripts with a `/usr/bin/python3` shebang.
- A uv-managed Python runtime in a venv with pinned gdtoolkit. The venv is
  prepended to `PATH`, so `python`, `python3`, `gdformat` and `gdlint` use
  it while `/usr/bin/python3` stays available for the launcher fixture.
- Nano Coverage is intentionally not baked in: it is a native Godot extension
  matched to the project, so the game workflow still downloads, verifies and
  installs its addon and patches `project.godot` for CI. MCP Python packages
  are still resolved by `uv run --with ...` at test time. The manual Web
  browser smoke still needs Playwright and a browser.
- The image is built for `linux/amd64` only. The upstream base image has no
  `linux/arm64` manifest, so the inherited Docker workflow is restricted to
  that platform.

## Runtime conventions

The image is built for GitHub Actions job containers as well as direct
`docker run` use:

- `SHELL` is bash. GitHub Actions still defaults `run` steps inside a job
  container to `sh`, so workflows using this image must set
  `defaults.run.shell: bash`.
- `HOME` is `/github/home`. The XDG config, cache, data and state directories
  live under `/opt/godot-ci` and are writable by root and by an unprivileged
  UID.
- The upstream export templates remain in their original location under
  `/root/.local/share/godot/export_templates`. They are exposed through
  `$XDG_DATA_HOME/godot/export_templates` by a symlink, and `/root` is
  execute-only so a non-root container user can read them without duplicating
  the templates. The Android editor settings are copied to
  `$XDG_CONFIG_HOME/godot`; `/root/debug.keystore` remains readable through
  the same traversal permission.
- Both execution modes are covered by the smoke test: the default root user
  and an unprivileged UID.

## Test and release

- `.github/workflows/test.yml` builds the image and runs
  `tests/image-smoke.sh` inside it as root and as an unprivileged UID. The
  smoke test is offline and checks the Godot version, export templates, system
  tools, Python/gdtoolkit, uv, permissions and `HOME`, generates a coverage
  report with `genhtml`, imports a minimal project under Xvfb, exports Linux
  and Web builds, and starts the exported Linux binary.
- `.github/workflows/docker.yml` (inherited from the template) builds and
  publishes `ghcr.io/disafronov/godot-ci` on pull requests and release tags,
  with the inherited Semantic Release rules. Release rules are unchanged; do
  not publish a release manually.
