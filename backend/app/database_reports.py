"""Allowlisted, read-only officer reports over the relational database."""

import json
import re
from uuid import uuid4

import psycopg
from fastapi import APIRouter, HTTPException, Query, Request
from psycopg import sql

from . import officer_auth, query_log
from .database import connect

router = APIRouter(prefix="/api/database-reports", tags=["database reports"])

# Each statement is the actual SQL executed by the report and displayed in the UI.
REPORTS = {
    "farmer-fields": (
        "Farmers with multiple fields", "GROUP BY, HAVING, LEFT JOIN",
        """SELECT farmer_id, farmer_name, region, district, field_count, ROUND(acres::numeric, 2) AS acres
FROM v_farmer_summary WHERE farmer_id IN (
    SELECT farmer_id FROM fields WHERE archived_at IS NULL
    GROUP BY farmer_id HAVING COUNT(*) > 1
) ORDER BY field_count DESC, farmer_id""",
    ),
    "district-area": (
        "Cultivated area by district", "JOIN, GROUP BY, SUM",
        """SELECT region, district, COUNT(*) AS fields, ROUND(SUM(acres)::numeric, 2) AS acres
FROM v_active_fields GROUP BY region, district ORDER BY acres DESC, region, district""",
    ),
    "district-crops": (
        "Crop distribution by district", "VIEW, LEFT JOIN, aggregation",
        """SELECT region, district, crop, field_count, ROUND(acres::numeric, 2) AS acres
FROM v_district_crop_statistics ORDER BY region, district, field_count DESC, crop""",
    ),
    "above-average": (
        "Fields above their district's average area", "Correlated subquery, AVG",
        """SELECT f.field_id, f.field_name, f.region, f.district, ROUND(f.acres::numeric, 2) AS acres
FROM v_active_fields f WHERE f.acres > (
    SELECT AVG(other.acres) FROM v_active_fields other
    WHERE other.region = f.region AND other.district IS NOT DISTINCT FROM f.district
) ORDER BY f.acres DESC, f.field_id""",
    ),
    "above-average-window": (
        "Fields above their district's average area (window rewrite)",
        "Window function AVG() OVER, subquery in FROM",
        """SELECT field_id, field_name, region, district, ROUND(acres::numeric, 2) AS acres
FROM (
    SELECT f.*, AVG(f.acres) OVER (PARTITION BY f.region, f.district) AS district_average
    FROM v_active_fields f
) ranked WHERE acres > district_average ORDER BY acres DESC, field_id""",
    ),
    "missing-season": (
        "Fields without a recorded planting date", "Correlated NOT EXISTS",
        """SELECT f.field_id, f.field_name, f.farmer_name, f.region
FROM v_active_fields f WHERE NOT EXISTS (
    SELECT 1 FROM crop_seasons s WHERE s.field_id = f.field_id AND s.planted IS NOT NULL
) ORDER BY f.field_id""",
    ),
    "unverified": (
        "Farmers awaiting WhatsApp verification", "LEFT JOIN, IS NULL",
        """SELECT p.id AS farmer_id, p.name AS farmer_name, p.region, p.district
FROM farmers p LEFT JOIN assistant_identities i ON i.farmer_id = p.id
WHERE i.whatsapp_verified_at IS NULL ORDER BY p.name, p.id""",
    ),
    "popular-crops": (
        "Most common crops", "JOIN, GROUP BY, COUNT",
        """SELECT s.crop, COUNT(*) AS fields, ROUND(SUM(f.acres)::numeric, 2) AS acres
FROM v_active_fields f JOIN v_latest_crop_seasons s USING (field_id)
GROUP BY s.crop ORDER BY fields DESC, s.crop""",
    ),
    "latest-season": (
        "Latest recorded crop by field", "Correlated scalar subquery, ORDER BY",
        """SELECT f.field_id, f.field_name, s.crop, s.variety, s.planted
FROM v_active_fields f LEFT JOIN crop_seasons s ON s.id = (
    SELECT c.id FROM crop_seasons c WHERE c.field_id = f.field_id
    ORDER BY c.planted DESC NULLS LAST, c.id DESC LIMIT 1
) ORDER BY f.field_id""",
    ),
    "irrigation-plans": (
        "Accepted or edited irrigation plans by month", "JOIN, GROUP BY, SUM, DISTINCT ON view",
        """SELECT date_trunc('month', d.irrigation_date)::date AS month,
       COUNT(*) AS planned_days, ROUND(SUM(d.canal_m3)::numeric, 2) AS planned_canal_m3,
       ROUND(SUM(d.pump_m3)::numeric, 2) AS planned_pump_m3
FROM v_latest_irrigation_decisions d JOIN crop_seasons s ON s.id = d.season_id
JOIN fields f ON f.id = s.field_id
WHERE d.action IN ('accept', 'edit')
GROUP BY date_trunc('month', d.irrigation_date)::date ORDER BY month DESC""",
    ),
    "dual-source": (
        "Farmers with access to canal and tubewell irrigation", "INTERSECT, set operations",
        """SELECT farmer_id, farmer_name FROM v_active_fields WHERE source ILIKE '%canal%'
INTERSECT
SELECT farmer_id, farmer_name FROM v_active_fields WHERE source ILIKE '%tubewell%'
ORDER BY farmer_id""",
    ),
    "field-ranking": (
        "Field size ranking within districts", "Window function, DENSE_RANK",
        """SELECT field_id, field_name, region, district, ROUND(acres::numeric, 2) AS acres,
       DENSE_RANK() OVER (PARTITION BY region, district ORDER BY acres DESC) AS area_rank
FROM v_active_fields ORDER BY region, district, area_rank, field_id""",
    ),
    "delivery": (
        "WhatsApp advisory delivery and review", "GROUP BY, conditional aggregation",
        """SELECT p.region, COUNT(*) AS messages,
       COUNT(*) FILTER (WHERE m.status = 'sent') AS sent,
       COUNT(*) FILTER (WHERE m.status = 'review') AS awaiting_review,
       COUNT(*) FILTER (WHERE m.status = 'failed') AS failed
FROM assistant_messages m JOIN farmers p ON p.id = m.farmer_id
WHERE m.channel = 'whatsapp' AND m.direction = 'outbound'
  AND m.kind IN ('daily', 'correction', 'reply', 'manual')
GROUP BY p.region ORDER BY p.region""",
    ),
    "field-audit": (
        "Field change history", "JOIN, ORDER BY, trigger-generated records",
        """SELECT f.id AS field_id, f.name AS field_name, a.action, a.recorded_at
FROM field_change_audit a JOIN fields f ON f.id = a.field_id
ORDER BY a.recorded_at DESC, a.id DESC""",
    ),
    "crop-audit": (
        "Crop season history", "JOIN, trigger-generated records",
        """SELECT f.id AS field_id, f.name AS field_name, a.action, a.crop, a.variety, a.planted, a.recorded_at
FROM crop_season_audit a JOIN fields f ON f.id = a.field_id
ORDER BY a.recorded_at DESC, a.id DESC""",
    ),
    "location-audit": (
        "Registry location corrections", "JOIN, COALESCE, trigger-generated records",
        """SELECT p.name AS farmer_name, a.attribute, COALESCE(a.old_value, '(empty)') AS old_value,
       COALESCE(a.new_value, '(empty)') AS new_value, a.recorded_at
FROM farmer_location_audit a JOIN farmers p ON p.id = a.farmer_id
ORDER BY a.recorded_at DESC, a.id DESC""",
    ),
}


