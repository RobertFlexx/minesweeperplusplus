# Minesweeper++ online server. Build from the project root:
#   docker build -t minesweeper-server .
# See HOSTING.md for the compose + Cloudflare Tunnel setup.

ARG GO_VERSION=1.23
ARG ALPINE_VERSION=3.20

FROM golang:${GO_VERSION}-alpine AS build
WORKDIR /build
COPY online/ ./
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/ms-server ./cmd/server

FROM alpine:${ALPINE_VERSION}
RUN adduser -S -D -H -u 10001 -G nogroup -h /data -s /sbin/nologin minesweeper \
 && install -d -o minesweeper -m 0700 /data
COPY --from=build /out/ms-server /usr/local/bin/ms-server
USER minesweeper
WORKDIR /data
VOLUME /data
EXPOSE 8848
# The server only serves plain HTTP on loopback; cloudflared shares this
# container's network namespace and reaches it at 127.0.0.1:8848.
HEALTHCHECK --interval=30s --timeout=3s --start-period=5s \
  CMD wget -qO- http://127.0.0.1:8848/readyz >/dev/null || exit 1
ENTRYPOINT ["ms-server"]
CMD ["-listen", "127.0.0.1:8848", "-data", "/data/accounts.json"]
