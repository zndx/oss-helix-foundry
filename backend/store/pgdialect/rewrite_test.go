package pgdialect

import (
	"errors"
	"strings"
	"testing"

	"github.com/go-sql-driver/mysql"
	"github.com/jackc/pgx/v5/pgconn"
)

func TestRewrite(t *testing.T) {
	cases := []struct{ in, out string }{
		{
			`SELECT id FROM workspaces WHERE id = ? AND deleted_at IS NULL FOR UPDATE`,
			`SELECT id FROM workspaces WHERE id = $1 AND deleted_at IS NULL FOR UPDATE`,
		},
		{
			"SELECT COALESCE(MAX(version), 0) + 1 FROM foundry_ontology_versions\nWHERE ontology_id=? FOR UPDATE",
			"SELECT COALESCE(MAX(version), 0) + 1 FROM (SELECT * FROM foundry_ontology_versions\nWHERE ontology_id=$1 FOR UPDATE) AS foundry_locked",
		},
		{
			`SELECT COALESCE(SUM(e.status='extracted'), 0), COALESCE(SUM(e.document_id IS NULL), 0), COALESCE(SUM(e.facts), 0)`,
			`SELECT COALESCE(SUM(CASE WHEN e.status='extracted' THEN 1 ELSE 0 END), 0), COALESCE(SUM(CASE WHEN e.document_id IS NULL THEN 1 ELSE 0 END), 0), COALESCE(SUM(e.facts), 0)`,
		},
		{
			`SELECT COALESCE(SUM(CASE WHEN charged_at >= ? THEN usd_micros END), 0)`,
			`SELECT COALESCE(SUM(CASE WHEN charged_at >= $1 THEN usd_micros END), 0)`,
		},
		{
			"INSERT INTO users (id, email, display_name) VALUES (?, ?, ?)\nON DUPLICATE KEY UPDATE id = id",
			"INSERT INTO users (id, email, display_name) VALUES ($1, $2, $3)\nON CONFLICT DO NOTHING",
		},
		{
			`INSERT IGNORE INTO foundry_team_members (team_id, workspace_id, user_id) VALUES (?, ?, ?)`,
			`INSERT INTO foundry_team_members (team_id, workspace_id, user_id) VALUES ($1, $2, $3) ON CONFLICT DO NOTHING`,
		},
		{
			`UPDATE t SET at=NOW(6), n=n+VALUES(n) WHERE id=?`,
			`UPDATE t SET at=clock_timestamp(), n=n+VALUES(n) WHERE id=$1`,
		},
		{
			`INSERT INTO spend (id, usd) VALUES (?, ?) ON DUPLICATE KEY UPDATE usd=usd+VALUES(usd)`,
			`INSERT INTO spend (id, usd) VALUES ($1, $2) ON CONFLICT DO UPDATE SET usd=spend.usd+EXCLUDED.usd`,
		},
		{
			`INSERT INTO foundry_review_advice_loads (load_id, workspace_id, ontology_id, due_at) VALUES (?, ?, ?, NOW(6) + INTERVAL ? MICROSECOND) ON DUPLICATE KEY UPDATE owed_at=NOW(6), due_at=GREATEST(COALESCE(due_at, NOW(6)), NOW(6) + INTERVAL ? MICROSECOND), stopped=NULL, attempts=0, failures=0`,
			`INSERT INTO foundry_review_advice_loads (load_id, workspace_id, ontology_id, due_at) VALUES ($1, $2, $3, clock_timestamp() + ($4 * INTERVAL '1 microsecond')) ON CONFLICT DO UPDATE SET owed_at=clock_timestamp(), due_at=GREATEST(COALESCE(foundry_review_advice_loads.due_at, clock_timestamp()), clock_timestamp() + ($5 * INTERVAL '1 microsecond')), stopped=NULL, attempts=0, failures=0`,
		},
		{
			`INSERT INTO foundry_load_resends (load_id, document_id, reason) VALUES (?, ?, ?) ON DUPLICATE KEY UPDATE status='owed', requests=requests+1, requested_at=NOW(6)`,
			`INSERT INTO foundry_load_resends (load_id, document_id, reason) VALUES ($1, $2, $3) ON CONFLICT DO UPDATE SET status='owed', requests=foundry_load_resends.requests+1, requested_at=clock_timestamp()`,
		},
		{
			`INSERT INTO connector_tables (id, reconciled_at) VALUES (?, ?) ON DUPLICATE KEY UPDATE reconciled_at=COALESCE(VALUES(reconciled_at), connector_tables.reconciled_at)`,
			`INSERT INTO connector_tables (id, reconciled_at) VALUES ($1, $2) ON CONFLICT DO UPDATE SET reconciled_at=COALESCE(EXCLUDED.reconciled_at, connector_tables.reconciled_at)`,
		},
		{
			`SELECT JSON_EXTRACT(g.input, '$.revise') IS NOT NULL`,
			`SELECT (g.input)#>'{revise}' IS NOT NULL`,
		},
		{
			`JSON_UNQUOTE(JSON_EXTRACT(event, '$.type'))=?`,
			`(event)#>>'{type}'=$1`,
		},
		{
			`UNHEX(SHA2(CAST(JSON_ARRAY(?, ?) AS CHAR), 256))`,
			`decode(md5(coalesce(($1)::text, '') || E'\x1f' || coalesce(($2)::text, '')), 'hex')`,
		},
		{
			`CONV(LEFT(SHA2(CONCAT('recheck', CHAR(31), d.id), 256), 8), 16, 10) < 214748365 AND id=?`,
			`(SELECT (get_byte(h, 0)::bigint << 24) + (get_byte(h, 1)::bigint << 16) + (get_byte(h, 2)::bigint << 8) + get_byte(h, 3)::bigint FROM (SELECT digest(convert_to((CONCAT('recheck', chr(31), d.id)), 'UTF8'), 'sha256') AS h) foundry_hash) < 214748365 AND id=$1`,
		},
		{
			`id CHAR(26) NOT NULL`,
			`id CHAR(26) NOT NULL`,
		},
		{
			`due_at <= NOW(6) ORDER BY due_at LIMIT ? FOR UPDATE SKIP LOCKED`,
			`due_at <= clock_timestamp() ORDER BY due_at LIMIT $1 FOR UPDATE SKIP LOCKED`,
		},
		{
			`NOW(6) + INTERVAL ? MICROSECOND`,
			`clock_timestamp() + ($1 * INTERVAL '1 microsecond')`,
		},
		{
			`UTC_TIMESTAMP(6) - INTERVAL 1 HOUR`,
			`clock_timestamp() - INTERVAL '1 hour'`,
		},
		{
			`change_cursor=IF(?, NULL, change_cursor)`,
			`change_cursor=CASE WHEN $1 THEN NULL ELSE change_cursor END`,
		},
		{
			`COALESCE(CAST(JSON_EXTRACT(counts, '$.applied') AS SIGNED), 0)`,
			`COALESCE(((counts)#>>'{applied}')::bigint, 0)`,
		},
		{
			`CAST(? AS JSON)`,
			`CAST($1 AS jsonb)`,
		},
		{
			`IFNULL(a, b)`,
			`COALESCE(a, b)`,
		},
		{
			"SELECT s.id FROM connectors c\nJOIN connector_syncs s FORCE INDEX (connector_syncs_history_idx) ON s.connector_id = c.id AND s.created_at < ?",
			"SELECT s.id FROM connectors c\nJOIN connector_syncs s ON s.connector_id = c.id AND s.created_at < $1",
		},
		{
			`SELECT ?, ?, ? FROM DUAL WHERE NOT EXISTS (SELECT 1 FROM connectors WHERE id=?)`,
			`SELECT $1, $2, $3 WHERE NOT EXISTS (SELECT 1 FROM connectors WHERE id=$4)`,
		},
		{
			"SELECT '?' AS q, ? AS n",
			"SELECT '?' AS q, $1 AS n",
		},
		{
			"SELECT `id` FROM t WHERE `id`=?",
			`SELECT "id" FROM t WHERE "id"=$1`,
		},
		{
			`DATE(NOW(6))`,
			`(clock_timestamp())::date`,
		},
		{
			`SELECT DATE_FORMAT(r.created_at, '%Y-%m-%d %H') AS hour, FLOOR(MINUTE(r.created_at) / 15) AS quarter FROM foundry_automation_runs r WHERE r.created_at>=? GROUP BY hour, quarter`,
			`SELECT to_char((r.created_at) AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24') AS hour, FLOOR(EXTRACT(MINUTE FROM (r.created_at) AT TIME ZONE 'UTC') / 15) AS quarter FROM foundry_automation_runs r WHERE r.created_at>=$1 GROUP BY hour, quarter`,
		},
		{
			`SELECT claimed_by <=> ? AND due_at > NOW(6)`,
			`SELECT (claimed_by) IS NOT DISTINCT FROM ($1) AND due_at > clock_timestamp()`,
		},
		{
			`NOT (applied_status <=> 'written')`,
			`NOT ((applied_status) IS NOT DISTINCT FROM ('written'))`,
		},
		{
			`JSON_REMOVE(input, '$.revise.edits')`,
			`(input #- '{revise,edits}')`,
		},
		{
			`JSON_REMOVE(finding, '$.signal.backing.examples', '$.signal.errors.examples')`,
			`((finding #- '{signal,backing,examples}') #- '{signal,errors,examples}')`,
		},
		{
			`DELETE FROM foundry_slack_intake WHERE created_at < NOW(6) - INTERVAL ? MICROSECOND ORDER BY created_at LIMIT ?`,
			`DELETE FROM foundry_slack_intake WHERE ctid IN (SELECT ctid FROM foundry_slack_intake WHERE created_at < clock_timestamp() - ($1 * INTERVAL '1 microsecond') ORDER BY created_at LIMIT $2)`,
		},
		{
			`DELETE FROM foundry_review_reads WHERE next_at < NOW(6) - INTERVAL 1 DAY LIMIT 1000`,
			`DELETE FROM foundry_review_reads WHERE ctid IN (SELECT ctid FROM foundry_review_reads WHERE next_at < clock_timestamp() - INTERVAL '1 day' LIMIT 1000)`,
		},
		{
			`DELETE FROM foundry_gateway_writes WHERE created_at < ? LIMIT ?`,
			`DELETE FROM foundry_gateway_writes WHERE ctid IN (SELECT ctid FROM foundry_gateway_writes WHERE created_at < $1 LIMIT $2)`,
		},
		{
			`UPDATE connectors c JOIN foundry_gateway_sources g ON g.connector_id = c.id SET c.next_sync_at = ? WHERE c.kind = ?`,
			`UPDATE connectors c SET next_sync_at = $1 FROM foundry_gateway_sources g WHERE (g.connector_id = c.id) AND (c.kind = $2)`,
		},
		{
			`UPDATE foundry_load_jobs j JOIN foundry_loads l ON l.id = j.load_id SET j.phase=?, l.ingest_violations=? WHERE j.id=?`,
			`WITH foundry_upd_j AS (UPDATE foundry_load_jobs j SET phase=$1 FROM foundry_loads l WHERE (l.id = j.load_id) AND (j.id=$3) RETURNING j.*) UPDATE foundry_loads l SET ingest_violations=$2 FROM foundry_upd_j WHERE (l.id = foundry_upd_j.load_id) AND (foundry_upd_j.id=$3)`,
		},
		{
			`DELETE l FROM foundry_load_decisions l LEFT JOIN foundry_review_decisions r ON r.ontology_id=? AND r.id=l.id WHERE l.load_id=? AND r.id IS NULL`,
			`DELETE FROM foundry_load_decisions l WHERE NOT EXISTS (SELECT 1 FROM foundry_review_decisions r WHERE r.ontology_id=$1 AND r.id=l.id) AND (l.load_id=$2)`,
		},
		{
			`DELETE l FROM foundry_review_decisions r JOIN foundry_load_decisions l ON l.load_id=? AND l.id=r.id WHERE r.ontology_id=?`,
			`DELETE FROM foundry_load_decisions l USING foundry_review_decisions r WHERE (l.load_id=$1 AND l.id=r.id) AND (r.ontology_id=$2)`,
		},
		{
			`DELETE t FROM foundry_load_decisions t WHERE t.load_id=? AND t.kind='release'`,
			`DELETE FROM foundry_load_decisions t WHERE (t.load_id=$1) AND (t.kind='release')`,
		},
	}
	for _, tc := range cases {
		got := Rewrite(tc.in)
		if got != tc.out {
			t.Errorf("\nin:  %s\ngot: %s\nwant:%s", tc.in, got, tc.out)
		}
	}
}

