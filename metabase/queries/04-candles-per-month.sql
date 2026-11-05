-- Stacked time-series/bar panel. Variable: instrument (Text), default XAUUSD.
SELECT
    toStartOfMonth(timestamp) AS month,
    toString(timeframe) AS timeframe,
    count() AS candles,
    sum(toUInt64(tick_count)) AS ticks
FROM geonera.candles FINAL
WHERE instrument = {{instrument}}
GROUP BY month, timeframe
ORDER BY month, timeframe
;
