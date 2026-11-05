/* Monthly XAUUSD returns for trend and outlier inspection. */
WITH monthly AS
(
    SELECT
        toStartOfMonth(timestamp) AS month_start,
        argMin(toFloat64(open), timestamp) AS first_open,
        argMax(toFloat64(close), timestamp) AS last_close,
        count() AS trading_days
    FROM geonera.candles FINAL
    WHERE instrument = 'XAUUSD'
      AND timeframe = 'd1'
    GROUP BY month_start
    HAVING trading_days >= 15
)
SELECT
    month_start,
    round(100.0 * (last_close / first_open - 1.0), 2) AS return_pct,
    trading_days
FROM monthly
ORDER BY month_start;
