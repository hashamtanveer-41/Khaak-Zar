# Using the Database Reports workspace

Sign in as an officer, open **Database Reports** in the sidebar (or `?page=database-reports`). All tabs are officer-only
and read-only except the Transaction Lab, which always rolls back.

| Tab | Purpose |
|---|---|
| SQL Reports | 16 fixed, allowlisted queries with results and SQL. |
| Schema & ER Design | Live catalog: columns, keys, relationships, normalization notes. |
| Views, Triggers & Routines | Real stored definitions of 5 views, 5 routines, 4 triggers and all indexes. |
| Live SQL Log | Newest statements the app sent to PostgreSQL, with timing and rows. Filter by type or origin, pause, clear. Values are never stored. |
| Performance | Exact row counts, sizes, index usage, and an EXPLAIN (ANALYZE, BUFFERS) viewer for any report. |
| Transaction Lab | Commit, rollback and failed-registration demonstration. |

The log lives in memory of the API process (last 300 statements) and is lost on restart.
