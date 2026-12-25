-- Consolidated schema (pg_dump --schema-only) of the database after migrations 001-015.
-- Generated for reading and grading. The application builds the same schema from backend/migrations.
-- Requires PostgreSQL 16 with PostGIS.

--
-- PostgreSQL database dump
--


-- Dumped from database version 16.16 (Ubuntu 16.16-0ubuntu0.24.04.1)
-- Dumped by pg_dump version 16.16 (Ubuntu 16.16-0ubuntu0.24.04.1)

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: postgis; Type: EXTENSION; Schema: -; Owner: -
--

CREATE EXTENSION IF NOT EXISTS postgis WITH SCHEMA public;


--
-- Name: EXTENSION postgis; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON EXTENSION postgis IS 'PostGIS geometry and geography spatial types and functions';


--
-- Name: aquaproof_revoke_whatsapp_on_phone_change(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.aquaproof_revoke_whatsapp_on_phone_change() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF aquaproof_whatsapp_phone(OLD.phone) IS DISTINCT FROM aquaproof_whatsapp_phone(NEW.phone) THEN
        UPDATE assistant_identities SET whatsapp_phone=NULL, whatsapp_verified_at=NULL WHERE farmer_id=NEW.id;
        UPDATE assistant_messages SET reply_used_at=COALESCE(reply_used_at, now()),
            status=CASE WHEN status IN ('queued','review') THEN 'cancelled' ELSE status END,
            updated_at=now()
        WHERE farmer_id=NEW.id AND channel='whatsapp' AND direction='outbound'
          AND (reply_used_at IS NULL OR status IN ('queued','review'));
    END IF;
    RETURN NEW;
END;
$$;


--
-- Name: aquaproof_whatsapp_phone(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.aquaproof_whatsapp_phone(raw text) RETURNS text
    LANGUAGE sql IMMUTABLE STRICT
    AS $_$
    SELECT CASE
        WHEN phone ~ '^03[0-9]{9}$' THEN '92' || substr(phone, 2)
        WHEN phone ~ '^923[0-9]{9}$' THEN phone
        WHEN phone ~ '^\+[1-9][0-9]{7,14}$' THEN substr(phone, 2)
        WHEN phone ~ '^00[1-9][0-9]{7,14}$' THEN substr(phone, 3)
    END
    FROM (SELECT regexp_replace(trim(raw), '[[:space:]()-]', '', 'g') AS phone) AS normalized
$_$;


--
-- Name: archive_registered_field(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.archive_registered_field(p_field_id text) RETURNS TABLE(id text)
    LANGUAGE sql
    AS $$
    UPDATE fields f SET archived_at = COALESCE(f.archived_at, now())
    WHERE f.id = p_field_id RETURNING f.id;
$$;


--
-- Name: audit_crop_season_change(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.audit_crop_season_change() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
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


--
-- Name: audit_farmer_location_change(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.audit_farmer_location_change() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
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


--
-- Name: audit_field_change(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.audit_field_change() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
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


--
-- Name: field_summary(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.field_summary(p_field_id text) RETURNS TABLE(field_id text, field_name text, farmer_name text, acres double precision, crop text, planted date, planned_days bigint, planned_m3 double precision)
    LANGUAGE sql STABLE
    AS $$
    SELECT f.field_id, f.field_name, f.farmer_name, f.acres, s.crop, s.planted,
           COUNT(d.season_id) FILTER (WHERE d.action IN ('accept', 'edit')),
           COALESCE(SUM(d.canal_m3 + d.pump_m3) FILTER (WHERE d.action IN ('accept', 'edit')), 0)
    FROM v_active_fields f
    LEFT JOIN v_latest_crop_seasons s ON s.field_id = f.field_id
    LEFT JOIN v_latest_irrigation_decisions d ON d.season_id = s.season_id
    WHERE f.field_id = p_field_id
    GROUP BY f.field_id, f.field_name, f.farmer_name, f.acres, s.crop, s.planted;
$$;


--
-- Name: prune_model_limits(interval, integer); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.prune_model_limits(IN p_older_than interval, INOUT p_deleted integer DEFAULT 0)
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF p_older_than < INTERVAL '1 day' THEN
        RAISE EXCEPTION 'Refusing to prune buckets younger than one day';
    END IF;
    DELETE FROM assistant_model_limits WHERE bucket < now() - p_older_than;
    GET DIAGNOSTICS p_deleted = ROW_COUNT;
END;
$$;


--
-- Name: region_crop_share(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.region_crop_share(p_region text) RETURNS TABLE(crop text, fields bigint, acres numeric, share_percent numeric)
    LANGUAGE sql STABLE
    AS $$
    SELECT c.crop, SUM(c.field_count)::bigint, ROUND(SUM(c.acres)::numeric, 2),
           ROUND((100 * SUM(c.acres) / NULLIF(SUM(SUM(c.acres)) OVER (), 0))::numeric, 1)
    FROM v_district_crop_statistics c WHERE c.region = p_region
    GROUP BY c.crop ORDER BY 3 DESC, 1;
$$;


--
-- Name: register_field_with_season(text, text, text, text, text, text, text); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.register_field_with_season(IN p_field_id text, IN p_farmer_id text, IN p_name text, IN p_soil text, IN p_source text, IN p_boundary text, IN p_crop text)
    LANGUAGE plpgsql
    AS $$
BEGIN
    INSERT INTO fields(id, farmer_id, name, soil, source, boundary)
    VALUES (p_field_id, p_farmer_id, p_name, p_soil, p_source, ST_GeomFromGeoJSON(p_boundary));
    INSERT INTO crop_seasons(field_id, crop) VALUES (p_field_id, p_crop);
END;
$$;


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: advisories; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.advisories (
    id bigint NOT NULL,
    field_id text NOT NULL,
    subject text NOT NULL,
    body text NOT NULL,
    scheduled_at timestamp with time zone DEFAULT now() NOT NULL,
    sent_at timestamp with time zone,
    failed_at timestamp with time zone
);


--
-- Name: advisories_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.advisories ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.advisories_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: assistant_audit; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.assistant_audit (
    id bigint NOT NULL,
    farmer_id text,
    message_id uuid,
    action text NOT NULL,
    detail jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: assistant_audit_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.assistant_audit ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.assistant_audit_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: assistant_identities; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.assistant_identities (
    farmer_id text NOT NULL,
    email text,
    language text DEFAULT 'ur'::text NOT NULL,
    verified_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    whatsapp_phone text,
    whatsapp_verified_at timestamp with time zone,
    CONSTRAINT assistant_identities_language_check CHECK ((language = ANY (ARRAY['en'::text, 'ur'::text, 'roman_ur'::text])))
);


--
-- Name: assistant_jobs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.assistant_jobs (
    id bigint NOT NULL,
    farmer_id text NOT NULL,
    field_id text,
    kind text NOT NULL,
    inbound_id uuid,
    local_day date NOT NULL,
    dedupe text NOT NULL,
    status text DEFAULT 'queued'::text NOT NULL,
    attempt integer DEFAULT 0 NOT NULL,
    available_at timestamp with time zone DEFAULT now() NOT NULL,
    claimed_at timestamp with time zone,
    error text,
    channel text DEFAULT 'whatsapp'::text NOT NULL,
    CONSTRAINT assistant_jobs_channel_check CHECK ((channel = ANY (ARRAY['email'::text, 'whatsapp'::text]))),
    CONSTRAINT assistant_jobs_kind_check CHECK ((kind = ANY (ARRAY['inbound'::text, 'daily'::text, 'correction'::text]))),
    CONSTRAINT assistant_jobs_status_check CHECK ((status = ANY (ARRAY['queued'::text, 'running'::text, 'done'::text, 'failed'::text])))
);


--
-- Name: assistant_jobs_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.assistant_jobs ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.assistant_jobs_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: assistant_messages; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.assistant_messages (
    id uuid NOT NULL,
    farmer_id text NOT NULL,
    field_id text,
    direction text NOT NULL,
    kind text NOT NULL,
    status text NOT NULL,
    body text NOT NULL,
    evidence jsonb DEFAULT '{}'::jsonb NOT NULL,
    usage jsonb DEFAULT '{}'::jsonb NOT NULL,
    review_reason text,
    recipient_email text,
    dedupe text NOT NULL,
    reply_used_at timestamp with time zone,
    delivered_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    delivery_attempt integer DEFAULT 0 NOT NULL,
    delivery_after timestamp with time zone DEFAULT now() NOT NULL,
    channel text DEFAULT 'whatsapp'::text NOT NULL,
    recipient_phone text,
    provider_message_id text,
    whatsapp_transport text,
    CONSTRAINT assistant_messages_channel_check CHECK ((channel = ANY (ARRAY['email'::text, 'whatsapp'::text]))),
    CONSTRAINT assistant_messages_direction_check CHECK ((direction = ANY (ARRAY['inbound'::text, 'outbound'::text]))),
    CONSTRAINT assistant_messages_kind_check CHECK ((kind = ANY (ARRAY['verify'::text, 'daily'::text, 'correction'::text, 'reply'::text, 'manual'::text]))),
    CONSTRAINT assistant_messages_status_check CHECK ((status = ANY (ARRAY['received'::text, 'queued'::text, 'sending'::text, 'sent'::text, 'review'::text, 'rejected'::text, 'failed'::text, 'cancelled'::text]))),
    CONSTRAINT assistant_messages_whatsapp_transport_check CHECK ((whatsapp_transport = ANY (ARRAY['green_api'::text, 'waha'::text])))
);


--
-- Name: assistant_model_limits; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.assistant_model_limits (
    bucket timestamp with time zone NOT NULL,
    scope text NOT NULL,
    calls integer NOT NULL
);


--
-- Name: assistant_observations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.assistant_observations (
    id bigint NOT NULL,
    farmer_id text NOT NULL,
    field_id text NOT NULL,
    inbound_id uuid NOT NULL,
    measurements jsonb NOT NULL,
    status text DEFAULT 'review'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    reviewed_at timestamp with time zone,
    CONSTRAINT assistant_observations_status_check CHECK ((status = ANY (ARRAY['review'::text, 'approved'::text, 'rejected'::text])))
);


--
-- Name: assistant_observations_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.assistant_observations ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.assistant_observations_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: crop_season_audit; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.crop_season_audit (
    id bigint NOT NULL,
    field_id text NOT NULL,
    season_id bigint NOT NULL,
    action text NOT NULL,
    crop text NOT NULL,
    variety text,
    planted date,
    recorded_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT crop_season_audit_action_check CHECK ((action = ANY (ARRAY['season_created'::text, 'season_changed'::text])))
);


--
-- Name: crop_season_audit_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.crop_season_audit ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.crop_season_audit_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: crop_seasons; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.crop_seasons (
    id bigint NOT NULL,
    field_id text NOT NULL,
    crop text NOT NULL,
    variety text,
    planted date
);


--
-- Name: crop_seasons_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.crop_seasons ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.crop_seasons_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: farmer_location_audit; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.farmer_location_audit (
    id bigint NOT NULL,
    farmer_id text NOT NULL,
    attribute text NOT NULL,
    old_value text,
    new_value text,
    recorded_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT farmer_location_audit_attribute_check CHECK ((attribute = ANY (ARRAY['region'::text, 'district'::text, 'tehsil'::text, 'village'::text])))
);


--
-- Name: farmer_location_audit_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.farmer_location_audit ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.farmer_location_audit_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: farmer_messages; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.farmer_messages (
    id bigint NOT NULL,
    advisory_id bigint NOT NULL,
    message_id text NOT NULL,
    body text NOT NULL,
    parsed jsonb,
    approved_at timestamp with time zone,
    status text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT farmer_messages_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'review'::text, 'unavailable'::text])))
);


--
-- Name: farmer_messages_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.farmer_messages ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.farmer_messages_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: farmers; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.farmers (
    id text NOT NULL,
    name text NOT NULL,
    email text NOT NULL,
    phone text NOT NULL,
    region text NOT NULL,
    village text NOT NULL,
    district text,
    tehsil text,
    CONSTRAINT farmers_region_label CHECK (((char_length(TRIM(BOTH FROM region)) >= 1) AND (char_length(TRIM(BOTH FROM region)) <= 160)))
);


--
-- Name: field_change_audit; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.field_change_audit (
    id bigint NOT NULL,
    field_id text NOT NULL,
    action text NOT NULL,
    recorded_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT field_change_audit_action_check CHECK ((action = ANY (ARRAY['boundary_updated'::text, 'archived'::text])))
);


--
-- Name: field_change_audit_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.field_change_audit ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.field_change_audit_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: fields; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.fields (
    id text NOT NULL,
    farmer_id text NOT NULL,
    name text NOT NULL,
    soil text NOT NULL,
    source text NOT NULL,
    boundary public.geometry(Polygon,4326) NOT NULL,
    representative_point public.geometry(Point,4326) GENERATED ALWAYS AS (public.st_pointonsurface(boundary)) STORED,
    archived_at timestamp with time zone,
    CONSTRAINT fields_boundary_check CHECK ((public.st_isvalid(boundary) AND (NOT public.st_isempty(boundary)) AND (public.st_area((boundary)::public.geography) > (0)::double precision)))
);


--
-- Name: irrigation_decisions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.irrigation_decisions (
    season_id bigint NOT NULL,
    irrigation_date date NOT NULL,
    revision integer NOT NULL,
    action text NOT NULL,
    canal_m3 double precision NOT NULL,
    pump_m3 double precision NOT NULL,
    weather_source text NOT NULL,
    weather_retrieved_at timestamp with time zone NOT NULL,
    recorded_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT irrigation_decisions_action_check CHECK ((action = ANY (ARRAY['accept'::text, 'skip'::text, 'edit'::text, 'reopen'::text]))),
    CONSTRAINT irrigation_decisions_canal_m3_check CHECK (((canal_m3 >= (0)::double precision) AND (canal_m3 <= (1000000000)::double precision))),
    CONSTRAINT irrigation_decisions_check CHECK (((action = ANY (ARRAY['accept'::text, 'edit'::text])) OR ((canal_m3 = (0)::double precision) AND (pump_m3 = (0)::double precision)))),
    CONSTRAINT irrigation_decisions_pump_m3_check CHECK (((pump_m3 >= (0)::double precision) AND (pump_m3 <= (1000000000)::double precision))),
    CONSTRAINT irrigation_decisions_revision_check CHECK ((revision > 0))
);


--
-- Name: irrigation_settings; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.irrigation_settings (
    field_id text NOT NULL,
    settings jsonb NOT NULL,
    measured_at timestamp with time zone
);


--
-- Name: schema_migrations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.schema_migrations (
    name text NOT NULL
);


--
-- Name: v_active_fields; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_active_fields WITH (security_invoker='true') AS
 SELECT f.id AS field_id,
    f.farmer_id,
    f.name AS field_name,
    p.name AS farmer_name,
    p.region,
    p.district,
    f.source,
    f.soil,
    (public.st_area((f.boundary)::public.geography) / (4046.8564224)::double precision) AS acres
   FROM (public.fields f
     JOIN public.farmers p ON ((p.id = f.farmer_id)))
  WHERE (f.archived_at IS NULL);


--
-- Name: v_latest_crop_seasons; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_latest_crop_seasons WITH (security_invoker='true') AS
 SELECT DISTINCT ON (field_id) id AS season_id,
    field_id,
    crop,
    variety,
    planted
   FROM public.crop_seasons
  ORDER BY field_id, planted DESC NULLS LAST, id DESC;


--
-- Name: v_district_crop_statistics; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_district_crop_statistics WITH (security_invoker='true') AS
 SELECT f.region,
    f.district,
    COALESCE(s.crop, 'Unrecorded'::text) AS crop,
    count(*) AS field_count,
    sum(f.acres) AS acres
   FROM (public.v_active_fields f
     LEFT JOIN public.v_latest_crop_seasons s USING (field_id))
  GROUP BY f.region, f.district, COALESCE(s.crop, 'Unrecorded'::text);


--
-- Name: v_farmer_summary; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_farmer_summary WITH (security_invoker='true') AS
 SELECT p.id AS farmer_id,
    p.name AS farmer_name,
    p.region,
    p.district,
    count(f.field_id) AS field_count,
    COALESCE(sum(f.acres), (0)::double precision) AS acres
   FROM (public.farmers p
     LEFT JOIN public.v_active_fields f ON ((f.farmer_id = p.id)))
  GROUP BY p.id, p.name, p.region, p.district;


--
-- Name: v_latest_irrigation_decisions; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_latest_irrigation_decisions WITH (security_invoker='true') AS
 SELECT DISTINCT ON (season_id, irrigation_date) season_id,
    irrigation_date,
    revision,
    action,
    canal_m3,
    pump_m3,
    recorded_at
   FROM public.irrigation_decisions
  ORDER BY season_id, irrigation_date, revision DESC;


--
-- Name: advisories advisories_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.advisories
    ADD CONSTRAINT advisories_pkey PRIMARY KEY (id);


--
-- Name: assistant_audit assistant_audit_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_audit
    ADD CONSTRAINT assistant_audit_pkey PRIMARY KEY (id);


--
-- Name: assistant_identities assistant_identities_email_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_identities
    ADD CONSTRAINT assistant_identities_email_key UNIQUE (email);


--
-- Name: assistant_identities assistant_identities_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_identities
    ADD CONSTRAINT assistant_identities_pkey PRIMARY KEY (farmer_id);


--
-- Name: assistant_jobs assistant_jobs_dedupe_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_jobs
    ADD CONSTRAINT assistant_jobs_dedupe_key UNIQUE (dedupe);


--
-- Name: assistant_jobs assistant_jobs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_jobs
    ADD CONSTRAINT assistant_jobs_pkey PRIMARY KEY (id);


--
-- Name: assistant_messages assistant_messages_dedupe_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_messages
    ADD CONSTRAINT assistant_messages_dedupe_key UNIQUE (dedupe);


--
-- Name: assistant_messages assistant_messages_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_messages
    ADD CONSTRAINT assistant_messages_pkey PRIMARY KEY (id);


--
-- Name: assistant_model_limits assistant_model_limits_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_model_limits
    ADD CONSTRAINT assistant_model_limits_pkey PRIMARY KEY (bucket, scope);


--
-- Name: assistant_observations assistant_observations_inbound_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_observations
    ADD CONSTRAINT assistant_observations_inbound_id_key UNIQUE (inbound_id);


--
-- Name: assistant_observations assistant_observations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_observations
    ADD CONSTRAINT assistant_observations_pkey PRIMARY KEY (id);


--
-- Name: crop_season_audit crop_season_audit_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.crop_season_audit
    ADD CONSTRAINT crop_season_audit_pkey PRIMARY KEY (id);


--
-- Name: crop_seasons crop_seasons_field_id_planted_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.crop_seasons
    ADD CONSTRAINT crop_seasons_field_id_planted_key UNIQUE (field_id, planted);


--
-- Name: crop_seasons crop_seasons_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.crop_seasons
    ADD CONSTRAINT crop_seasons_pkey PRIMARY KEY (id);


--
-- Name: farmer_location_audit farmer_location_audit_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.farmer_location_audit
    ADD CONSTRAINT farmer_location_audit_pkey PRIMARY KEY (id);


--
-- Name: farmer_messages farmer_messages_message_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.farmer_messages
    ADD CONSTRAINT farmer_messages_message_id_key UNIQUE (message_id);


--
-- Name: farmer_messages farmer_messages_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.farmer_messages
    ADD CONSTRAINT farmer_messages_pkey PRIMARY KEY (id);


--
-- Name: farmers farmers_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.farmers
    ADD CONSTRAINT farmers_pkey PRIMARY KEY (id);


--
-- Name: field_change_audit field_change_audit_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.field_change_audit
    ADD CONSTRAINT field_change_audit_pkey PRIMARY KEY (id);


--
-- Name: fields fields_id_farmer_unique; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.fields
    ADD CONSTRAINT fields_id_farmer_unique UNIQUE (id, farmer_id);


--
-- Name: fields fields_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.fields
    ADD CONSTRAINT fields_pkey PRIMARY KEY (id);


--
-- Name: irrigation_decisions irrigation_decisions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.irrigation_decisions
    ADD CONSTRAINT irrigation_decisions_pkey PRIMARY KEY (season_id, irrigation_date, revision);


--
-- Name: irrigation_settings irrigation_settings_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.irrigation_settings
    ADD CONSTRAINT irrigation_settings_pkey PRIMARY KEY (field_id);


--
-- Name: schema_migrations schema_migrations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.schema_migrations
    ADD CONSTRAINT schema_migrations_pkey PRIMARY KEY (name);


--
-- Name: advisories_due_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX advisories_due_idx ON public.advisories USING btree (scheduled_at) WHERE ((sent_at IS NULL) AND (failed_at IS NULL));


--
-- Name: assistant_delivery_queue; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX assistant_delivery_queue ON public.assistant_messages USING btree (created_at) WHERE (status = 'queued'::text);


--
-- Name: assistant_job_queue; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX assistant_job_queue ON public.assistant_jobs USING btree (available_at, id) WHERE (status = ANY (ARRAY['queued'::text, 'running'::text]));


--
-- Name: assistant_messages_farmer; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX assistant_messages_farmer ON public.assistant_messages USING btree (farmer_id, created_at DESC);


--
-- Name: assistant_messages_field; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX assistant_messages_field ON public.assistant_messages USING btree (field_id, created_at DESC);


--
-- Name: assistant_observations_field; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX assistant_observations_field ON public.assistant_observations USING btree (field_id, status);


--
-- Name: assistant_whatsapp_conversation_history; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX assistant_whatsapp_conversation_history ON public.assistant_messages USING btree (farmer_id, created_at DESC, id DESC) WHERE (channel = 'whatsapp'::text);


--
-- Name: assistant_whatsapp_phone; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX assistant_whatsapp_phone ON public.assistant_identities USING btree (whatsapp_phone) WHERE (whatsapp_phone IS NOT NULL);


--
-- Name: assistant_whatsapp_quoted_message; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX assistant_whatsapp_quoted_message ON public.assistant_messages USING btree (provider_message_id, recipient_phone, whatsapp_transport) WHERE ((channel = 'whatsapp'::text) AND (direction = 'outbound'::text));


--
-- Name: crop_season_audit_field_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX crop_season_audit_field_idx ON public.crop_season_audit USING btree (field_id, recorded_at DESC);


--
-- Name: crop_seasons_field_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX crop_seasons_field_idx ON public.crop_seasons USING btree (field_id, planted DESC, id DESC);


--
-- Name: farmer_location_audit_farmer_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX farmer_location_audit_farmer_idx ON public.farmer_location_audit USING btree (farmer_id, recorded_at DESC);


--
-- Name: field_change_audit_field_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX field_change_audit_field_idx ON public.field_change_audit USING btree (field_id, recorded_at DESC);


--
-- Name: fields_boundary_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX fields_boundary_idx ON public.fields USING gist (boundary);


--
-- Name: fields_farmer_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX fields_farmer_idx ON public.fields USING btree (farmer_id);


--
-- Name: crop_seasons audit_crop_season_change; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_crop_season_change AFTER INSERT OR UPDATE OF crop, variety, planted ON public.crop_seasons FOR EACH ROW EXECUTE FUNCTION public.audit_crop_season_change();


--
-- Name: farmers audit_farmer_location_change; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_farmer_location_change AFTER UPDATE OF region, district, tehsil, village ON public.farmers FOR EACH ROW EXECUTE FUNCTION public.audit_farmer_location_change();


--
-- Name: fields audit_field_change; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_field_change AFTER UPDATE OF boundary, archived_at ON public.fields FOR EACH ROW EXECUTE FUNCTION public.audit_field_change();


--
-- Name: farmers revoke_whatsapp_on_phone_change; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER revoke_whatsapp_on_phone_change AFTER UPDATE OF phone ON public.farmers FOR EACH ROW EXECUTE FUNCTION public.aquaproof_revoke_whatsapp_on_phone_change();


--
-- Name: advisories advisories_field_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.advisories
    ADD CONSTRAINT advisories_field_id_fkey FOREIGN KEY (field_id) REFERENCES public.fields(id);


--
-- Name: assistant_audit assistant_audit_farmer_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_audit
    ADD CONSTRAINT assistant_audit_farmer_id_fkey FOREIGN KEY (farmer_id) REFERENCES public.assistant_identities(farmer_id);


--
-- Name: assistant_audit assistant_audit_message_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_audit
    ADD CONSTRAINT assistant_audit_message_id_fkey FOREIGN KEY (message_id) REFERENCES public.assistant_messages(id);


--
-- Name: assistant_identities assistant_identities_farmer_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_identities
    ADD CONSTRAINT assistant_identities_farmer_id_fkey FOREIGN KEY (farmer_id) REFERENCES public.farmers(id);


--
-- Name: assistant_jobs assistant_jobs_farmer_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_jobs
    ADD CONSTRAINT assistant_jobs_farmer_id_fkey FOREIGN KEY (farmer_id) REFERENCES public.assistant_identities(farmer_id);


--
-- Name: assistant_jobs assistant_jobs_field_id_farmer_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_jobs
    ADD CONSTRAINT assistant_jobs_field_id_farmer_id_fkey FOREIGN KEY (field_id, farmer_id) REFERENCES public.fields(id, farmer_id);


--
-- Name: assistant_jobs assistant_jobs_inbound_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_jobs
    ADD CONSTRAINT assistant_jobs_inbound_id_fkey FOREIGN KEY (inbound_id) REFERENCES public.assistant_messages(id);


--
-- Name: assistant_messages assistant_messages_farmer_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_messages
    ADD CONSTRAINT assistant_messages_farmer_id_fkey FOREIGN KEY (farmer_id) REFERENCES public.assistant_identities(farmer_id);


--
-- Name: assistant_messages assistant_messages_field_id_farmer_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_messages
    ADD CONSTRAINT assistant_messages_field_id_farmer_id_fkey FOREIGN KEY (field_id, farmer_id) REFERENCES public.fields(id, farmer_id);


--
-- Name: assistant_observations assistant_observations_farmer_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_observations
    ADD CONSTRAINT assistant_observations_farmer_id_fkey FOREIGN KEY (farmer_id) REFERENCES public.assistant_identities(farmer_id);


--
-- Name: assistant_observations assistant_observations_field_id_farmer_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_observations
    ADD CONSTRAINT assistant_observations_field_id_farmer_id_fkey FOREIGN KEY (field_id, farmer_id) REFERENCES public.fields(id, farmer_id);


--
-- Name: assistant_observations assistant_observations_inbound_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_observations
    ADD CONSTRAINT assistant_observations_inbound_id_fkey FOREIGN KEY (inbound_id) REFERENCES public.assistant_messages(id);


--
-- Name: crop_season_audit crop_season_audit_field_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.crop_season_audit
    ADD CONSTRAINT crop_season_audit_field_id_fkey FOREIGN KEY (field_id) REFERENCES public.fields(id) ON DELETE CASCADE;


--
-- Name: crop_seasons crop_seasons_field_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.crop_seasons
    ADD CONSTRAINT crop_seasons_field_id_fkey FOREIGN KEY (field_id) REFERENCES public.fields(id);


--
-- Name: farmer_location_audit farmer_location_audit_farmer_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.farmer_location_audit
    ADD CONSTRAINT farmer_location_audit_farmer_id_fkey FOREIGN KEY (farmer_id) REFERENCES public.farmers(id) ON DELETE CASCADE;


--
-- Name: farmer_messages farmer_messages_advisory_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.farmer_messages
    ADD CONSTRAINT farmer_messages_advisory_id_fkey FOREIGN KEY (advisory_id) REFERENCES public.advisories(id);


--
-- Name: field_change_audit field_change_audit_field_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.field_change_audit
    ADD CONSTRAINT field_change_audit_field_id_fkey FOREIGN KEY (field_id) REFERENCES public.fields(id) ON DELETE CASCADE;


--
-- Name: fields fields_farmer_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.fields
    ADD CONSTRAINT fields_farmer_id_fkey FOREIGN KEY (farmer_id) REFERENCES public.farmers(id);


--
-- Name: irrigation_decisions irrigation_decisions_season_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.irrigation_decisions
    ADD CONSTRAINT irrigation_decisions_season_id_fkey FOREIGN KEY (season_id) REFERENCES public.crop_seasons(id);


--
-- Name: irrigation_settings irrigation_settings_field_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.irrigation_settings
    ADD CONSTRAINT irrigation_settings_field_id_fkey FOREIGN KEY (field_id) REFERENCES public.fields(id);


--
-- Name: advisories; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.advisories ENABLE ROW LEVEL SECURITY;

--
-- Name: assistant_messages; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.assistant_messages ENABLE ROW LEVEL SECURITY;

--
-- Name: assistant_observations; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.assistant_observations ENABLE ROW LEVEL SECURITY;

--
-- Name: advisories assistant_owned_advisory; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY assistant_owned_advisory ON public.advisories FOR SELECT TO aquaproof_assistant_reader USING ((EXISTS ( SELECT 1
   FROM public.fields f
  WHERE (f.id = advisories.field_id))));


--
-- Name: fields assistant_owned_field; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY assistant_owned_field ON public.fields FOR SELECT TO aquaproof_assistant_reader USING (((farmer_id = current_setting('aquaproof.farmer'::text, true)) AND (archived_at IS NULL)));


--
-- Name: farmer_messages assistant_owned_legacy_message; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY assistant_owned_legacy_message ON public.farmer_messages FOR SELECT TO aquaproof_assistant_reader USING ((EXISTS ( SELECT 1
   FROM public.advisories a
  WHERE (a.id = farmer_messages.advisory_id))));


--
-- Name: assistant_messages assistant_owned_message; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY assistant_owned_message ON public.assistant_messages FOR SELECT TO aquaproof_assistant_reader USING ((farmer_id = current_setting('aquaproof.farmer'::text, true)));


--
-- Name: assistant_observations assistant_owned_observation; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY assistant_owned_observation ON public.assistant_observations FOR SELECT TO aquaproof_assistant_reader USING ((farmer_id = current_setting('aquaproof.farmer'::text, true)));


--
-- Name: crop_seasons assistant_owned_season; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY assistant_owned_season ON public.crop_seasons FOR SELECT TO aquaproof_assistant_reader USING ((EXISTS ( SELECT 1
   FROM public.fields f
  WHERE (f.id = crop_seasons.field_id))));


--
-- Name: irrigation_settings assistant_owned_settings; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY assistant_owned_settings ON public.irrigation_settings FOR SELECT TO aquaproof_assistant_reader USING ((EXISTS ( SELECT 1
   FROM public.fields f
  WHERE (f.id = irrigation_settings.field_id))));


--
-- Name: crop_season_audit; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.crop_season_audit ENABLE ROW LEVEL SECURITY;

--
-- Name: crop_seasons; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.crop_seasons ENABLE ROW LEVEL SECURITY;

--
-- Name: farmer_location_audit; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.farmer_location_audit ENABLE ROW LEVEL SECURITY;

--
-- Name: farmer_messages; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.farmer_messages ENABLE ROW LEVEL SECURITY;

--
-- Name: field_change_audit; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.field_change_audit ENABLE ROW LEVEL SECURITY;

--
-- Name: fields; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.fields ENABLE ROW LEVEL SECURITY;

--
-- Name: irrigation_settings; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.irrigation_settings ENABLE ROW LEVEL SECURITY;

--
-- PostgreSQL database dump complete
--