func TestInsertSpecAndTarget(t *testing.T) {
	q := Rewrite(`INSERT INTO spend (workspace_id, usd) VALUES (?, ?) ON DUPLICATE KEY UPDATE usd=usd+VALUES(usd)`)
	table, cols, ok := InsertSpec(q)
	if !ok || table != "spend" || strings.Join(cols, ",") != "workspace_id,usd" {
		t.Fatalf("spec %q %v %v", table, cols, ok)
	}
	got := WithConflictTarget(q, []string{"workspace_id"})
	if !strings.Contains(got, "ON CONFLICT (workspace_id) DO UPDATE SET usd=spend.usd+EXCLUDED.usd") {
		t.Fatal(got)
	}
}

func TestTranslateMySQLNumbers(t *testing.T) {
	dup := translate(&pgconn.PgError{Code: "23505", Message: `duplicate key value violates unique constraint "uq_users_email"`})
	var me *mysql.MySQLError
	if !errors.As(dup, &me) || me.Number != 1062 || !strings.Contains(me.Message, "uq_users_email") {
		t.Fatalf("duplicate: %v", dup)
	}
	dead := translate(&pgconn.PgError{Code: "40P01", Message: "deadlock detected"})
	me = nil
	if !errors.As(dead, &me) || me.Number != 1213 {
		t.Fatalf("deadlock: %v", dead)
	}
	if translate(nil) != nil {
		t.Fatal("nil")
	}
}

func TestIsPostgresDSN(t *testing.T) {
	if !IsPostgresDSN("postgres://127.0.0.1:5477/helix_foundry?sslmode=disable") {
		t.Fatal("postgres")
	}
	if !IsPostgresDSN("  PostgreSQL://localhost/helix_foundry") {
		t.Fatal("postgresql")
	}
	if IsPostgresDSN("helix@tcp(mysql:3306)/helix?parseTime=true") || IsPostgresDSN("  ") {
		t.Fatal("mysql or empty was accepted")
	}
}
