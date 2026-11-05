-- Table/bar panel for ClickHouse active-part storage.
SELECT
    database,
    table,
    sum(rows) AS physical_rows,
    sum(data_compressed_bytes) AS compressed_bytes,
    formatReadableSize(sum(data_compressed_bytes)) AS compressed_size,
    count() AS active_parts
FROM system.parts
WHERE active AND database = 'geonera'
GROUP BY database, table
ORDER BY compressed_bytes DESC
;
