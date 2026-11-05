-- Metabase variable: instrument (Text), default XAUUSD.
SELECT
    {{instrument}} AS instrument,
    (
        SELECT max(timestamp)
        FROM geonera.ticks FINAL
        WHERE instrument = {{instrument}}
    ) AS latest_tick,
    (
        SELECT max(timestamp)
        FROM geonera.candles FINAL
        WHERE instrument = {{instrument}}
    ) AS latest_candle,
    (
        SELECT sum(toUInt64(tick_count))
        FROM geonera.ticks_status FINAL
        WHERE instrument = {{instrument}} AND status = 'completed'
    ) AS ticks,
    (
        SELECT count()
        FROM geonera.candles FINAL
        WHERE instrument = {{instrument}}
    ) AS candles,
    (
        SELECT count()
        FROM geonera.candles_status FINAL
        WHERE instrument = {{instrument}} AND status = 'completed'
    ) AS completed_candle_statuses
;
