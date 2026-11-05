-- Operational table for currently running ClickHouse queries.
SELECT
    elapsed,
    read_rows,
    formatReadableSize(memory_usage) AS memory,
    user,
    query_id,
    left(query, 300) AS query
FROM system.processes
WHERE query NOT ILIKE '%system.processes%'
ORDER BY elapsed DESC
;
