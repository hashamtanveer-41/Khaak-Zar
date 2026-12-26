-- Run only in a newly migrated, empty, isolated coursework database.
BEGIN;
DO $$
DECLARE
    n integer;
    farmer text;
    parcel text;
    crop text;
    season bigint;
    advisory bigint;
    inbound uuid;
BEGIN
    IF current_database() <> 'aquaproof_test_coursework' OR EXISTS (SELECT 1 FROM farmers) THEN
        RAISE EXCEPTION 'Use the empty aquaproof_test_coursework database';
    END IF;
    FOR n IN 1..12 LOOP
        farmer := 'COURSE-FARMER-' || n;
        parcel := 'COURSE-FIELD-' || n;
        crop := (ARRAY['Wheat','Rice','Cotton','Maize'])[1 + (n % 4)];
        INSERT INTO farmers(id,name,email,phone,region,district,tehsil,village)
        VALUES (farmer, 'Coursework farmer ' || n, 'course-' || n || '@example.invalid',
                'COURSEWORK-' || n, 'Punjab',
                (ARRAY['Multan','Lodhran','Khanewal'])[1+(n%3)], 'Coursework tehsil', 'Coursework village');
        CALL register_field_with_season(parcel, farmer, 'Parcel ' || n, 'Loam',
              (ARRAY['Canal','Tubewell','Canal + Tubewell','Rain-fed'])[1+(n%4)],
              ST_AsGeoJSON(ST_MakeEnvelope(71 + n*0.01, 30, 71 + n*0.01 + n*0.0001, 30.001, 4326)), crop);
        SELECT id INTO season FROM crop_seasons WHERE field_id=parcel;
        IF n <> 12 THEN
            UPDATE crop_seasons SET planted = DATE '2026-11-01' + n WHERE id=season;
        END IF;
        INSERT INTO irrigation_settings(field_id,settings) VALUES (parcel,
            '{"taw_mm":150,"initial_depletion_mm":60,"allowable_depletion":0.5,"efficiency":0.7,"surface_taw_mm":20,"surface_raw_mm":8,"initial_surface_depletion_mm":8}'::jsonb);
        INSERT INTO advisories(field_id,subject,body) VALUES (parcel,'Historical coursework notice','Training record')
        RETURNING id INTO advisory;
        INSERT INTO farmer_messages(advisory_id,message_id,body,status)
        VALUES (advisory,'course-legacy-' || n,'Coursework reply','review');
        INSERT INTO assistant_identities(farmer_id,language) VALUES (farmer,'ur');
        inbound := md5('course-inbound-' || n)::uuid;
        INSERT INTO assistant_messages(id,farmer_id,field_id,direction,kind,status,body,dedupe)
        VALUES (inbound,farmer,parcel,'inbound','reply','received','Coursework observation','course-inbound-' || n),
               (md5('course-outbound-' || n)::uuid,farmer,parcel,'outbound','daily',
                CASE WHEN n%3=0 THEN 'review' ELSE 'sent' END,'Historical coursework advice','course-outbound-' || n);
        INSERT INTO assistant_jobs(farmer_id,field_id,kind,inbound_id,local_day,dedupe,status)
        VALUES (farmer,parcel,'inbound',inbound,DATE '2026-12-01','course-job-' || n,'done');
        INSERT INTO assistant_observations(farmer_id,field_id,inbound_id,measurements,status)
        VALUES (farmer,parcel,inbound,jsonb_build_object('day','2026-12-01','rainfall_mm',n),'review');
        INSERT INTO assistant_model_limits(bucket,scope,calls)
        VALUES (TIMESTAMPTZ '2026-12-01 00:00:00+00' + n * INTERVAL '1 hour','coursework',n);
        INSERT INTO assistant_audit(farmer_id,message_id,action,detail)
        VALUES (farmer,inbound,'coursework_observation','{}');
        INSERT INTO irrigation_decisions(season_id,irrigation_date,revision,action,canal_m3,pump_m3,
                                        weather_source,weather_retrieved_at)
        VALUES (season,DATE '2026-12-02',1,CASE WHEN n%2=0 THEN 'accept' ELSE 'skip' END,
                CASE WHEN n%2=0 THEN 20 ELSE 0 END,0,'Coursework historical fixture','2026-12-01 00:00:00+00');
        UPDATE fields SET boundary=ST_MakeEnvelope(71+n*0.01,30,71+n*0.01+n*0.00015,30.001,4326) WHERE id=parcel;
    END LOOP;
    -- Registry corrections: the migration 015 trigger records each changed location attribute.
    UPDATE farmers SET district = district || ' (corrected)', village = village || ' (corrected)'
    WHERE id LIKE 'COURSE-FARMER-%';
    CALL register_field_with_season('COURSE-FIELD-EXTRA','COURSE-FARMER-1','Second parcel','Loam','Canal',
          ST_AsGeoJSON(ST_MakeEnvelope(71.2,30,71.201,30.001,4326)),'Wheat');
END;
$$;
COMMIT;
