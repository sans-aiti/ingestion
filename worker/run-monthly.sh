#!/usr/bin/env bash
set -Eeuo pipefail

log() {
    printf '%s\t%s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$*"
}

fail() {
    log "FATAL\t$*"
    exit 1
}

require_command() {
    command -v "$1" >/dev/null 2>&1 || fail "Required command not found: $1"
}

require_command curl
require_command date
require_command find

[[ ${START_MONTH:-} =~ ^[0-9]{4}-[0-9]{2}$ ]] || fail "START_MONTH must use YYYY-MM"
[[ ${END_MONTH:-} =~ ^[0-9]{4}-[0-9]{2}$ ]] || fail "END_MONTH must use YYYY-MM"
[[ ${INSTRUMENT:-} == XAUUSD ]] || fail "This worker image is scoped to INSTRUMENT=XAUUSD"
[[ ${DOWNLOAD_WORKERS:-} =~ ^[0-9]+$ ]] || fail "DOWNLOAD_WORKERS must be an integer"
(( DOWNLOAD_WORKERS >= 1 && DOWNLOAD_WORKERS <= 100 )) || fail "DOWNLOAD_WORKERS must be between 1 and 100"

export TZ=UTC
export BI5_ROOT=${BI5_ROOT:-/data/bi5}
export CLICKHOUSE_HOST=${CLICKHOUSE_HOST:-geonera-clickhouse}
export CLICKHOUSE_HTTP_HOST=${CLICKHOUSE_HTTP_HOST:-$CLICKHOUSE_HOST}
export CLICKHOUSE_PORT=${CLICKHOUSE_PORT:-9000}
export CLICKHOUSE_HTTP_PORT=${CLICKHOUSE_HTTP_PORT:-8123}
export CLICKHOUSE_DB=${CLICKHOUSE_DB:-geonera}
export CLICKHOUSE_USER=${CLICKHOUSE_USER:-geonera_admin}
export CLICKHOUSE_PASSWORD_FILE=${CLICKHOUSE_PASSWORD_FILE:-/run/secrets/clickhouse_password}

if [[ -z ${CLICKHOUSE_PASSWORD:-} ]]; then
    [[ -r $CLICKHOUSE_PASSWORD_FILE ]] || fail "ClickHouse password file is not readable"
    CLICKHOUSE_PASSWORD=$(tr -d '\r\n' < "$CLICKHOUSE_PASSWORD_FILE")
    export CLICKHOUSE_PASSWORD
fi
[[ -n $CLICKHOUSE_PASSWORD ]] || fail "ClickHouse password is empty"

start_date="${START_MONTH}-01"
end_month_date="${END_MONTH}-01"
end_exclusive=$(date -u -d "$end_month_date +1 month" '+%Y-%m-%d')
[[ $(date -u -d "$start_date" '+%Y-%m-%d') == "$start_date" ]] || fail "Invalid START_MONTH"
[[ $(date -u -d "$end_month_date" '+%Y-%m-%d') == "$end_month_date" ]] || fail "Invalid END_MONTH"
(( $(date -u -d "$start_date" '+%s') < $(date -u -d "$end_exclusive" '+%s') )) || fail "START_MONTH must not be after END_MONTH"

mkdir -p "$BI5_ROOT" /data/reports

clickhouse_query() {
    local query=$1
    curl --fail --silent --show-error \
        --connect-timeout 10 --max-time 180 \
        --retry 4 --retry-delay 2 --retry-all-errors \
        --user "$CLICKHOUSE_USER:$CLICKHOUSE_PASSWORD" \
        --data-binary "$query" \
        "http://${CLICKHOUSE_HTTP_HOST}:${CLICKHOUSE_HTTP_PORT}/?database=${CLICKHOUSE_DB}&default_format=TabSeparatedRaw"
}

wait_for_clickhouse() {
    local attempt
    for attempt in $(seq 1 30); do
        if [[ $(clickhouse_query 'SELECT 1' 2>/dev/null || true) == 1 ]]; then
            log "CLICKHOUSE_READY\tHost=${CLICKHOUSE_HOST}:${CLICKHOUSE_PORT}"
            return
        fi
        sleep 2
    done
    fail "ClickHouse did not become ready"
}

expected_hours() {
    local month_start=$1
    local next_month=$2
    printf '%s\n' $(( ($(date -u -d "$next_month" '+%s') - $(date -u -d "$month_start" '+%s')) / 3600 ))
}

