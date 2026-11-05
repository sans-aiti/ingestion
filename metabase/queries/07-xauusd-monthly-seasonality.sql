/*
XAUUSD monthly seasonality from daily candles.

Each monthly return is measured from the first daily open to the final daily
close. Months with fewer than 15 daily candles are excluded so partial data
does not distort the seasonality statistics.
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
        toMonth(month_start) AS month_no,
        100.0 * (last_close / first_open - 1.0) AS return_pct
    FROM monthly
)
SELECT
    month_no,
    multiIf(
        month_no = 1, 'Jan', month_no = 2, 'Feb', month_no = 3, 'Mar',
        month_no = 4, 'Apr', month_no = 5, 'May', month_no = 6, 'Jun',
        month_no = 7, 'Jul', month_no = 8, 'Aug', month_no = 9, 'Sep',
        month_no = 10, 'Oct', month_no = 11, 'Nov', 'Dec'
    ) AS month,
    round(avg(return_pct), 2) AS average_return_pct,
    round(medianExact(return_pct), 2) AS median_return_pct,
    round(100.0 * countIf(return_pct > 0) / count(), 1) AS positive_month_pct,
    round(min(return_pct), 2) AS worst_return_pct,
    round(max(return_pct), 2) AS best_return_pct,
    count() AS sample_years
FROM monthly_returns
GROUP BY month_no
ORDER BY month_no;