TABLES = ["farmers", "fields", "crop_seasons", "irrigation_settings", "irrigation_decisions",
          "advisories", "farmer_messages", "assistant_identities", "assistant_messages",
          "assistant_jobs", "assistant_observations", "assistant_model_limits", "assistant_audit",
          "field_change_audit", "crop_season_audit", "farmer_location_audit"]
VIEWS = ["v_active_fields", "v_latest_crop_seasons", "v_farmer_summary",
         "v_district_crop_statistics", "v_latest_irrigation_decisions"]
ROUTINES = ["register_field_with_season", "archive_registered_field", "field_summary",
            "region_crop_share", "prune_model_limits"]
TRIGGERS = ["revoke_whatsapp_on_phone_change", "audit_field_change", "audit_crop_season_change",
            "audit_farmer_location_change"]


def require_officer(request: Request):
    if not officer_auth.authorized(request.cookies.get(officer_auth.COOKIE_NAME)):
        raise HTTPException(401, "Officer sign-in required to view database reports.")


@router.get("")
def list_reports(request: Request):
    require_officer(request)
    return [{"id": key, "title": title, "concepts": concepts}
            for key, (title, concepts, _) in REPORTS.items()]


@router.get("/schema")
def database_schema(request: Request):
    """Expose the application schema and its database objects to the officer."""
    require_officer(request)
    tables, views, routines = TABLES, VIEWS, ROUTINES
    with connect() as connection:
        connection.execute("SET TRANSACTION READ ONLY")
        connection.execute("SET LOCAL statement_timeout = '15s'")
        columns = connection.execute(
            """SELECT table_name, column_name, CASE WHEN data_type='USER-DEFINED' THEN udt_name
                   ELSE data_type END AS data_type, is_nullable
               FROM information_schema.columns WHERE table_schema='public' AND table_name=ANY(%s)
               ORDER BY table_name, ordinal_position""", (tables,),
        ).fetchall()
        constraints = connection.execute(
            """SELECT t.relname AS table_name, c.conname AS name, c.contype AS kind,
                   pg_get_constraintdef(c.oid) AS definition
               FROM pg_constraint c JOIN pg_class t ON t.oid=c.conrelid
               JOIN pg_namespace n ON n.oid=t.relnamespace
               WHERE n.nspname='public' AND t.relname=ANY(%s)
               ORDER BY t.relname, c.conname""", (tables,),
        ).fetchall()
        indexes = connection.execute(
            """SELECT tablename AS table_name, indexname AS name, indexdef AS definition
               FROM pg_indexes WHERE schemaname='public' AND tablename=ANY(%s)
               ORDER BY tablename, indexname""", (tables,),
        ).fetchall()
        view_rows = connection.execute(
            """SELECT viewname AS name, definition FROM pg_views
               WHERE schemaname='public' AND viewname=ANY(%s) ORDER BY viewname""", (views,),
        ).fetchall()
        routine_rows = connection.execute(
            """SELECT p.proname AS name, CASE p.prokind WHEN 'p' THEN 'Procedure' ELSE 'Function' END AS kind,
                   pg_get_functiondef(p.oid) AS definition FROM pg_proc p
               JOIN pg_namespace n ON n.oid=p.pronamespace
               WHERE n.nspname='public' AND p.proname=ANY(%s) AND p.prokind IN ('p','f')
               ORDER BY p.proname""", (routines,),
        ).fetchall()
        triggers = connection.execute(
            """SELECT t.tgname AS name, c.relname AS table_name, pg_get_triggerdef(t.oid) AS definition,
                   pg_get_functiondef(t.tgfoid) AS function_definition
               FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid
               JOIN pg_namespace n ON n.oid=c.relnamespace
               WHERE n.nspname='public' AND c.relname=ANY(%s) AND NOT t.tgisinternal
                 AND t.tgname = ANY(%s)
               ORDER BY t.tgname""", (tables, TRIGGERS),
        ).fetchall()
    return {"columns": columns, "constraints": constraints, "indexes": indexes,
            "views": view_rows, "routines": routine_rows, "triggers": triggers}


