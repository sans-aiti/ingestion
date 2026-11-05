/*
XAUUSD daily cumulative seasonality.

Every complete historical year is rebased to 0% at its first D1 candle. The
historical line is the average year-to-date return for the same calendar day
across complete years. The target year is shown separately and is never
included in its own historical benchmark.
*/
WITH
    2026 AS target_year,
    daily AS
    (
        SELECT
            toDate(timestamp) AS trading_date,
            toYear(timestamp) AS calendar_year,
            formatDateTime(timestamp, '%m-%d') AS month_day,
            toFloat64(open) AS open,
            toFloat64(close) AS close
        FROM geonera.candles FINAL
        WHERE instrument = 'XAUUSD'
          AND timeframe = 'd1'
    ),
    complete_years AS
    (
        SELECT
            calendar_year,
            argMin(open, trading_date) AS first_open,
            count() AS trading_days,
            min(trading_date) AS first_date,
            max(trading_date) AS last_date
        FROM daily
        WHERE calendar_year < target_year
        GROUP BY calendar_year
        HAVING trading_days >= 240
           AND toMonth(first_date) = 1
           AND toMonth(last_date) = 12
    ),
    historical_paths AS
    (
        SELECT
            d.month_day,
            100.0 * (d.close / y.first_open - 1.0) AS cumulative_return_pct
        FROM daily AS d
        INNER JOIN complete_years AS y USING (calendar_year)
        WHERE d.month_day != '02-29'
    ),
    historical_average AS
    (
        SELECT
            toDate(concat(toString(target_year), '-', month_day)) AS plot_date,
            avg(cumulative_return_pct) AS historical_seasonality_pct
        FROM historical_paths
        GROUP BY month_day
    ),
    target_year_start AS
    (
        SELECT argMin(open, trading_date) AS first_open
        FROM daily
        WHERE calendar_year = target_year
    ),
    target_year_path AS
    (
        SELECT
            d.trading_date AS plot_date,
            CAST(
                100.0 * (d.close / s.first_open - 1.0),
                'Nullable(Float64)'
            ) AS actual_target_year_pct
        FROM daily AS d
        CROSS JOIN target_year_start AS s
        WHERE d.calendar_year = target_year
    )
SELECT
    plot_date,
    round(
        if(plot_date = toDate('2026-01-01'), 0.0, historical_seasonality_pct),
        2
    ) AS historical_seasonality_pct,
    if(
        plot_date = toDate('2026-01-01'),
        CAST(0.0, 'Nullable(Float64)'),
        round(actual_target_year_pct, 2)
    ) AS actual_2026_pct
FROM historical_average
LEFT JOIN target_year_path USING (plot_date)
ORDER BY plot_date;
