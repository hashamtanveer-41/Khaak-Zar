CREATE VIEW v_active_fields WITH (security_invoker = true) AS
SELECT f.id AS field_id, f.farmer_id, f.name AS field_name,
       p.name AS farmer_name, p.region, p.district, f.source, f.soil,
       ST_Area(f.boundary::geography) / 4046.8564224 AS acres
FROM fields f JOIN farmers p ON p.id = f.farmer_id
WHERE f.archived_at IS NULL;

CREATE VIEW v_latest_crop_seasons WITH (security_invoker = true) AS
SELECT DISTINCT ON (field_id) id AS season_id, field_id, crop, variety, planted
FROM crop_seasons ORDER BY field_id, planted DESC NULLS LAST, id DESC;

CREATE VIEW v_farmer_summary WITH (security_invoker = true) AS
SELECT p.id AS farmer_id, p.name AS farmer_name, p.region, p.district,
       COUNT(f.field_id) AS field_count, COALESCE(SUM(f.acres), 0) AS acres
FROM farmers p LEFT JOIN v_active_fields f ON f.farmer_id = p.id
GROUP BY p.id, p.name, p.region, p.district;

CREATE VIEW v_district_crop_statistics WITH (security_invoker = true) AS
SELECT f.region, f.district, COALESCE(s.crop, 'Unrecorded') AS crop,
       COUNT(*) AS field_count, SUM(f.acres) AS acres
FROM v_active_fields f LEFT JOIN v_latest_crop_seasons s USING (field_id)
GROUP BY f.region, f.district, COALESCE(s.crop, 'Unrecorded');

CREATE VIEW v_latest_irrigation_decisions WITH (security_invoker = true) AS
SELECT DISTINCT ON (season_id, irrigation_date)
       season_id, irrigation_date, revision, action, canal_m3, pump_m3, recorded_at
FROM irrigation_decisions
ORDER BY season_id, irrigation_date, revision DESC;

CREATE TABLE field_change_audit (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    field_id text NOT NULL REFERENCES fields(id) ON DELETE CASCADE,
    action text NOT NULL CHECK (action IN ('boundary_updated', 'archived')),
    recorded_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX field_change_audit_field_idx ON field_change_audit(field_id, recorded_at DESC);
ALTER TABLE field_change_audit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON field_change_audit, v_active_fields, v_latest_crop_seasons,
    v_farmer_summary, v_district_crop_statistics, v_latest_irrigation_decisions
FROM PUBLIC, aquaproof_assistant_reader;

CREATE FUNCTION audit_field_change() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF OLD.boundary IS DISTINCT FROM NEW.boundary THEN
        INSERT INTO field_change_audit(field_id, action) VALUES (NEW.id, 'boundary_updated');
    END IF;
    IF OLD.archived_at IS NULL AND NEW.archived_at IS NOT NULL THEN
        INSERT INTO field_change_audit(field_id, action) VALUES (NEW.id, 'archived');
    END IF;
    RETURN NEW;
END;
$$;
CREATE TRIGGER audit_field_change AFTER UPDATE OF boundary, archived_at ON fields
FOR EACH ROW EXECUTE FUNCTION audit_field_change();

CREATE PROCEDURE register_field_with_season(
    p_field_id text, p_farmer_id text, p_name text, p_soil text,
    p_source text, p_boundary text, p_crop text
)
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO fields(id, farmer_id, name, soil, source, boundary)
    VALUES (p_field_id, p_farmer_id, p_name, p_soil, p_source, ST_GeomFromGeoJSON(p_boundary));
    INSERT INTO crop_seasons(field_id, crop) VALUES (p_field_id, p_crop);
END;
$$;

CREATE FUNCTION archive_registered_field(p_field_id text) RETURNS TABLE(id text)
LANGUAGE sql AS $$
    UPDATE fields f SET archived_at = COALESCE(f.archived_at, now())
    WHERE f.id = p_field_id RETURNING f.id;
$$;
