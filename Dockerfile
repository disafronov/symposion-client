# syntax=docker/dockerfile:1

# Build the static mobile-first web client.
FROM node:26.15-alpine3.25 AS build

WORKDIR /src

COPY package.json package-lock.json ./
RUN npm ci --no-audit --no-fund

COPY tsconfig.json vite.config.ts index.html ./
COPY src ./src
COPY public ./public
RUN npm run build

# Serve it with nginx as an unprivileged user; runtime configuration is
# generated from environment variables by the entrypoint.
FROM nginxinc/nginx-unprivileged:1.31.7-alpine AS runtime

LABEL org.opencontainers.image.title="symposion-client" \
      org.opencontainers.image.description="Mobile-first Symposion web client for tables and the free rock-paper-scissors reference game" \
      org.opencontainers.image.source="https://github.com/disafronov/symposion-client" \
      org.opencontainers.image.licenses="Apache-2.0"

COPY docker/nginx.conf /etc/nginx/conf.d/default.conf
COPY docker/security-headers.conf /etc/nginx/security-headers.conf
COPY --from=build /src/dist /usr/share/nginx/html
COPY --chmod=755 docker/entrypoint.sh /usr/local/bin/symposion-client-entrypoint

USER 101
EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
  CMD wget -q -O /dev/null http://127.0.0.1:8080/healthz || exit 1

ENTRYPOINT ["/usr/local/bin/symposion-client-entrypoint"]
