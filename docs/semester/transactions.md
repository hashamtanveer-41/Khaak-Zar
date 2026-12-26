# Transaction examples

## 1. Atomic registration (built into the application)

`register_field_with_season` (migration 014) inserts a field and its first crop season. Both statements run in the
caller's transaction, so either both rows exist or neither does. The registration endpoint also creates a new farmer in
the same transaction when needed.

Open Database Reports, then the Transaction Lab tab, and press **Run the demonstration**. It does this on the real
database and always rolls back:

1. Call the procedure with valid data. Inside the open transaction: 1 field, 1 crop season, 1 audit row (the trigger
   fired).
2. `ROLLBACK`. Afterwards all three counts are 0.
3. Call the procedure again with a NULL crop. The season insert is rejected by the NOT NULL constraint after the field
   was already inserted. The failure aborts the transaction, and a check afterwards shows no half-finished field.

Rolled-back inserts leave gaps in sequences (for example `crop_seasons.id`). That is normal PostgreSQL behaviour and no
rows remain.

## 2. SQL to run by hand in psql

```sql
-- Commit
BEGIN;
UPDATE fields SET name = 'Renamed in a transaction' WHERE id = 'COURSE-FIELD-1';
SELECT name FROM fields WHERE id = 'COURSE-FIELD-1';   -- new name, visible to this session only
COMMIT;

-- Rollback
BEGIN;
DELETE FROM crop_seasons WHERE field_id = 'COURSE-FIELD-2';
SELECT count(*) FROM crop_seasons WHERE field_id = 'COURSE-FIELD-2';   -- 0
ROLLBACK;
SELECT count(*) FROM crop_seasons WHERE field_id = 'COURSE-FIELD-2';   -- the rows are back

-- Savepoint: undo only the second step
BEGIN;
UPDATE farmers SET village = 'Step one' WHERE id = 'COURSE-FARMER-3';
SAVEPOINT before_mistake;
UPDATE farmers SET village = 'Step two (mistake)' WHERE id = 'COURSE-FARMER-3';
ROLLBACK TO SAVEPOINT before_mistake;
COMMIT;                                                  -- village is 'Step one'
```

## 3. Isolation: two sessions

The application reads the registry under `REPEATABLE READ READ ONLY` so one response is a consistent snapshot. To see
the difference, open two psql sessions:

```sql
-- Session A                                   -- Session B
BEGIN ISOLATION LEVEL REPEATABLE READ;
SELECT count(*) FROM fields;                   -- 13
                                               INSERT INTO farmers ... ; (or a new field) COMMIT;
SELECT count(*) FROM fields;                   -- still 13 (snapshot)
COMMIT;
SELECT count(*) FROM fields;                   -- 14
```

Under the default READ COMMITTED the second count in session A would already show 14.

## 4. Concurrency control in the application

Irrigation decisions use a field row lock and a revision number: a decision is rejected when its revision is stale, so
two officers cannot silently overwrite each other. Permanent deletion locks the field, removes all dependent rows and
audit rows in a single transaction and evicts the weather point only after the commit.
