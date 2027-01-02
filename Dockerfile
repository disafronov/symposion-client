# syntax=docker/dockerfile:1

# Export the Godot Web client. The Godot CI image is linux/amd64 only, so the
# export stage runs on that platform even when the runtime image targets arm64.
FROM --platform=linux/amd64 barichello/godot-ci:4.7.2@sha256:cdcca31e9194fd59a68a63f4b1b9c3981716819c520cd6f7966c5d72ca7246bd AS build

WORKDIR /src

COPY project.godot export_presets.cfg ./
COPY src ./src
COPY profiles ./profiles
RUN mkdir -p /srv \
    && godot --headless --path . --editor --import \
    && godot --headless --path . --export-release "Web" /srv/index.html \
    && test -s /srv/index.html \
    && test -s /srv/index.js \
    && test -s /srv/index.wasm \
    && test -s /srv/index.pck

COPY web/symposion.js web/vendor/qrcode.js /srv/
COPY web/recovery.html /tmp/recovery.html

# Precompress large Web export assets; retain originals for clients without gzip.
RUN <<'PACKAGE'
set -eu
cd /srv
sed -i 's|src="/qrcode.js"|src="qrcode.js"|g; s|src="/symposion.js"|src="symposion.js"|g' index.html
# Insert recovery before any external scripts; retain Godot's native download retries.
grep -q '<head>' index.html
grep -q "setStatusMode('hidden');" index.html
sed -i '/<head>/r /tmp/recovery.html' index.html
sed -i "s/setStatusMode('hidden');/window.symposionLoaded(); setStatusMode('hidden');/" index.html
hash=$(find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum | cut -d ' ' -f 1)
mkdir -p "assets/$hash"
find . -mindepth 1 -maxdepth 1 ! -name assets -exec mv -t "assets/$hash" -- {} +
cat > index.html <<EOF
<!doctype html>
<meta charset="utf-8">
<title>Symposion</title>
<script>
const target = new URL("/assets/$hash/index.html", location.origin);
target.search = location.search;
if (location.pathname !== "/" && location.pathname !== "/index.html") {
    target.searchParams.set("__symposion_route", location.pathname);
}
target.hash = location.hash;
location.replace(target.href);
</script>
EOF
cat > unavailable.html <<'EOF'
<!doctype html>
<meta charset="utf-8">
<title>Symposion</title>
<body>Updating Symposion...</body>
EOF
cat /tmp/recovery.html >> unavailable.html
echo '<script>window.symposionRecover();</script>' >> unavailable.html
gzip -9 -n -k assets/*/index.wasm assets/*/index.pck assets/*/index.js
PACKAGE

# Serve the static Web export with nginx as an unprivileged user; runtime
# configuration is generated from environment variables by the entrypoint.
FROM nginxinc/nginx-unprivileged:1.31.7-alpine AS runtime

LABEL org.opencontainers.image.title="symposion-client" \
      org.opencontainers.image.description="Mobile-first Godot Web client for Symposion tables and the free rock-paper-scissors reference game" \
      org.opencontainers.image.source="https://github.com/disafronov/symposion-client" \
      org.opencontainers.image.licenses="Apache-2.0"

ENV SYMPOSION_SERVER_URL="" \
    SYMPOSION_TELEGRAM_APP_URL="" \
    NGINX_ENVSUBST_OUTPUT_DIR=/tmp \
    NGINX_ENVSUBST_FILTER="^SYMPOSION_(SERVER_URL|TELEGRAM_APP_URL)$"

USER root
RUN find /usr/share/nginx/html -mindepth 1 -delete

COPY docker/nginx.conf /etc/nginx/conf.d/default.conf
COPY docker/config.js.template /etc/nginx/templates/config.js.template
COPY --from=build /srv/ /usr/share/nginx/html/

USER 101
EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
  CMD wget -q -O /dev/null http://127.0.0.1:8080/ || exit 1
