# Preprovisioned Godot CI image derived from the upstream Godot CI image.
# The tag is pinned to the linux/amd64 manifest digest. The upstream tag has
# no linux/arm64 manifest, so only linux/amd64 is built and published.

FROM ghcr.io/astral-sh/uv:0.14.0 AS uv

FROM barichello/godot-ci:4.7.2@sha256:cdcca31e9194fd59a68a63f4b1b9c3981716819c520cd6f7966c5d72ca7246bd

COPY --from=uv /uv /uvx /usr/local/bin/

# Install only packages missing from the upstream image. The list covers the
# game CI jobs: fontconfig for every Godot process, make for the Makefile,
# X11/GL/audio libraries and Xvfb for graphical editor runs, lcov for coverage
# reports, curl/zstd for downloads and cache actions, and python3
# (/usr/bin/python3) for the launcher fixture's hardcoded shebang.
RUN rm -f /etc/apt/apt.conf.d/docker-clean

RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        curl \
        fontconfig \
        lcov \
        libasound2t64 \
        libdbus-1-3 \
        libegl1 \
        libgl1 \
        libgl1-mesa-dri \
        libgles2 \
        libpulse0 \
        libx11-6 \
        libxcursor1 \
        libxext6 \
        libxfixes3 \
        libxi6 \
        libxinerama1 \
        libxkbcommon0 \
        libxrandr2 \
        libxrender1 \
        make \
        python-is-python3 \
        python3 \
        python3-venv \
        xvfb \
        zstd

WORKDIR /opt/godot-ci

# Install the declarative Python tooling from pyproject.toml and uv.lock into
# a venv. The uv cache is a build-only cache mount and is not stored in the
# image.
RUN --mount=type=bind,source=pyproject.toml,target=pyproject.toml \
    --mount=type=bind,source=uv.lock,target=uv.lock \
    --mount=type=cache,target=/root/.cache/uv \
    UV_LINK_MODE=copy \
    UV_PROJECT_ENVIRONMENT=/opt/godot-ci/venv \
    uv sync --locked --no-dev --no-install-project --python /usr/bin/python3

ENV PATH="/opt/godot-ci/venv/bin:${PATH}"
