# syntax=docker/dockerfile:1.7

FROM golang:1.25.1-bookworm AS dukascopy-builder
WORKDIR /src
COPY dukascopy/go.mod dukascopy/go.sum ./
RUN --mount=type=cache,target=/go/pkg/mod go mod download
COPY dukascopy/*.go ./
ARG TARGETOS
ARG TARGETARCH
RUN go test ./... && \
    CGO_ENABLED=0 GOOS=${TARGETOS:-linux} GOARCH=${TARGETARCH} \
    go build -trimpath -ldflags="-s -w" -o /out/dukascopy .

FROM golang:1.25.1-bookworm AS ticks-builder
WORKDIR /src
COPY ticks/go.mod ticks/go.sum ./
RUN --mount=type=cache,target=/go/pkg/mod go mod download
COPY ticks/*.go ./
ARG TARGETOS
ARG TARGETARCH
RUN go test ./... && \
    CGO_ENABLED=0 GOOS=${TARGETOS:-linux} GOARCH=${TARGETARCH} \
    go build -trimpath -ldflags="-s -w" -o /out/ticks .

FROM debian:bookworm-slim
RUN apt-get update && \
    apt-get install -y --no-install-recommends bash ca-certificates curl tzdata && \
    rm -rf /var/lib/apt/lists/*

WORKDIR /work
COPY --from=dukascopy-builder /out/dukascopy /usr/local/bin/dukascopy
COPY --from=ticks-builder /out/ticks /usr/local/bin/ticks
COPY ingestion/worker/run-monthly.sh /usr/local/bin/run-monthly.sh
RUN chmod 0755 /usr/local/bin/dukascopy /usr/local/bin/ticks /usr/local/bin/run-monthly.sh && \
    mkdir -p /data/bi5 /data/reports

ENV TZ=UTC \
    INSTRUMENT=XAUUSD \
    START_MONTH=2011-01 \
    END_MONTH=2011-12 \
    DOWNLOAD_WORKERS=8 \
    BI5_ROOT=/data/bi5 \
    CLICKHOUSE_HOST=geonera-clickhouse \
    CLICKHOUSE_HTTP_HOST=geonera-clickhouse \
    CLICKHOUSE_PORT=9000 \
    CLICKHOUSE_HTTP_PORT=8123 \
    CLICKHOUSE_DB=geonera \
    CLICKHOUSE_USER=geonera_admin \
    CLICKHOUSE_PASSWORD_FILE=/run/secrets/clickhouse_password

LABEL org.opencontainers.image.title="Geonera XAUUSD ingestion worker" \
      org.opencontainers.image.description="Serial monthly Dukascopy BI5 download, ClickHouse tick ingestion, validation, reporting, and cleanup" \
      org.opencontainers.image.source="local-geonera-workspace"

ENTRYPOINT ["/usr/local/bin/run-monthly.sh"]
