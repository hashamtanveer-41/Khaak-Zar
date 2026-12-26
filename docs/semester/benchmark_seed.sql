-- Synthetic data at scale for the query optimization analysis (docs/semester/optimization.md).
-- Run only in a newly migrated, empty database named aquaproof_test_bench. It refuses to run elsewhere.
-- Row counts: 20,000 farmers, 30,000 fields, 45,000 crop seasons, 90,000 irrigation decisions,
-- 20,000 assistant identities and 120,000 assistant messages.
BEGIN;
DO $$
BEGIN
    IF current_database() <> 'aquaproof_test_bench' OR EXISTS (SELECT 1 FROM farmers) THEN
        RAISE EXCEPTION 'Use the empty aquaproof_test_bench database';
    END IF;
END;
$$;

INSERT INTO farmers(id, name, email, phone, region, district, tehsil, village)
SELECT 'B-FARMER-' || n, 'Benchmark farmer ' || n, 'bench-' || n || '@example.invalid', 'BENCH-' || n,
       (ARRAY['Punjab', 'Sindh', 'Khyber Pakhtunkhwa', 'Balochistan'])[1 + n % 4],
       'District ' || (n % 40), 'Tehsil ' || (n % 120), 'Village ' || (n % 900)
FROM generate_series(1, 20000) AS n;

-- Fields are small rectangles scattered across Pakistan. Every sixth field is archived.
INSERT INTO fields(id, farmer_id, name, soil, source, boundary, archived_at)
SELECT 'B-FIELD-' || n, 'B-FARMER-' || (1 + (n % 20000)), 'Parcel ' || n,
       (ARRAY['Loam', 'Clay loam', 'Sandy loam', 'Silty clay'])[1 + n % 4],
       (ARRAY['Canal', 'Tubewell', 'Canal + Tubewell', 'Rain-fed'])[1 + n % 4],
       ST_MakeEnvelope(61 + (n % 1500) * 0.005, 25 + (n / 1500) * 0.01,
                       61 + (n % 1500) * 0.005 + 0.002 + (n % 7) * 0.0003,
                       25 + (n / 1500) * 0.01 + 0.002, 4326),
       CASE WHEN n % 6 = 0 THEN now() - INTERVAL '10 days' END
FROM generate_series(1, 30000) AS n;

INSERT INTO crop_seasons(field_id, crop, variety, planted)
SELECT 'B-FIELD-' || (1 + (n % 30000)), (ARRAY['Wheat', 'Rice', 'Cotton', 'Maize', 'Sugarcane'])[1 + n % 5],
       'Variety ' || (n % 9), DATE '2024-10-01' + (n / 30000) * 180 + (n % 30000) % 120
FROM generate_series(0, 44999) AS n;

INSERT INTO irrigation_decisions(season_id, irrigation_date, revision, action, canal_m3, pump_m3,
                                 weather_source, weather_retrieved_at)
SELECT s.id, DATE '2026-01-01' + (g % 150), 1 + (g % 3),
       a.action, CASE WHEN a.action = 'skip' THEN 0 ELSE (s.id + g) % 40 END,
       CASE WHEN a.action = 'skip' THEN 0 ELSE (s.id * (g + 1)) % 25 END,
       'Benchmark fixture', TIMESTAMPTZ '2026-01-01 00:00:00+00'
FROM crop_seasons s CROSS JOIN generate_series(0, 1) AS g
CROSS JOIN LATERAL (SELECT (ARRAY['accept', 'skip', 'edit'])[1 + ((s.id + g) % 3)::int] AS action) a
ON CONFLICT DO NOTHING;

INSERT INTO assistant_identities(farmer_id, language, whatsapp_phone, whatsapp_verified_at)
SELECT 'B-FARMER-' || n, 'ur', '+9230' || lpad(n::text, 8, '0'),
       CASE WHEN n % 3 <> 0 THEN now() - INTERVAL '30 days' END
FROM generate_series(1, 20000) AS n;

INSERT INTO assistant_messages(id, farmer_id, direction, kind, status, body, dedupe, created_at)
SELECT md5('bench-message-' || n)::uuid, 'B-FARMER-' || (1 + (n % 20000)), 'outbound',
       (ARRAY['daily', 'correction', 'reply', 'manual'])[1 + n % 4],
       (ARRAY['sent', 'sent', 'sent', 'review', 'failed'])[1 + n % 5], 'Benchmark advice',
       'bench-message-' || n, now() - (n % 90) * INTERVAL '1 day'
FROM generate_series(1, 120000) AS n;
COMMIT;
ANALYZE;
