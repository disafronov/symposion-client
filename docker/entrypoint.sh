#!/bin/sh
# Generate runtime configuration and start the unprivileged nginx server.

set -eu

SERVER_URL="${SYMPOSION_SERVER_URL:-}"
PUBLIC_URL="${SYMPOSION_PUBLIC_URL:-}"
WIRE_VERSION="${SYMPOSION_WIRE_VERSION:-1}"
AUTH_PATH="${SYMPOSION_TELEGRAM_AUTH_PATH:-/api/v1/auth/telegram}"

fail() {
    echo "symposion-client: $*" >&2
    exit 1
}

validate_value() {
    name="$1"
    value="$2"
    case "$value" in
        *\"* | *\\* | *\'* | *\<* | *\>*)
            fail "$name contains unsupported characters"
            ;;
    esac
    if [ "$(printf '%s' "$value" | LC_ALL=C tr -d '[:space:]')" != "$value" ]; then
        fail "$name must not contain whitespace"
    fi
}

strip_trailing_slashes() {
    value="$1"
    while [ "${value%/}" != "$value" ]; do
        value="${value%/}"
    done
    printf '%s' "$value"
}

validate_value SYMPOSION_SERVER_URL "$SERVER_URL"
validate_value SYMPOSION_PUBLIC_URL "$PUBLIC_URL"
validate_value SYMPOSION_TELEGRAM_AUTH_PATH "$AUTH_PATH"

SERVER_URL="$(strip_trailing_slashes "$SERVER_URL")"
PUBLIC_URL="$(strip_trailing_slashes "$PUBLIC_URL")"

case "$WIRE_VERSION" in
    ''|*[!0-9]*)
        fail "SYMPOSION_WIRE_VERSION must be a positive integer"
        ;;
esac

if [ "$WIRE_VERSION" -lt 1 ]; then
    fail "SYMPOSION_WIRE_VERSION must be a positive integer"
fi

case "$AUTH_PATH" in
    /*) ;;
    *)
        fail "SYMPOSION_TELEGRAM_AUTH_PATH must be an absolute path"
        ;;
esac

case "$AUTH_PATH" in
    //*)
        fail "SYMPOSION_TELEGRAM_AUTH_PATH must be a single-slash absolute path"
        ;;
esac

mkdir -p /tmp/symposion
umask 022

printf 'window.__SYMPOSION_CONFIG__ = {"serverUrl":"%s","publicUrl":"%s","wireVersion":%s,"telegramAuthPath":"%s"};\n' \
    "$SERVER_URL" "$PUBLIC_URL" "$WIRE_VERSION" "$AUTH_PATH" > /tmp/symposion/config.js

exec nginx -g 'daemon off;'