validate_month() {
    local month_start=$1
    local next_month=$2
    local result
    result=$(clickhouse_query "
SELECT
    (SELECT count() FROM geonera.ticks_status FINAL WHERE instrument='XAUUSD' AND hour_timestamp>=toDateTime('${month_start} 00:00:00','UTC') AND hour_timestamp<toDateTime('${next_month} 00:00:00','UTC')),
    (SELECT countIf(tick_count>0) FROM geonera.ticks_status FINAL WHERE instrument='XAUUSD' AND hour_timestamp>=toDateTime('${month_start} 00:00:00','UTC') AND hour_timestamp<toDateTime('${next_month} 00:00:00','UTC')),
    (SELECT countIf(tick_count=0) FROM geonera.ticks_status FINAL WHERE instrument='XAUUSD' AND hour_timestamp>=toDateTime('${month_start} 00:00:00','UTC') AND hour_timestamp<toDateTime('${next_month} 00:00:00','UTC')),
    (SELECT sum(tick_count) FROM geonera.ticks_status FINAL WHERE instrument='XAUUSD' AND hour_timestamp>=toDateTime('${month_start} 00:00:00','UTC') AND hour_timestamp<toDateTime('${next_month} 00:00:00','UTC')),
    (SELECT count() FROM geonera.ticks FINAL WHERE instrument='XAUUSD' AND timestamp>=toDateTime64('${month_start} 00:00:00',6,'UTC') AND timestamp<toDateTime64('${next_month} 00:00:00',6,'UTC')),
    (SELECT uniqExact(timestamp) FROM geonera.ticks FINAL WHERE instrument='XAUUSD' AND timestamp>=toDateTime64('${month_start} 00:00:00',6,'UTC') AND timestamp<toDateTime64('${next_month} 00:00:00',6,'UTC')),
    (SELECT countIf(bid<=0 OR ask<=0 OR ask<bid) FROM geonera.ticks FINAL WHERE instrument='XAUUSD' AND timestamp>=toDateTime64('${month_start} 00:00:00',6,'UTC') AND timestamp<toDateTime64('${next_month} 00:00:00',6,'UTC')),
    (SELECT count() FROM geonera.candles FINAL WHERE instrument='XAUUSD' AND timestamp>=toDateTime('${month_start} 00:00:00','UTC') AND timestamp<toDateTime('${next_month} 00:00:00','UTC'))")

    IFS=$'\t' read -r VALID_HOURS VALID_POPULATED VALID_EMPTY VALID_STATUS_TICKS VALID_ROWS VALID_UNIQUE VALID_INVALID VALID_CANDLES <<< "$result"
    [[ -n ${VALID_CANDLES:-} ]] || fail "Unexpected validation output for $month_start"
}

month_is_valid() {
    local expected=$1
    [[ $VALID_HOURS -eq $expected && \
       $((VALID_POPULATED + VALID_EMPTY)) -eq $expected && \
       $VALID_STATUS_TICKS -eq $VALID_ROWS && \
       $VALID_ROWS -eq $VALID_UNIQUE && \
       $VALID_INVALID -eq 0 && \
       $VALID_CANDLES -eq 0 ]]
}

download_month() {
    local month_start=$1
    local next_month=$2
    local expected=$3
    local key=${month_start:0:7}
    local year=${month_start:0:4}
    local year_directory="$BI5_ROOT/XAUUSD/$year"
    local attempt file_count backoff download_log

    mkdir -p "$year_directory"
    find "$year_directory" -maxdepth 1 -type f -name "XAUUSD-${key}-*.bi5.part" -delete
    export START_DATE=$month_start
    export END_DATE
    END_DATE=$(date -u -d "$next_month -1 day" '+%Y-%m-%d')

    download_log=$(mktemp)
    for attempt in $(seq 1 8); do
        log "DOWNLOAD\tMonth=$key\tAttempt=$attempt"
        if /usr/local/bin/dukascopy >"$download_log" 2>&1; then
            file_count=$(find "$year_directory" -maxdepth 1 -type f -name "XAUUSD-${key}-*.bi5" | wc -l)
            if [[ $file_count -eq $expected ]]; then
                rm -f -- "$download_log"
                return
            fi
        else
            file_count=$(find "$year_directory" -maxdepth 1 -type f -name "XAUUSD-${key}-*.bi5" | wc -l)
        fi
        log "DOWNLOAD_RETRY\tMonth=$key\tFiles=$file_count/$expected"
        tail -n 5 "$download_log" >&2 || true
        backoff=$((attempt * 15))
        (( backoff > 120 )) && backoff=120
        sleep "$backoff"
    done
    rm -f -- "$download_log"
    fail "Download remained incomplete for $key"
}

recycle_failed_downloads() {
    local import_log=$1
    local key=$2
    local year_directory=$3
    local failed_name

    while IFS= read -r failed_name; do
        [[ $failed_name == "XAUUSD-${key}-"*.bi5 ]] || continue
        if [[ -f "$year_directory/$failed_name" ]]; then
            rm -f -- "$year_directory/$failed_name"
            log "FAILED_BI5_REMOVED\tFile=$failed_name"
        fi
    done < <(grep '\[ERROR\]' "$import_log" | grep -oE 'XAUUSD-[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{2}\.bi5' | sort -u || true)
}

cleanup_month() {
    local key=$1
    local year=$2
    local year_directory="$BI5_ROOT/XAUUSD/$year"
    local file remaining

    if [[ -d $year_directory ]]; then
        while IFS= read -r -d '' file; do
            rm -f -- "$file"
        done < <(find "$year_directory" -maxdepth 1 -type f \( -name "XAUUSD-${key}-*.bi5" -o -name "XAUUSD-${key}-*.bi5.part" \) -print0)
    fi
    remaining=$(find "$year_directory" -maxdepth 1 -type f -name "XAUUSD-${key}-*.bi5" 2>/dev/null | wc -l)
    [[ $remaining -eq 0 ]] || fail "BI5 cleanup left $remaining files for $key"
}

write_report() {
    local report="/data/reports/xauusd-${START_MONTH}-to-${END_MONTH}.tsv"
    local temporary="${report}.tmp.$$"
    local current=$start_date next key expected

    printf 'month\texpected_hours\tstatus_hours\tpopulated_hours\tempty_hours\tticks\tunique_ticks\tduplicates\tinvalid\tcandles\n' > "$temporary"
    while [[ $(date -u -d "$current" '+%s') -lt $(date -u -d "$end_exclusive" '+%s') ]]; do
        next=$(date -u -d "$current +1 month" '+%Y-%m-%d')
        key=${current:0:7}
        expected=$(expected_hours "$current" "$next")
        validate_month "$current" "$next"
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
            "$key" "$expected" "$VALID_HOURS" "$VALID_POPULATED" "$VALID_EMPTY" \
            "$VALID_ROWS" "$VALID_UNIQUE" "$((VALID_ROWS - VALID_UNIQUE))" "$VALID_INVALID" "$VALID_CANDLES" >> "$temporary"
        current=$next
    done
    mv -f -- "$temporary" "$report"
    log "REPORT_READY\tPath=$report"
}

wait_for_clickhouse
log "RANGE_START\tInstrument=XAUUSD\tStart=$START_MONTH\tEnd=$END_MONTH\tWorkers=$DOWNLOAD_WORKERS"

current=$start_date
while [[ $(date -u -d "$current" '+%s') -lt $(date -u -d "$end_exclusive" '+%s') ]]; do
    next=$(date -u -d "$current +1 month" '+%Y-%m-%d')
    key=${current:0:7}
    year=${current:0:4}
    expected=$(expected_hours "$current" "$next")
    month_started=$(date -u '+%s')
    log "MONTH_START\tMonth=$key\tExpectedHours=$expected"

    validate_month "$current" "$next"
    if ! month_is_valid "$expected"; then
        download_month "$current" "$next" "$expected"
        import_log=$(mktemp)
        import_complete=0
        for attempt in $(seq 1 3); do
            log "IMPORT\tMonth=$key\tAttempt=$attempt"
            if ! /usr/local/bin/ticks >"$import_log" 2>&1; then
                tail -n 10 "$import_log" >&2 || true
            fi
            validate_month "$current" "$next"
            if [[ $VALID_ROWS -ne $VALID_UNIQUE || $VALID_INVALID -ne 0 || $VALID_CANDLES -ne 0 ]]; then
                rm -f -- "$import_log"
                fail "Integrity failure for $key: rows=$VALID_ROWS unique=$VALID_UNIQUE invalid=$VALID_INVALID candles=$VALID_CANDLES"
            fi
            if month_is_valid "$expected"; then
                import_complete=1
                break
            fi
            log "IMPORT_RETRY\tMonth=$key\tHours=$VALID_HOURS/$expected\tStatusTicks=$VALID_STATUS_TICKS\tRows=$VALID_ROWS"
            recycle_failed_downloads "$import_log" "$key" "$BI5_ROOT/XAUUSD/$year"
            download_month "$current" "$next" "$expected"
        done
        rm -f -- "$import_log"
        [[ $import_complete -eq 1 ]] || fail "Ingestion remained incomplete for $key"
    fi

    cleanup_month "$key" "$year"
    elapsed=$(( $(date -u '+%s') - month_started ))
    log "MONTH_OK\tMonth=$key\tTicks=$VALID_ROWS\tPopulated=$VALID_POPULATED\tEmpty=$VALID_EMPTY\tDuplicates=0\tInvalid=0\tCandles=0\tBI5=0\tSeconds=$elapsed"
    current=$next
done

write_report
log "RANGE_OK\tInstrument=XAUUSD\tStart=$START_MONTH\tEnd=$END_MONTH"
