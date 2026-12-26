-- Additive database objects for the Database Systems coursework.
-- Nothing here changes an existing table, column or row. The two audit relations are new and
-- cascade away with their owning field or farmer, so permanent deletion keeps working.

-- Crop season history: who planted what and when it was changed.
CREATE TABLE crop_season_audit (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    field_id text NOT NULL REFERENCES fields(id) ON DELETE CASCADE,
    season_id bigint NOT NULL,
    action text NOT NULL CHECK (action IN ('season_created', 'season_changed')),
    crop text NOT NULL,
    variety text,
    planted date,
    recorded_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX crop_season_audit_field_idx ON crop_season_audit(field_id, recorded_at DESC);

-- Registry location corrections: one row per changed location attribute.
CREATE TABLE farmer_location_audit (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    farmer_id text NOT NULL REFERENCES farmers(id) ON DELETE CASCADE,
    attribute text NOT NULL CHECK (attribute IN ('region', 'district', 'tehsil', 'village')),
    old_value text,
    new_value text,
    recorded_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX farmer_location_audit_farmer_idx ON farmer_location_audit(farmer_id, recorded_at DESC);

ALTER TABLE crop_season_audit ENABLE ROW LEVEL SECURITY;
ALTER TABLE farmer_location_audit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON crop_season_audit, farmer_location_audit FROM PUBLIC, aquaproof_assistant_reader;

CREATE FUNCTION audit_crop_season_change() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO crop_season_audit(field_id, season_id, action, crop, variety, planted)
        VALUES (NEW.field_id, NEW.id, 'season_created', NEW.crop, NEW.variety, NEW.planted);
    ELSIF (OLD.crop, OLD.variety, OLD.planted) IS DISTINCT FROM (NEW.crop, NEW.variety, NEW.planted) THEN
        INSERT INTO crop_season_audit(field_id, season_id, action, crop, variety, planted)
        VALUES (NEW.field_id, NEW.id, 'season_changed', NEW.crop, NEW.variety, NEW.planted);
    END IF;
    RETURN NEW;
END;
$$;
CREATE TRIGGER audit_crop_season_change AFTER INSERT OR UPDATE OF crop, variety, planted ON crop_seasons
FOR EACH ROW EXECUTE FUNCTION audit_crop_season_change();

CREATE FUNCTION audit_farmer_location_change() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF OLD.region IS DISTINCT FROM NEW.region THEN
        INSERT INTO farmer_location_audit(farmer_id, attribute, old_value, new_value)
        VALUES (NEW.id, 'region', OLD.region, NEW.region);
    END IF;
    IF OLD.district IS DISTINCT FROM NEW.district THEN
        INSERT INTO farmer_location_audit(farmer_id, attribute, old_value, new_value)
        VALUES (NEW.id, 'district', OLD.district, NEW.district);
    END IF;
    IF OLD.tehsil IS DISTINCT FROM NEW.tehsil THEN
        INSERT INTO farmer_location_audit(farmer_id, attribute, old_value, new_value)
        VALUES (NEW.id, 'tehsil', OLD.tehsil, NEW.tehsil);
    END IF;
    IF OLD.village IS DISTINCT FROM NEW.village THEN
        INSERT INTO farmer_location_audit(farmer_id, attribute, old_value, new_value)
        VALUES (NEW.id, 'village', OLD.village, NEW.village);
    END IF;
    RETURN NEW;
END;
$$;
CREATE TRIGGER audit_farmer_location_change AFTER UPDATE OF region, district, tehsil, village ON farmers
FOR EACH ROW EXECUTE FUNCTION audit_farmer_location_change();

-- Read-only summary of one field: owner, area, latest crop and planned irrigation volume.
CREATE FUNCTION field_summary(p_field_id text)
RETURNS TABLE(field_id text, field_name text, farmer_name text, acres double precision,
              crop text, planted date, planned_days bigint, planned_m3 double precision)
LANGUAGE sql STABLE AS $$
    SELECT f.field_id, f.field_name, f.farmer_name, f.acres, s.crop, s.planted,
           COUNT(d.season_id) FILTER (WHERE d.action IN ('accept', 'edit')),
           COALESCE(SUM(d.canal_m3 + d.pump_m3) FILTER (WHERE d.action IN ('accept', 'edit')), 0)
    FROM v_active_fields f
    LEFT JOIN v_latest_crop_seasons s ON s.field_id = f.field_id
    LEFT JOIN v_latest_irrigation_decisions d ON d.season_id = s.season_id
    WHERE f.field_id = p_field_id
    GROUP BY f.field_id, f.field_name, f.farmer_name, f.acres, s.crop, s.planted;
$$;

-- Read-only ranking of the crops grown in one region, with each crop's share of the area.
CREATE FUNCTION region_crop_share(p_region text)
RETURNS TABLE(crop text, fields bigint, acres numeric, share_percent numeric)
LANGUAGE sql STABLE AS $$
    SELECT c.crop, SUM(c.field_count)::bigint, ROUND(SUM(c.acres)::numeric, 2),
           ROUND((100 * SUM(c.acres) / NULLIF(SUM(SUM(c.acres)) OVER (), 0))::numeric, 1)
    FROM v_district_crop_statistics c WHERE c.region = p_region
    GROUP BY c.crop ORDER BY 3 DESC, 1;
$$;

-- Maintenance routine: remove rate-limit buckets older than the given age and report the count.
-- The worker already prunes two-day-old buckets; this routine makes the policy explicit and safe.
CREATE PROCEDURE prune_model_limits(p_older_than interval, INOUT p_deleted integer DEFAULT 0)
LANGUAGE plpgsql AS $$
BEGIN
    IF p_older_than < INTERVAL '1 day' THEN
        RAISE EXCEPTION 'Refusing to prune buckets younger than one day';
    END IF;
    DELETE FROM assistant_model_limits WHERE bucket < now() - p_older_than;
    GET DIAGNOSTICS p_deleted = ROW_COUNT;
END;
$$;

REVOKE EXECUTE ON FUNCTION field_summary(text), region_crop_share(text)
FROM PUBLIC, aquaproof_assistant_reader;
REVOKE EXECUTE ON PROCEDURE prune_model_limits(interval, integer)
FROM PUBLIC, aquaproof_assistant_reader;
