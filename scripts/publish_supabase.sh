#!/usr/bin/env bash
# publish_supabase.sh: copy the published schema from the local database to Supabase, keep it
# out of reach of Supabase's API roles, and check every table's row count against the local copy.
#
# Run from the repo root after sql/07_publish.sql:
#   export SUPABASE_DB_URL='postgresql://postgres.<project-ref>@<pooler-host>:5432/postgres'
#   bash scripts/publish_supabase.sh
#
# The URL carries no password: psql and pg_dump ask for it at a hidden prompt, or read ~/.pgpass.
# The local database is reached through the usual PGHOST, PGPORT and PGUSER variables.

set -euo pipefail

: "${SUPABASE_DB_URL:?Set SUPABASE_DB_URL to the Supabase Session pooler URI (without the password)}"
LOCAL_DB="${LOCAL_DB:-filing_signals}"

COUNT_SQL="
SELECT 'published.company_financials', count(*) FROM published.company_financials
UNION ALL SELECT 'published.filing_returns', count(*) FROM published.filing_returns
UNION ALL SELECT 'published.data_quality_report', count(*) FROM published.data_quality_report
UNION ALL SELECT 'published.data_dictionary', count(*) FROM published.data_dictionary
ORDER BY 1;"

echo "Copying schema 'published' from $LOCAL_DB to Supabase (enter the Supabase password if asked)..."
# --clean --if-exists drops the earlier copy first; --no-owner and --no-privileges leave out local roles.
# The restore runs in one transaction, so a failed copy leaves the previous one in place.
pg_dump -d "$LOCAL_DB" --schema=published --clean --if-exists --no-owner --no-privileges \
    | psql "$SUPABASE_DB_URL" -v ON_ERROR_STOP=1 --single-transaction --quiet > /dev/null

echo "Restricting access and counting rows on Supabase..."
# Supabase's API roles (anon, authenticated) get no access to the schema; it isn't exposed to the API anyway.
REMOTE_COUNTS=$(psql "$SUPABASE_DB_URL" -v ON_ERROR_STOP=1 -At -F ',' <<SQL
REVOKE ALL ON SCHEMA published FROM anon, authenticated;
REVOKE ALL ON ALL TABLES IN SCHEMA published FROM anon, authenticated;
$COUNT_SQL
SQL
)
REMOTE_COUNTS=$(printf '%s\n' "$REMOTE_COUNTS" | grep '^published\.')
LOCAL_COUNTS=$(psql -d "$LOCAL_DB" -v ON_ERROR_STOP=1 -At -F ',' -c "$COUNT_SQL")

# Log each table: local rows in = rows found on Supabase + rows missing there
VALUES_SQL=$(join -t ',' <(printf '%s\n' "$LOCAL_COUNTS") <(printf '%s\n' "$REMOTE_COUNTS") \
    | awk -F ',' '{ printf "%s(%s, %s, %s)", (NR > 1 ? ", " : ""), "'"'"'supabase: " $1 "'"'"'", $2, $3 }')

psql -d "$LOCAL_DB" -v ON_ERROR_STOP=1 --quiet <<SQL
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT 'publish_supabase.sh', 'publish', table_name, local_rows, supabase_rows, 0, local_rows - supabase_rows
FROM (VALUES $VALUES_SQL) AS c (table_name, local_rows, supabase_rows);
SQL

echo
echo "table,local_rows,supabase_rows"
join -t ',' <(printf '%s\n' "$LOCAL_COUNTS") <(printf '%s\n' "$REMOTE_COUNTS")

if [ "$LOCAL_COUNTS" = "$REMOTE_COUNTS" ]; then
    echo "OK: every Supabase table matches its local row count."
else
    echo "MISMATCH: Supabase row counts differ from the local copy." >&2
    exit 1
fi
