-- 00_setup.sql: create the schemas, the audit log and the rejects table.
-- Safe to run more than once: every object is created only if it doesn't exist.
-- Run from the repo root: psql -d filing_signals -f sql/00_setup.sql

\set ON_ERROR_STOP on

-- Create everything in one transaction
BEGIN;

-- Schemas: raw text, typed and checked data, and published outputs
CREATE SCHEMA IF NOT EXISTS staging;
CREATE SCHEMA IF NOT EXISTS clean;
CREATE SCHEMA IF NOT EXISTS reporting;

-- clean.audit_log: one row per load or transformation step; every input row is
-- kept, rejected or filtered
CREATE TABLE IF NOT EXISTS clean.audit_log (
    audit_id        BIGINT              GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    run_at          TIMESTAMPTZ         NOT NULL DEFAULT now(),
    script          TEXT                NOT NULL,
    stage           TEXT                NOT NULL,
    table_name      TEXT                NOT NULL,
    rows_in         BIGINT              NOT NULL,
    rows_kept       BIGINT              NOT NULL,
    rows_rejected   BIGINT              NOT NULL DEFAULT 0,
    rows_filtered   BIGINT              NOT NULL DEFAULT 0,
    CONSTRAINT audit_log_reconciles
        CHECK (rows_in = rows_kept + rows_rejected + rows_filtered)
);

-- clean.rejects: rows that failed a check, with the reason and the raw row
CREATE TABLE IF NOT EXISTS clean.rejects (
    reject_id       BIGINT              GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    rejected_at     TIMESTAMPTZ         NOT NULL DEFAULT now(),
    stage           TEXT                NOT NULL,
    source_table    TEXT                NOT NULL,
    row_key         TEXT                NULL,
    reason          TEXT                NOT NULL,
    raw_row         JSONB               NULL
);

COMMIT;
