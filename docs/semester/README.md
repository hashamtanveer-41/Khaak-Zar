# Database Systems semester project

Khaak-Zar is a geospatial agricultural database and decision support system. It addresses fragmented land, crop, irrigation and farmer communication records. Agriculture officers register farmers, map parcels, maintain crop seasons and review stored irrigation decisions. Verified farmers receive advice in their own language through WhatsApp. Data provenance and access controls allow the officer to review what was recorded and communicated.

The implementation uses PostgreSQL 16+ and PostGIS, FastAPI and React. The team confirmed that the instructor permits PostgreSQL for this project. PostgreSQL supports the existing WGS84 geospatial data and row-level access policies.

## Requirements

- Register farmers independently of parcels and associate multiple parcels with a single farmer.
- Save valid WGS84 polygon geometry, derive its geographic area and preserve historical crop seasons.
- Maintain water supply settings, weather provenance and revisioned irrigation decisions.
- Archive fields and preserve history until an officer explicitly permanently deletes a field.
- Verify a farmer's channel identity before delivering advice, queue inbound and outbound records, and hold risky observations for officer review.
- Retrieve database summaries using relational queries and provide reproducible SQL, including audit history.

## ER design

~~~mermaid
erDiagram
    FARMERS {
        text id PK
        text name
        text email
        text phone
        text region
        text district
        text tehsil
        text village
    }
    FIELDS {
        text id PK
        text farmer_id FK
        text name
        text soil
        text source
        polygon boundary
        point representative_point
        timestamptz archived_at
    }
    CROP_SEASONS {
        bigint id PK
        text field_id FK
        text crop
        text variety
        date planted
    }
    IRRIGATION_SETTINGS {
        text field_id PK, FK
        jsonb settings
        timestamptz measured_at
    }
    IRRIGATION_DECISIONS {
        bigint season_id PK, FK
        date irrigation_date PK
        integer revision PK
        text action
        float canal_m3
        float pump_m3
        text weather_source
        timestamptz weather_retrieved_at
        timestamptz recorded_at
    }
    ADVISORIES {
        bigint id PK
        text field_id FK
        text subject
        text body
        timestamptz scheduled_at
        timestamptz sent_at
        timestamptz failed_at
    }
    FARMER_MESSAGES {
        bigint id PK
        bigint advisory_id FK
        text message_id UK
        text body
        jsonb parsed
        timestamptz approved_at
        text status
        timestamptz received_at
    }
    ASSISTANT_IDENTITIES {
        text farmer_id PK, FK
        text email UK
        text whatsapp_phone UK
        text language
        timestamptz verified_at
        timestamptz whatsapp_verified_at
        timestamptz created_at
    }
    ASSISTANT_MESSAGES {
        uuid id PK
        text farmer_id FK
        text field_id FK
        text direction
        text kind
        text status
        text body
        jsonb evidence
        jsonb usage
        text dedupe UK
        text channel
        text whatsapp_transport
        text provider_message_id
        timestamptz created_at
    }
    ASSISTANT_JOBS {
        bigint id PK
        text farmer_id FK
        text field_id FK
        uuid inbound_id FK
        text kind
        date local_day
        text dedupe UK
        text status
        integer attempt
        timestamptz available_at
        text channel
    }
    ASSISTANT_OBSERVATIONS {
        bigint id PK
        text farmer_id FK
        text field_id FK
        uuid inbound_id FK, UK
        jsonb measurements
        text status
        timestamptz reviewed_at
    }
    ASSISTANT_AUDIT {
        bigint id PK
        text farmer_id FK
        uuid message_id FK
        text action
        jsonb detail
        timestamptz created_at
    }
    FIELD_CHANGE_AUDIT {
        bigint id PK
        text field_id FK
        text action
        timestamptz recorded_at
    }
    ASSISTANT_MODEL_LIMITS {
        timestamptz bucket PK
        text scope PK
        integer calls
    }
    FARMERS ||--o{ FIELDS : owns
    FIELDS ||--o{ CROP_SEASONS : contains
    FIELDS ||--o| IRRIGATION_SETTINGS : configures
    CROP_SEASONS ||--o{ IRRIGATION_DECISIONS : records
    FIELDS ||--o{ ADVISORIES : receives
    ADVISORIES ||--o{ FARMER_MESSAGES : receives
    FARMERS ||--o| ASSISTANT_IDENTITIES : enrolls
    ASSISTANT_IDENTITIES ||--o{ ASSISTANT_MESSAGES : exchanges
    FIELDS o|--o{ ASSISTANT_MESSAGES : concerns
    ASSISTANT_IDENTITIES ||--o{ ASSISTANT_JOBS : schedules
    FIELDS o|--o{ ASSISTANT_JOBS : concerns
    ASSISTANT_MESSAGES o|--o{ ASSISTANT_JOBS : initiates
    ASSISTANT_MESSAGES ||--o| ASSISTANT_OBSERVATIONS : yields
    ASSISTANT_IDENTITIES ||--o{ ASSISTANT_OBSERVATIONS : reports
    FIELDS ||--o{ ASSISTANT_OBSERVATIONS : concerns
    ASSISTANT_IDENTITIES o|--o{ ASSISTANT_AUDIT : relates
    ASSISTANT_MESSAGES o|--o{ ASSISTANT_AUDIT : relates
    FIELDS ||--o{ FIELD_CHANGE_AUDIT : records
~~~

A farmer participates optionally in ownership and enrollment. Each field requires exactly one farmer. Each irrigation decision is identified by its season, date and revision. A message can concern a specific field or the farmer's entire conversation. The composite foreign key (field_id, farmer_id) enforces matching ownership. Model rate-limit buckets are independent operational records.

### EER water-supply specialization

A configured field may use a canal, tubewell or both. The conceptual supertype Water Supply has overlapping, optional Canal Supply and Tubewell Supply specializations. Canal supply has a first date, rotation cycle, flow rate and allotted hours. Tubewell supply has flow rate, daily operating hours and hourly cost. The physical implementation currently stores the optional typed subtype configurations inside irrigation_settings.settings JSONB. A rain-fed field may have neither subtype. This design describes the existing application semantics; subtype tables are a proposed normalization decomposition.

## Relational schema and normalization

PK indicates primary key; FK indicates foreign key; AK indicates alternate unique key. See migrations 001–015 for full types, nullability, checks and indexes.

| Relation | Key and significant dependencies |
| --- | --- |
| farmers | id PK → name, email, phone, region, village, district, tehsil |
| fields | id PK → farmer_id FK, name, soil, source, boundary, archived_at; boundary → generated representative_point |
| crop_seasons | id PK → field_id FK, crop, variety, planted; (field_id, planted) unique for known planting dates |
| irrigation_settings | field_id PK/FK → settings, measured_at |
| advisories | id PK → field_id FK, subject, body, schedule, delivery timestamps |
| farmer_messages | id PK; message_id AK → advisory_id FK, body, parsed, approved_at, status, received_at |
| assistant_identities | farmer_id PK/FK → contact, language, verification timestamps; non-null email and WhatsApp phone each unique |
| assistant_messages | id PK; dedupe AK → farmer_id FK, optional field_id FK, kind, status, body, evidence, timestamps, transport metadata |
| assistant_jobs | id PK; dedupe AK → farmer_id FK, optional field_id FK, inbound_id FK, kind, local_day, status, attempts, scheduling and errors |
| assistant_observations | id PK; inbound_id AK/FK → farmer_id FK, field_id FK, measurements, status, timestamps |
| assistant_model_limits | (bucket, scope) PK → calls |
| assistant_audit | id PK → optional farmer_id FK, optional message_id FK, action, detail, created_at |
| irrigation_decisions | (season_id FK, irrigation_date, revision) PK → action, canal_m3, pump_m3, weather_source, weather_retrieved_at, recorded_at |
| field_change_audit | id PK → field_id FK, action, recorded_at |

A universal farmer-field-season record repeats farmer names, locations, field geometry and crop history. An update can create conflicting names, inserting a farmer would require a field, and deleting the last crop season could remove the farmer's information. The decomposition into farmers, fields and crop_seasons removes those anomalies. In the decomposition, common attributes are keys of the referenced relation, so natural joins are lossless for connected records, and left joins retain optional relationships.

First normal form is demonstrated on scalar registry attributes. Second normal form is demonstrated by irrigation_decisions, where plan amounts and weather provenance depend on the entire season/date/revision key. Third normal form and BCNF hold for the core scalar relations farmers, crop_seasons (with known date determinants), advisories, farmer_messages, assistant_model_limits, irrigation_decisions and field_change_audit under the listed business dependencies. Geography labels are free text, so village name alone does not determine district. PostgreSQL permits multiple NULL values in a unique key, so unknown planting dates and unenrolled contacts are not unconditional alternate keys.

The full schema deliberately has some physical exceptions. fields stores a generated representative point determined by boundary, so its generated column is a controlled dependency. assistant messages, jobs, observations and audit retain owner identifiers for access control and composite referential integrity, even where an associated field or message determines an owner. JSONB settings, evidence and measurements contain structured documents and are not presented as strictly atomic 1NF relations. For formal irrigation decomposition, use FieldSoilSetting(field_id, soil parameters, measured_at), CanalSupply(field_id, first_date, cycle_days, hours, flow_m3_hour) and TubewellSupply(field_id, flow_m3_hour, hours_per_day, pkr_hour). Each subtype has field_id as its key. A left join on field_id reconstructs optional configurations losslessly; all subtype dependencies have a key determinant. Energy cost derivation and observation provenance need their own dependency analysis if migrated. This decomposition is a design exercise; the operational JSON settings remain authoritative.

## Relational algebra examples

Let F be fields, P be farmers and S be crop_seasons.

- Active field names: π(name)(σ(archived_at IS NULL)(F)). Selection and projection.
- Farmer and field names: π(P.name, F.name)(P ⋈(P.id = F.farmer_id) F). Theta join.
- Owners with no fields: π(id)(P) − ρ(id)(π(farmer_id)(F)). Set difference with renaming.
- Owners using canal and tubewell: π(farmer_id)(σ(source contains 'Canal')(F)) ∩ π(farmer_id)(σ(source contains 'Tubewell')(F)). Intersection.
- Field counts by farmer: γ(farmer_id, COUNT(id) → field_count)(F). Extended relational algebra grouping.

The corresponding retrieval patterns appear in the reports and registry.

## SQL implementation and demonstration

The additive migration [014_database_reports.sql](../../backend/migrations/014_database_reports.sql) creates five views, a field change audit relation and trigger, a field registration procedure, and an archive function. The existing WhatsApp phone-change trigger revokes verification. The application invokes both new routines through its normal registration and archive entry points. The registration transaction also includes creation of a new farmer when necessary.

The officer's Database Reports page exposes 16 fixed SELECT queries from [database_reports.py](../../backend/app/database_reports.py), each showing the executed SQL and its relational concepts. The standalone [queries.sql](queries.sql) collection contains the same statements for course submission and direct SQL demonstration. Reports return up to 500 rows, require an authenticated officer session and use read-only database transactions. Planned irrigation volume is based on latest accepted or edited revisions, and represents proposed action.

Use the demonstration script [coursework_demonstration.sql](../../backend/tests/fixtures/coursework_demonstration.sql) to inspect transaction rollback and actual query plans. Note that a sequential scan may be optimal with a tiny dataset. Compare estimated rows, actual rows, buffers and execution time; the forced index plan illustrates an alternative access path and does not establish a speed-up.

### Additional database objects (migration 015)

[015_database_extras.sql](../../backend/migrations/015_database_extras.sql) is additive and adds:

- Tables `crop_season_audit` and `farmer_location_audit`, both cascading from their parent and protected by row level security.
- Triggers `audit_crop_season_change` (season created, or crop, variety or planting date changed) and `audit_farmer_location_change` (region, district, tehsil or village changed). Updates that change nothing are not logged.
- Functions `field_summary(field_id)` and `region_crop_share(region)` (window function share of acres), and procedure `prune_model_limits(older_than, INOUT deleted)` which refuses to delete buckets younger than one day.

The database now has 16 application tables, 5 views, 5 routines and 4 audit or security triggers.

### Further coursework documents

- [optimization.md](optimization.md): benchmark at 30,000 fields, correlated subquery versus window function, index experiments.
- [transactions.md](transactions.md): commit, rollback, savepoint, isolation, and the in-app Transaction Lab.
- [user-guide.md](user-guide.md): the Database Reports tabs, including the Live SQL Log and the Performance tab.
- [schema.sql](schema.sql): consolidated schema dump for reading.

### Observed query plans

The 13-parcel coursework dataset was tested using isolated PostgreSQL 19 (PGlite 0.6.4) with PostGIS 3.7. The owner filter returned two rows in both executions.

| Access path | Estimated cost | Shared buffer hits | Observed execution time |
| --- | ---: | ---: | ---: |
| Sequential scan, optimizer default | 0.00–1.16 | 1 | 0.381 ms |
| Forced index scan, fields_farmer_idx | 0.14–8.17 | 3 | 0.045 ms |

The optimizer preferred the sequential scan because the small table fit in one page. The index plan located the same two rows using the farmer foreign key. A single observed timing is sensitive to caching and WASM runtime overhead. The spatial bounding-box query also chose a sequential scan because it matched all 13 parcels. The rollback demonstration independently returned zero remaining field and season rows after rolling back the savepoint.

## Isolated coursework dataset

Create a fresh disposable PostGIS database named aquaproof_test_coursework and set DATABASE_URL to that database. Run migrations from backend with python -m app.database, then execute backend/tests/fixtures/coursework.sql in psql. It rejects other database names and a populated farmer table. The script loads at least 12 records into each of the 14 original application tables (the two audit tables fill through their triggers, with at least 12 rows each), with an additional parcel for a farmer having multiple fields. The records are synthetic, reserved for isolated SQL coursework. Keep WhatsApp background jobs and service health disabled, and use direct SQL reports for this dataset. Never connect the live prediction or provider pipeline to it.

For the real-data dashboard, configure officer sign-in as described in the root README and select Database Reports from the workspace navigation or the header. The direct page is `/app/?page=database-reports`. Run a report and discuss the visible SQL and result. The Schema & ER Design tab inspects actual columns, keys and foreign key relationships with normalization notes. Views, Triggers & Routines displays the actual stored object definitions and indexes.

## Presentation

A 10-minute demonstration can cover the problem and diagram (2 minutes), normalization and keys (2 minutes), live reports and SQL (3 minutes), triggers and rollback/index plans (2 minutes), and limitations and contribution (1 minute). Each member should write their own one-page reflection covering their actual contributions and course learning (see [reflections-template.md](reflections-template.md)). A minute-by-minute plan is in [presentation.md](presentation.md).
