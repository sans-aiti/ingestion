/*
Year-by-month XAUUSD return matrix from daily candles.

The wide result is dashboard-friendly and preserves chronological rows. Empty
cells represent a month outside the available/complete candle range.
*/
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
),
monthly_returns AS
(
    SELECT
        toYear(month_start) AS year,
        toMonth(month_start) AS month_no,
        round(100.0 * (last_close / first_open - 1.0), 2) AS return_pct
    FROM monthly
)
SELECT
    year,
    maxIf(toNullable(return_pct), month_no = 1) AS Jan,
    maxIf(toNullable(return_pct), month_no = 2) AS Feb,
    maxIf(toNullable(return_pct), month_no = 3) AS Mar,
    maxIf(toNullable(return_pct), month_no = 4) AS Apr,
    maxIf(toNullable(return_pct), month_no = 5) AS May,
    maxIf(toNullable(return_pct), month_no = 6) AS Jun,
    maxIf(toNullable(return_pct), month_no = 7) AS Jul,
    maxIf(toNullable(return_pct), month_no = 8) AS Aug,
    maxIf(toNullable(return_pct), month_no = 9) AS Sep,
    maxIf(toNullable(return_pct), month_no = 10) AS Oct,
    maxIf(toNullable(return_pct), month_no = 11) AS Nov,
    maxIf(toNullable(return_pct), month_no = 12) AS Dec
FROM monthly_returns
GROUP BY year
ORDER BY year DESC;
