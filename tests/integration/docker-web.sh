#!/usr/bin/env bash
set -euo pipefail
: "${IMAGE:?Published image required}"
container=$(docker run -d -p 127.0.0.1::8080 \
  -e SYMPOSION_SERVER_URL=https://example.test \
  -e SYMPOSION_TELEGRAM_APP_URL=https://t.me/example_bot "$IMAGE")
tmp=$(mktemp -d)
cleanup() {
    rc=$?
    if (( rc != 0 )); then docker inspect "$container" || true; docker logs "$container" || true; fi
    docker rm -f "$container" >/dev/null || true
    rm -rf "$tmp"
}
trap cleanup EXIT
url="http://$(docker port "$container" 8080/tcp)"
deadline=$((SECONDS + 120))
while :; do
    status=$(docker inspect --format '{{.State.Status}} {{.State.Health.Status}}' "$container")
    case "$status" in
        "running healthy") break ;;
        "running starting") ;;
        *) echo "Container not ready: $status" >&2; exit 1 ;;
    esac
    if (( SECONDS >= deadline )); then
        echo "Timed out waiting for container health" >&2
        exit 1
    fi
    sleep 1
done
curl -fsS "$url/healthz"
curl -fsS -D "$tmp/headers" "$url/" -o "$tmp/loader"
grep -qi '^Cache-Control: no-store' "$tmp/headers"
asset=$(grep -oE '/assets/[0-9a-f]{64}/index\.html' "$tmp/loader")
curl -fsS "$url/join/test" -o "$tmp/route"
cmp "$tmp/loader" "$tmp/route"
curl -fsS -D "$tmp/headers" "$url/config.js" -o "$tmp/config.js"
grep -qi '^Cache-Control: no-store' "$tmp/headers"
grep -Fq '"serverUrl":"https://example.test"' "$tmp/config.js"
grep -Fq '"telegramAppUrl":"https://t.me/example_bot"' "$tmp/config.js"
mkdir "$tmp/dist"
for file in index.html index.js index.wasm index.pck symposion.js qrcode.js; do
    curl -fsS -D "$tmp/headers" "$url/${asset%/*}/$file" -o "$tmp/dist/$file"
    grep -qi '^Cache-Control: .*immutable' "$tmp/headers"
    test -s "$tmp/dist/$file"
done
curl -fsS -H 'Accept-Encoding: gzip' -D "$tmp/headers" "$url/${asset%/*}/index.wasm" -o "$tmp/wasm.gz"
grep -qi '^Content-Encoding: gzip' "$tmp/headers"
gzip -dc "$tmp/wasm.gz" | cmp - "$tmp/dist/index.wasm"
test "$(curl -s -D "$tmp/headers" -o "$tmp/unavailable" -w '%{http_code}' "$url${asset%/*}/missing")" = 503
grep -qi '^Retry-After: 1' "$tmp/headers"
grep -qi '^Cache-Control: no-store' "$tmp/headers"
grep -Fq 'window.symposionRecover();' "$tmp/unavailable"
python3 tests/check_export.py "$tmp/dist" --packaged