@router.get("/query-log")
def sql_query_log(request: Request, origin: str = Query("api", pattern="^(api|background|all)$"),
                  kind: str = Query("all", pattern="^(?i:all|select|insert|update|delete|call|set|explain)$"),
                  limit: int = Query(100, ge=1, le=300)):
    """The newest SQL statements the application ran: statement text only, never bound values."""
    require_officer(request)
    return {"entries": query_log.entries(origin, kind, limit), "capacity": query_log.MAX_ENTRIES}


@router.post("/query-log/clear")
def clear_sql_query_log(request: Request):
    require_officer(request)
    query_log.clear()
    return {"cleared": True}


@router.get("/stats")
def database_stats(request: Request):
    """Row counts, sizes and index usage for the application tables."""
    require_officer(request)
    with connect() as connection:
        connection.execute("SET TRANSACTION READ ONLY")
        connection.execute("SET LOCAL statement_timeout = '15s'")
        tables = []
        for name in TABLES:
            count = connection.execute(sql.SQL("SELECT count(*) AS n FROM {}").format(sql.Identifier(name))).fetchone()
            size = connection.execute("SELECT pg_total_relation_size(%s::regclass) AS bytes", (name,)).fetchone()
            tables.append({"name": name, "rows": count["n"], "size_bytes": size["bytes"]})
        indexes = connection.execute(
            """SELECT relname AS table_name, indexrelname AS name, idx_scan AS scans,
                   pg_relation_size(indexrelid) AS size_bytes
               FROM pg_stat_user_indexes WHERE schemaname = 'public' AND relname = ANY(%s)
               ORDER BY idx_scan DESC, relname, indexrelname""", (TABLES,),
        ).fetchall()
        database = connection.execute(
            "SELECT pg_database_size(current_database()) AS bytes, version() AS version").fetchone()
    return {"tables": tables, "indexes": indexes, "database_bytes": database["bytes"],
            "version": database["version"]}


