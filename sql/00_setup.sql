\set ON_ERROR_STOP on
BEGIN;


CREATE SCHEMA IF NOT EXISTS staging;
CREATE SCHEMA IF NOT EXISTS clean;
CREATE SCHEMA IF NOT EXISTS reporting;

CREATE TABLE IF NOT EXISTS clean.audit_log(
    audit_id        BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY, 
    run_at          TIMESTAMPTZ NOT NULL DEFAULT now(), 
    script          TEXT NOT NULL, 
    stage           TEXT NOT NULL, 
    table_name      TEXT NOT NULL, 
    rows_in         BIGINT NOT NULL, 
    rows_kept       BIGINT NOT NULL, 
    rows_rejected   BIGINT NOT NULL DEFAULT 0, 
    rows_filtered   BIGINT NOT NULL DEFAULT 0, 
    CONSTRAINT audit_log_reconciles
        CHECK (rows_in = rows_kept + rows_rejected + rows_filtered)
);
CREATE TABLE IF NOT EXISTS clean.rejects(
    reject_id       BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY, 
    rejected_at     TIMESTAMPTZ NOT NULL DEFAULT now(), 
    stage           TEXT NOT NULL, 
    source_table    TEXT NOT NULL, 
    row_key         TEXT, 
    reason          TEXT NOT NULL, 
    raw_row         JSONB
);

COMMIT;

