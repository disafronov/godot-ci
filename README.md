# godot-ci

Preprovisioned Godot CI image for `disafronov/greed-is-not-good`, derived from the upstream `barichello/godot-ci` image and published as `ghcr.io/disafronov/godot-ci`.

The upstream image supplies the Godot editor, export templates, Android SDK/NDK, Java, butler and the other base tools. This image only installs the missing packages and Python tooling that the game workflows need, so jobs no longer provision them on every run.

## Image contents

- Linux/X11/GL/audio libraries, fontconfig, make, Xvfb, lcov, curl, zstd, and the system Python packages used by scripts with a `/usr/bin/python3` shebang.
- `uv`/`uvx` copied from the official Astral image. The Python tooling is declared in `pyproject.toml`, locked in `uv.lock`, and installed using the distribution Python's local installation scheme (`/usr/local`) via `uv export --locked` and `uv pip install`. No additional virtual environment or PATH override is needed; `/usr/bin/python3` can import the same tooling used by `gdformat`, `gdlint` and `pre-commit`. Dependabot tracks the `uv` ecosystem alongside Docker and GitHub Actions.
- The upstream home directory, editor settings and export templates are left untouched. Nano Coverage stays in the game workflow because it is a native Godot extension matched to the project; MCP Python packages are still resolved by `uv run --with ...` at test time.
- The image is built for `linux/amd64` only. The upstream base image has no `linux/arm64` manifest.

## Runtime conventions

- `SHELL` is bash. GitHub Actions still defaults `run` steps inside a job container to `sh`, so workflows using this image must set `defaults.run.shell: bash`.

## Test and release

- `.github/workflows/test.yml` runs the expectation derivation unit tests, waits for the `pr-<number>-<sha>` image published by `docker.yml`, and runs `tests/image-smoke.sh` inside it. The smoke test is offline and derives the expected Godot release, template and editor-settings names from the `barichello/godot-ci` tag in `Dockerfile` and the gdtoolkit version from `pyproject.toml`/`uv.lock`; it then checks the Godot version, required export templates, system tools, Python/gdtoolkit/pre-commit, uv, coverage reporting with `genhtml`, project import under Xvfb, Linux and Web exports, and the exported Linux binary.
- `.github/workflows/docker.yml` (inherited from the template) builds and publishes `ghcr.io/disafronov/godot-ci` on pull requests and release tags, with the inherited Semantic Release rules. Release rules are unchanged; do not publish a release manually.