@router.post("/transaction-lab")
def transaction_lab(request: Request):
    """Show atomicity: the real registration procedure runs inside transactions that are always rolled back."""
    require_officer(request)
    connection = connect()
    steps: list[dict] = []
    counts = """SELECT (SELECT count(*) FROM fields WHERE id = %(id)s) AS fields,
       (SELECT count(*) FROM crop_seasons WHERE field_id = %(id)s) AS crop_seasons,
       (SELECT count(*) FROM crop_season_audit WHERE field_id = %(id)s) AS audit_rows"""
    call = "CALL register_field_with_season(%s, %s, %s, %s, %s, %s, %s)"

    def show(title: str, statement: str, result: str, kind: str = "ok"):
        steps.append({"title": title, "sql": statement, "result": result, "kind": kind})

    def tally(field_id: str) -> str:
        row = connection.execute(counts, {"id": field_id}).fetchone()
        return f"fields = {row['fields']}, crop_seasons = {row['crop_seasons']}, audit rows = {row['audit_rows']}"

    try:
        connection.execute("SET LOCAL statement_timeout = '15s'")
        farmer = connection.execute("SELECT id FROM farmers ORDER BY id LIMIT 1").fetchone()
        if farmer is None:
            return {"available": False, "steps": [],
                    "message": "Register a farmer first. The lab needs one registered farmer to own a temporary field."}
        boundary = json.dumps({"type": "Polygon", "coordinates": [[[71, 30], [71.001, 30], [71.001, 30.001],
                                                                     [71, 30.001], [71, 30]]]})
        # Scenario A: both inserts succeed, then the whole transaction is rolled back.
        field_id = "TXLAB-" + uuid4().hex[:12]
        connection.execute(call, (field_id, farmer["id"], "Transaction lab parcel", "Loam", "Canal",
                                  boundary, "Wheat"))
        show("1. Run the registration procedure", call.replace("%s", "…"),
             "Two rows are written: one field and its crop season.")
        show("2. Look inside the open transaction", "SELECT count(*) FROM fields / crop_seasons / crop_season_audit",
             tally(field_id) + ". The audit trigger has already fired.")
        connection.rollback()
        show("3. ROLLBACK", "ROLLBACK", "The transaction is cancelled.", "rollback")
        show("4. Look again", "SELECT count(*) FROM fields / crop_seasons / crop_season_audit",
             tally(field_id) + ". Nothing was kept.")
        connection.rollback()

        # Scenario B: the second insert fails, so the first insert must disappear as well.
        field_id = "TXLAB-" + uuid4().hex[:12]
        try:
            connection.execute(call, (field_id, farmer["id"], "Transaction lab parcel", "Loam", "Canal",
                                      boundary, None))
        except psycopg.Error as error:
            message = (error.diag.message_primary or "The database rejected the statement.") if error.diag else str(error)
            show("5. Run it with a missing crop", call.replace("%s", "…") + "  -- crop is NULL",
                 f"Rejected by the database: {message}", "error")
        connection.rollback()
        show("6. Check for a half-finished registration", "SELECT count(*) FROM fields WHERE id = …",
             tally(field_id) + ". The field insert that ran first was undone too.")
        connection.rollback()
    finally:
        connection.rollback()
        connection.close()
    return {"available": True, "steps": steps,
            "message": "Everything above ran inside transactions that were rolled back. No records were saved."}


@router.get("/{report_id}/explain")
def explain_report(report_id: str, request: Request):
    """EXPLAIN ANALYZE of an allowlisted report, run in a read-only transaction."""
    require_officer(request)
    if report_id not in REPORTS:
        raise HTTPException(404, "Report could not be found")
    title, _, statement = REPORTS[report_id]
    query = statement + "\nLIMIT 501"
    try:
        with connect() as connection:
            connection.execute("SET TRANSACTION READ ONLY")
            connection.execute("SET LOCAL statement_timeout = '15s'")
            plan = [row["QUERY PLAN"] for row in connection.execute("EXPLAIN (ANALYZE, BUFFERS) " + query).fetchall()]
    except psycopg.errors.QueryCanceled as error:
        raise HTTPException(408, "The plan took longer than 15 seconds to run.") from error

    def milliseconds(label: str):
        match = re.search(label + r": ([\d.]+) ms", "\n".join(plan))
        return float(match.group(1)) if match else None

    return {"title": title, "sql": query, "plan": plan, "planning_ms": milliseconds("Planning Time"),
            "execution_ms": milliseconds("Execution Time")}


@router.get("/{report_id}")
def run_report(report_id: str, request: Request):
    require_officer(request)
    if report_id not in REPORTS:
        raise HTTPException(404, "Report could not be found")
    title, concepts, statement = REPORTS[report_id]
    query = statement + "\nLIMIT 501"
    with connect() as connection:
        connection.execute("SET TRANSACTION READ ONLY")
        connection.execute("SET LOCAL statement_timeout = '15s'")
        cursor = connection.execute(query)
        columns = [column.name for column in cursor.description]
        rows = cursor.fetchall()
    return {"title": title, "concepts": concepts, "sql": query, "columns": columns,
            "rows": rows[:500], "truncated": len(rows) > 500}
