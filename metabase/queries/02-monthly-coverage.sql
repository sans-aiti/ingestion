-- Table/conditional-formatting panel. Variable: instrument (Text), default XAUUSD.
WITH
tick_months AS
(
    SELECT
        toStartOfMonth(hour_timestamp) AS month,
        count() AS status_hours,
        countIf(status = 'completed') AS completed_hours,
        sum(toUInt64(tick_count)) AS ticks
    FROM geonera.ticks_status FINAL
    WHERE instrument = {{instrument}}
    GROUP BY month
),
candle_months AS
(
    SELECT
        toStartOfMonth(day_timestamp) AS month,
        uniqExact((day_timestamp, timeframe)) AS completed_candle_statuses
    FROM geonera.candles_status FINAL
    WHERE instrument = {{instrument}} AND status = 'completed'
    GROUP BY month
)
SELECT
    t.month,
    dateDiff('hour', t.month, addMonths(t.month, 1)) AS expected_hours,
    t.status_hours,
    t.completed_hours,
    t.ticks,
    dateDiff('day', t.month, addMonths(t.month, 1)) *
        (SELECT count() FROM geonera.timeframes WHERE is_active = true AND name != 'w1') AS expected_candle_statuses,
    coalesce(c.completed_candle_statuses, 0) AS completed_candle_statuses,
    t.completed_hours = expected_hours AS ticks_complete,
    completed_candle_statuses = expected_candle_statuses AS candles_complete
FROM tick_months AS t
LEFT JOIN candle_months AS c USING (month)
ORDER BY month
;
