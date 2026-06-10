# syntax=docker/dockerfile:1.7
# FamilyNido frontend — Angular 21 PWA served by nginx.
# Multi-stage: build bundle with Node, then ship static files on nginx:alpine.

ARG NODE_VERSION=22
ARG NGINX_VERSION=1.27

# ─── Build stage ────────────────────────────────────────────────────────────
FROM node:${NODE_VERSION}-alpine AS build
WORKDIR /src

COPY web/familynido-web/package.json web/familynido-web/package-lock.json ./
RUN npm ci --no-audit --no-fund

COPY web/familynido-web/ ./
RUN npx ng build --configuration production

# ─── Runtime stage ──────────────────────────────────────────────────────────
FROM nginx:${NGINX_VERSION}-alpine AS runtime

# Non-root nginx worker. The official nginx image's entrypoint processes
# *.template files in /etc/nginx/templates/ via envsubst, using the
# NGINX_ENVSUBST_VARS allowlist to avoid substituting nginx's own $host,
# $uri, $scheme etc. Output lands in /etc/nginx/conf.d/.
RUN rm -rf /usr/share/nginx/html/*

COPY deploy/nginx/default.conf.template /etc/nginx/templates/default.conf.template
COPY --from=build /src/dist/familynido-web/browser/ /usr/share/nginx/html/

# Informational — the actual port is set at runtime via the NGINX_PORT env
# var and the template above. Compose overrides this with a configurable
# healthcheck; the Dockerfile HEALTHCHECK here is a fallback for standalone
# container runs (port 8080).
EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
    CMD wget -qO- http://localhost:8080/healthz || exit 1

CMD ["nginx", "-g", "daemon off;"]
