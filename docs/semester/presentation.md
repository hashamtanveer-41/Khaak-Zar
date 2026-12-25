# 10-minute presentation and live demo outline

| Min | Topic | What to show |
|---|---|---|
| 0:00-1:30 | Problem and users | Agriculture officers need one trustworthy record of farmers, parcels, seasons and advice. See the Requirements section of README.md. |
| 1:30-3:30 | ER diagram | The Mermaid diagram in README.md, or the Schema & ER Design tab. Walk one path: farmer, field, crop season, irrigation decision. |
| 3:30-5:00 | Normalization | One decomposition example, and the documented exceptions (derived area, owner attributes). |
| 5:00-7:00 | Live SQL | Database Reports, SQL Reports tab. Run a join, an aggregate with HAVING, the correlated subquery, then the window-function rewrite. |
| 7:00-8:00 | Live SQL Log | Click around the app in another tab, then show the Live SQL Log: the real statements, timings and row counts. |
| 8:00-9:00 | Triggers and transactions | Transaction Lab: success, rollback, failed registration. Then update a farmer's village and show the location audit report. |
| 9:00-10:00 | Optimization and wrap-up | Performance tab EXPLAIN on a report. Quote the benchmark table in optimization.md. Limitations and who did what. |

Before the demo: load the coursework data into a fresh `aquaproof_test_coursework` database (see README.md), start the
backend and frontend, sign in as an officer, and open `?page=database-reports`. Run the Transaction Lab once to check it.
Keep WhatsApp background jobs off.

Every member must be able to answer questions about any part of the schema.
