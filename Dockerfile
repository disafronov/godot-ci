# Preprovisioned Godot CI image derived from the upstream Godot CI image.
# The tag is pinned to the linux/amd64 manifest digest. The upstream tag has
# no linux/arm64 manifest, so only linux/amd64 is built and published.

FROM barichello/godot-ci:4.7.2@sha256:cdcca31e9194fd59a68a63f4b1b9c3981716819c520cd6f7966c5d72ca7246bd

SHELL ["/bin/bash", "-c"]

ARG UV_VERSION=0.14.0
ARG UV_SHA256=5ef099434875a9c9178db4c6d058b829f9b0619aaf9258ee38dec848acc216b9
ARG PYTHON_VERSION=3.13.18
ARG GDTOOLKIT_VERSION=4.5.0
ARG GODOT_VERSION=4.7.2

# Install only packages missing from the upstream image. The list covers the
# game CI jobs: fontconfig for every Godot process, make for the Makefile,
# X11/GL/audio libraries and Xvfb for graphical editor runs, lcov for coverage
# reports, curl/zstd for downloads and cache actions, and python3
# (/usr/bin/python3) for the launcher fixture's hardcoded shebang.
RUN apt-get update \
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
        python3 \
        xvfb \
        zstd \
    && rm -rf /var/lib/apt/lists/*

# Install uv and a managed Python 3.13 runtime with the pinned gdtoolkit.
# The venv is prepended to PATH so python/python3 resolve to 3.13 while
# /usr/bin/python3 remains the Ubuntu 3.12 interpreter expected by the
# hardcoded shebang in the launcher fixture.
ENV UV_PYTHON_INSTALL_DIR=/opt/godot-ci/python \
    UV_CACHE_DIR=/opt/godot-ci/cache/uv

RUN set -eux; \
    arch="$(dpkg --print-architecture)"; \
    case "$arch" in \
        amd64) uv_arch="x86_64" ;; \
        *) echo "Unsupported architecture: ${arch}" >&2; exit 1 ;; \
    esac; \
    curl -fsSL --retry 3 -o /tmp/uv.tar.gz \
        "https://github.com/astral-sh/uv/releases/download/${UV_VERSION}/uv-${uv_arch}-unknown-linux-gnu.tar.gz"; \
    echo "${UV_SHA256}  /tmp/uv.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/uv.tar.gz -C /tmp; \
    install -m 0755 "/tmp/uv-${uv_arch}-unknown-linux-gnu/uv" /usr/local/bin/uv; \
    install -m 0755 "/tmp/uv-${uv_arch}-unknown-linux-gnu/uvx" /usr/local/bin/uvx; \
    rm -rf /tmp/uv.tar.gz "/tmp/uv-${uv_arch}-unknown-linux-gnu"; \
    uv python install "${PYTHON_VERSION}"; \
    python_bin="$(uv python find "${PYTHON_VERSION}")"; \
    uv venv --python "${python_bin}" --seed /opt/godot-ci/venv; \
    uv pip install --python /opt/godot-ci/venv/bin/python "gdtoolkit==${GDTOOLKIT_VERSION}"; \
    ln -sf /opt/godot-ci/venv/bin/gdformat /usr/local/bin/gdformat; \
    ln -sf /opt/godot-ci/venv/bin/gdlint /usr/local/bin/gdlint; \
    chmod -R a+rX /opt/godot-ci/python /opt/godot-ci/venv

# Follow GitHub Actions job-container conventions explicitly: bash is selected
# above; HOME is the conventional /github/home; all XDG directories are
# writable by root and by unprivileged UIDs. Export templates and the Android
# editor settings stay in the upstream locations under /root. The templates
# are exposed through XDG_DATA_HOME with a symlink, and /root stays traversable
# (execute-only) so a non-root job user can read them without copying 2 GB.
ENV HOME=/github/home \
    XDG_CONFIG_HOME=/opt/godot-ci/config \
    XDG_CACHE_HOME=/opt/godot-ci/cache \
    XDG_DATA_HOME=/opt/godot-ci/data \
    XDG_STATE_HOME=/opt/godot-ci/state \
    PIP_CACHE_DIR=/opt/godot-ci/cache/pip \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PIP_ROOT_USER_ACTION=ignore \
    GODOT_VERSION=${GODOT_VERSION} \
    PATH=/opt/godot-ci/venv/bin:/usr/lib/android-sdk/cmdline-tools/cmdline-tools/bin:/opt/butler/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

RUN set -eux; \
    mkdir -p /github/home \
             /opt/godot-ci/config \
             /opt/godot-ci/cache \
             /opt/godot-ci/data/godot \
             /opt/godot-ci/state; \
    cp -a /root/.config/godot /opt/godot-ci/config/; \
    chmod -R a+rwX /opt/godot-ci/config; \
    ln -s /root/.local/share/godot/export_templates /opt/godot-ci/data/godot/export_templates; \
    chmod 711 /root; \
    chmod 1777 /github/home /opt/godot-ci/config /opt/godot-ci/cache \
        /opt/godot-ci/data /opt/godot-ci/data/godot /opt/godot-ci/state
