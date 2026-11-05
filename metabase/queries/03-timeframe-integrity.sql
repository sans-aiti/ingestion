-- Integrity table. All *_ok columns must be true and invalid must be zero.
-- Variable: instrument (Text), default XAUUSD.
WITH
source AS
(
    SELECT sum(toUInt64(tick_count)) AS ticks
    FROM geonera.ticks_status FINAL
    WHERE instrument = {{instrument}} AND status = 'completed'
),
timeframe_stats AS
(
    SELECT
        toString(c.timeframe) AS timeframe,
        count() AS candle_rows,
        uniqExact(c.timestamp) AS unique_timestamps,
        sum(toUInt64(c.tick_count)) AS ticks,
        sum(c.total_bid_volume) AS bid_volume,
        sum(c.total_ask_volume) AS ask_volume,
        countIf(
            c.tick_count = 0 OR
            c.low > c.high OR
            c.open < c.low OR c.open > c.high OR
            c.close < c.low OR c.close > c.high OR
            c.min_spread < 0 OR
            c.min_spread > c.avg_spread OR c.avg_spread > c.max_spread
        ) AS invalid
    FROM geonera.candles AS c FINAL
    WHERE c.instrument = {{instrument}}
    GROUP BY c.timeframe
),
m1 AS
(
    SELECT bid_volume, ask_volume
    FROM timeframe_stats
    WHERE timeframe = 'm1'
)
SELECT
    tf.timeframe,
    tf.candle_rows,
    tf.ticks,
    tf.candle_rows = tf.unique_timestamps AS unique_ok,
    tf.ticks = source.ticks AS tick_count_ok,
    tf.bid_volume = m1.bid_volume AND tf.ask_volume = m1.ask_volume AS volume_ok,
    tf.invalid
FROM timeframe_stats AS tf
CROSS JOIN source
CROSS JOIN m1
ORDER BY tf.candle_rows DESC
;
