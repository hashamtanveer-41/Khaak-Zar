-- Execute only within the isolated coursework database after migrations and fixtures.
-- Demonstrate rollback without creating a persistent synthetic record.
BEGIN;
SAVEPOINT before_registration;
CALL register_field_with_season('COURSE-ROLLBACK','COURSE-FARMER-1','Rollback parcel','Loam','Canal',
    ST_AsGeoJSON(ST_MakeEnvelope(71.4,30,71.401,30.001,4326)), 'Wheat');
SELECT id FROM fields WHERE id='COURSE-ROLLBACK';
ROLLBACK TO SAVEPOINT before_registration;
SELECT COUNT(*) AS remaining_fields FROM fields WHERE id='COURSE-ROLLBACK';
SELECT COUNT(*) AS remaining_seasons FROM crop_seasons WHERE field_id='COURSE-ROLLBACK';
ROLLBACK;

-- Compare plans on the same data, without dropping any production indexes.
BEGIN;
ANALYZE fields;
EXPLAIN (ANALYZE, BUFFERS) SELECT id FROM fields WHERE farmer_id='COURSE-FARMER-1';
SET LOCAL enable_seqscan = off;
EXPLAIN (ANALYZE, BUFFERS) SELECT id FROM fields WHERE farmer_id='COURSE-FARMER-1';
ROLLBACK;

-- Spatial index supports bounding-box filtering.
EXPLAIN (ANALYZE, BUFFERS)
SELECT id FROM fields WHERE boundary && ST_MakeEnvelope(71,30,71.2,31,4326);
