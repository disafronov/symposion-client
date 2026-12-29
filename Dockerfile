# syntax=docker/dockerfile:1

# Build a minimal Godot 4.7.2 Web export template. The emsdk image digest and
# Godot source commit are pinned; all optional engine modules except the ones
# used by this client are disabled, along with 3D, physics, navigation and XR,
# to reduce the exported index.wasm size.
FROM --platform=linux/amd64 emscripten/emsdk:4.0.11@sha256:f8a157011b8fa61bdaab875bb1f0f08695229dffe086448d14b53538cae16bd3 AS web-template

ARG GODOT_TAG=4.7.2-stable
ARG GODOT_COMMIT=ed1daf0bf001b61586d9930840f2f1394096c079
ARG SCONS_VERSION=4.11.1

ENV EM_CONFIG=/emsdk/.emscripten

WORKDIR /godot

RUN python3 -m pip install --no-cache-dir --break-system-packages "scons==${SCONS_VERSION}"

RUN git clone --depth 1 --branch "${GODOT_TAG}" --recurse-submodules --shallow-submodules \
        https://github.com/godotengine/godot.git . \
    && test "$(git rev-parse HEAD)" = "${GODOT_COMMIT}"

# The client needs GDScript, Freetype/TextServer for the UI, SVG icons and
# RegEx; Brotli stays enabled because the default theme font is embedded as
# WOFF2. Everything else is excluded. Threads are disabled to match the export
# preset ("variant/thread_support=false").
RUN python3 -m SCons --jobs="$(nproc)" platform=web target=template_release production=yes threads=no \
        disable_3d=yes \
        disable_physics_2d=yes \
        disable_physics_3d=yes \
        disable_navigation_2d=yes \
        disable_navigation_3d=yes \
        disable_xr=yes \
        modules_enabled_by_default=no \
        module_gdscript_enabled=yes \
        module_freetype_enabled=yes \
        module_text_server_adv_enabled=yes \
        module_svg_enabled=yes \
        module_regex_enabled=yes \
        graphite=no \
        minizip=no \
    && install -D -m 0644 "bin/godot.web.template_release.wasm32.nothreads.zip" /out/web_nothreads_release.zip

# Export the Godot Web client. The Godot CI image is linux/amd64 only, so the
# export stage runs on that platform even when the runtime image targets arm64.
FROM --platform=linux/amd64 barichello/godot-ci:4.7.2@sha256:cdcca31e9194fd59a68a63f4b1b9c3981716819c520cd6f7966c5d72ca7246bd AS build

# Replace the stock release template with the minimal template built above.
COPY --from=web-template /out/web_nothreads_release.zip /root/.local/share/godot/export_templates/4.7.2.stable/web_nothreads_release.zip

WORKDIR /src

COPY project.godot export_presets.cfg ./
COPY src ./src
RUN mkdir -p dist \
    && godot --headless --path . --editor --import \
    && godot --headless --path . --export-release "Web" dist/index.html \
    && test -s dist/index.html \
    && test -s dist/index.js \
    && test -s dist/index.wasm \
    && test -s dist/index.pck

COPY web/symposion.js web/vendor/qrcode.js ./dist/

# Precompress large Web export assets; retain originals for clients without gzip.
RUN gzip -9 -k dist/index.wasm dist/index.pck dist/index.js

# Serve the static Web export with nginx as an unprivileged user; runtime
# configuration is generated from environment variables by the entrypoint.
FROM nginxinc/nginx-unprivileged:1.31.7-alpine AS runtime

LABEL org.opencontainers.image.title="symposion-client" \
      org.opencontainers.image.description="Mobile-first Godot Web client for Symposion tables and the free rock-paper-scissors reference game" \
      org.opencontainers.image.source="https://github.com/disafronov/symposion-client" \
      org.opencontainers.image.licenses="Apache-2.0"

COPY docker/nginx.conf /etc/nginx/conf.d/symposion.conf
COPY docker/compression.conf /etc/nginx/conf.d/compression.conf
COPY docker/security-headers.conf /etc/nginx/security-headers.conf
COPY --from=build /src/dist /usr/share/nginx/html
COPY --chmod=755 docker/entrypoint.sh /docker-entrypoint.d/40-symposion-config.sh

USER 101
EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
  CMD wget -q -O /dev/null http://127.0.0.1:8080/healthz || exit 1
