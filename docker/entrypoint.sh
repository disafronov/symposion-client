#!/bin/sh
# Generate runtime configuration through the upstream nginx entrypoint hook.

set -eu

SERVER_URL="${SYMPOSION_SERVER_URL:-}"
TELEGRAM_APP_URL="${SYMPOSION_TELEGRAM_APP_URL:-}"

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
validate_value SYMPOSION_TELEGRAM_APP_URL "$TELEGRAM_APP_URL"

SERVER_URL="$(strip_trailing_slashes "$SERVER_URL")"
TELEGRAM_APP_URL="$(strip_trailing_slashes "$TELEGRAM_APP_URL")"

if [ -n "$TELEGRAM_APP_URL" ]; then
    case "$TELEGRAM_APP_URL" in
        https://t.me/*) ;;
        *)
            fail "SYMPOSION_TELEGRAM_APP_URL must be a https://t.me/ link"
            ;;
    esac
    telegram_app_path="${TELEGRAM_APP_URL#https://t.me/}"
    case "$telegram_app_path" in
        '' | /* | */ | */*/* | *[!A-Za-z0-9_/]*)
            fail "SYMPOSION_TELEGRAM_APP_URL must point to a bot or a named Mini App"
            ;;
    esac
fi

mkdir -p /tmp/symposion
umask 022

printf 'window.__SYMPOSION_CONFIG__ = {"serverUrl":"%s","telegramAppUrl":"%s"};\n' \
    "$SERVER_URL" "$TELEGRAM_APP_URL" > /tmp/symposion/config.js
