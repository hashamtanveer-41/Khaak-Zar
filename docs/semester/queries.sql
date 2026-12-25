-- Read-only semester project reports, copied from app.database_reports.REPORTS.
-- Execute against the migrated isolated coursework database.

-- farmer-fields: Farmers with multiple fields
-- Concepts: GROUP BY, HAVING, LEFT JOIN
SELECT farmer_id, farmer_name, region, district, field_count, ROUND(acres::numeric, 2) AS acres
FROM v_farmer_summary WHERE farmer_id IN (
    SELECT farmer_id FROM fields WHERE archived_at IS NULL
    GROUP BY farmer_id HAVING COUNT(*) > 1
) ORDER BY field_count DESC, farmer_id
LIMIT 501;

-- district-area: Cultivated area by district
-- Concepts: JOIN, GROUP BY, SUM
SELECT region, district, COUNT(*) AS fields, ROUND(SUM(acres)::numeric, 2) AS acres
FROM v_active_fields GROUP BY region, district ORDER BY acres DESC, region, district
LIMIT 501;

-- district-crops: Crop distribution by district
-- Concepts: VIEW, LEFT JOIN, aggregation
SELECT region, district, crop, field_count, ROUND(acres::numeric, 2) AS acres
FROM v_district_crop_statistics ORDER BY region, district, field_count DESC, crop
LIMIT 501;

-- above-average: Fields above their district's average area
-- Concepts: Correlated subquery, AVG
SELECT f.field_id, f.field_name, f.region, f.district, ROUND(f.acres::numeric, 2) AS acres
FROM v_active_fields f WHERE f.acres > (
    SELECT AVG(other.acres) FROM v_active_fields other
    WHERE other.region = f.region AND other.district IS NOT DISTINCT FROM f.district
) ORDER BY f.acres DESC, f.field_id
LIMIT 501;

-- missing-season: Fields without a recorded planting date
-- Concepts: Correlated NOT EXISTS
SELECT f.field_id, f.field_name, f.farmer_name, f.region
FROM v_active_fields f WHERE NOT EXISTS (
    SELECT 1 FROM crop_seasons s WHERE s.field_id = f.field_id AND s.planted IS NOT NULL
) ORDER BY f.field_id
LIMIT 501;

-- unverified: Farmers awaiting WhatsApp verification
-- Concepts: LEFT JOIN, IS NULL
SELECT p.id AS farmer_id, p.name AS farmer_name, p.region, p.district
FROM farmers p LEFT JOIN assistant_identities i ON i.farmer_id = p.id
WHERE i.whatsapp_verified_at IS NULL ORDER BY p.name, p.id
LIMIT 501;

-- popular-crops: Most common crops
-- Concepts: JOIN, GROUP BY, COUNT
SELECT s.crop, COUNT(*) AS fields, ROUND(SUM(f.acres)::numeric, 2) AS acres
FROM v_active_fields f JOIN v_latest_crop_seasons s USING (field_id)
GROUP BY s.crop ORDER BY fields DESC, s.crop
LIMIT 501;

-- latest-season: Latest recorded crop by field
-- Concepts: Correlated scalar subquery, ORDER BY
SELECT f.field_id, f.field_name, s.crop, s.variety, s.planted
FROM v_active_fields f LEFT JOIN crop_seasons s ON s.id = (
    SELECT c.id FROM crop_seasons c WHERE c.field_id = f.field_id
    ORDER BY c.planted DESC NULLS LAST, c.id DESC LIMIT 1
) ORDER BY f.field_id
LIMIT 501;

-- irrigation-plans: Accepted or edited irrigation plans by month
-- Concepts: JOIN, GROUP BY, SUM, DISTINCT ON view
SELECT date_trunc('month', d.irrigation_date)::date AS month,
       COUNT(*) AS planned_days, ROUND(SUM(d.canal_m3)::numeric, 2) AS planned_canal_m3,
       ROUND(SUM(d.pump_m3)::numeric, 2) AS planned_pump_m3
FROM v_latest_irrigation_decisions d JOIN crop_seasons s ON s.id = d.season_id
JOIN fields f ON f.id = s.field_id
WHERE d.action IN ('accept', 'edit')
GROUP BY date_trunc('month', d.irrigation_date)::date ORDER BY month DESC
LIMIT 501;

-- dual-source: Farmers with access to canal and tubewell irrigation
-- Concepts: INTERSECT, set operations
SELECT farmer_id, farmer_name FROM v_active_fields WHERE source ILIKE '%canal%'
INTERSECT
SELECT farmer_id, farmer_name FROM v_active_fields WHERE source ILIKE '%tubewell%'
ORDER BY farmer_id
LIMIT 501;

-- field-ranking: Field size ranking within districts
-- Concepts: Window function, DENSE_RANK
SELECT field_id, field_name, region, district, ROUND(acres::numeric, 2) AS acres,
       DENSE_RANK() OVER (PARTITION BY region, district ORDER BY acres DESC) AS area_rank
FROM v_active_fields ORDER BY region, district, area_rank, field_id
LIMIT 501;

-- delivery: WhatsApp advisory delivery and review
-- Concepts: GROUP BY, conditional aggregation
SELECT p.region, COUNT(*) AS messages,
       COUNT(*) FILTER (WHERE m.status = 'sent') AS sent,
       COUNT(*) FILTER (WHERE m.status = 'review') AS awaiting_review,
       COUNT(*) FILTER (WHERE m.status = 'failed') AS failed
FROM assistant_messages m JOIN farmers p ON p.id = m.farmer_id
WHERE m.channel = 'whatsapp' AND m.direction = 'outbound'
  AND m.kind IN ('daily', 'correction', 'reply', 'manual')
GROUP BY p.region ORDER BY p.region
LIMIT 501;

-- field-audit: Field change history
-- Concepts: JOIN, ORDER BY, trigger-generated records
SELECT f.id AS field_id, f.name AS field_name, a.action, a.recorded_at
FROM field_change_audit a JOIN fields f ON f.id = a.field_id
ORDER BY a.recorded_at DESC, a.id DESC
LIMIT 501;

-- above-average-window: Fields above their district's average area (window rewrite)
-- Concepts: Window function AVG() OVER, subquery in FROM
SELECT field_id, field_name, region, district, ROUND(acres::numeric, 2) AS acres
FROM (
    SELECT f.*, AVG(f.acres) OVER (PARTITION BY f.region, f.district) AS district_average
    FROM v_active_fields f
) ranked WHERE acres > district_average ORDER BY acres DESC, field_id
LIMIT 501;

-- crop-audit: Crop season history
-- Concepts: JOIN, trigger-generated records
SELECT f.id AS field_id, f.name AS field_name, a.action, a.crop, a.variety, a.planted, a.recorded_at
FROM crop_season_audit a JOIN fields f ON f.id = a.field_id
ORDER BY a.recorded_at DESC, a.id DESC
LIMIT 501;

-- location-audit: Registry location corrections
-- Concepts: JOIN, COALESCE, trigger-generated records
SELECT p.name AS farmer_name, a.attribute, COALESCE(a.old_value, '(empty)') AS old_value,
       COALESCE(a.new_value, '(empty)') AS new_value, a.recorded_at
FROM farmer_location_audit a JOIN farmers p ON p.id = a.farmer_id
ORDER BY a.recorded_at DESC, a.id DESC
LIMIT 501;
