package pgdialect

import (
	"context"
	"database/sql"
	"database/sql/driver"
	"errors"
	"fmt"
	"strings"
	"sync"
	"time"

	"github.com/go-sql-driver/mysql"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/stdlib"
)

// Open opens dsn with the rewriting driver and waits until Postgres answers.
// It creates pgcrypto when the role can, so SHA2 rewrites have digest.
func Open(ctx context.Context, dsn string) (*sql.DB, error) {
	cfg, err := pgx.ParseConfig(dsn)
	if err != nil {
		return nil, fmt.Errorf("parse db.dsn: %w", err)
	}
	db := sql.OpenDB(&connector{inner: stdlib.GetConnector(*cfg), cache: &indexCache{}})
	db.SetMaxOpenConns(25)
	db.SetMaxIdleConns(5)
	db.SetConnMaxLifetime(30 * time.Minute)
	for attempt := 1; ; attempt++ {
		pingCtx, cancel := context.WithTimeout(ctx, 10*time.Second)
		err = db.PingContext(pingCtx)
		cancel()
		if err == nil || attempt == 30 || ctx.Err() != nil {
			break
		}
		time.Sleep(time.Second)
	}
	if err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("ping postgres: %w", err)
	}
	if _, err := db.ExecContext(ctx, `CREATE EXTENSION IF NOT EXISTS pgcrypto`); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("pgcrypto: %w", err)
	}
	return db, nil
}

// translate makes the MySQL error numbers the store already checks.
// 23505 is a duplicate key (1062). 40P01 and 40001 are a deadlock (1213).
func translate(err error) error {
	if err == nil {
		return nil
	}
	var pg *pgconn.PgError
	if !errors.As(err, &pg) {
		return err
	}
	switch pg.Code {
	case "23505":
		return &mysql.MySQLError{Number: 1062, Message: pg.Message}
	case "40P01", "40001":
		return &mysql.MySQLError{Number: 1213, Message: pg.Message}
	default:
		return err
	}
}

type indexCache struct {
	mu sync.Mutex
	m  map[string][]uniqueIndex
}

type uniqueIndex struct {
	primary bool
	cols    []string
}

type connector struct {
	inner driver.Connector
	cache *indexCache
}

func (c *connector) Connect(ctx context.Context) (driver.Conn, error) {
	inner, err := c.inner.Connect(ctx)
	if err != nil {
		return nil, err
	}
	return &conn{inner: inner, cache: c.cache}, nil
}

func (c *connector) Driver() driver.Driver { return c.inner.Driver() }

// The wrapper type-asserts every pgx connection to pgExec. Fail the build
// if a pgx upgrade drops one of these methods.
var _ pgExec = (*stdlib.Conn)(nil)

type pgExec interface {
	driver.ExecerContext
	driver.QueryerContext
	driver.ConnPrepareContext
	driver.ConnBeginTx
	driver.Pinger
	driver.SessionResetter
	driver.NamedValueChecker
	Conn() *pgx.Conn
}

type conn struct {
	inner driver.Conn
	cache *indexCache
}

func (c *conn) pg() (pgExec, error) {
	pg, ok := c.inner.(pgExec)
	if !ok {
		return nil, fmt.Errorf("pgdialect: connection does not expose pgx")
	}
	return pg, nil
}

func (c *conn) Prepare(query string) (driver.Stmt, error) {
	return c.PrepareContext(context.Background(), query)
}

func (c *conn) PrepareContext(ctx context.Context, query string) (driver.Stmt, error) {
	pg, err := c.pg()
	if err != nil {
		return nil, err
	}
	q, err := c.adapt(ctx, query)
	if err != nil {
		return nil, err
	}
	stmt, err := pg.PrepareContext(ctx, q)
	return stmt, translate(err)
}

func (c *conn) Close() error { return c.inner.Close() }

func (c *conn) Begin() (driver.Tx, error) { return c.BeginTx(context.Background(), driver.TxOptions{}) }

func (c *conn) BeginTx(ctx context.Context, opts driver.TxOptions) (driver.Tx, error) {
	pg, err := c.pg()
	if err != nil {
		return nil, err
	}
	tx, err := pg.BeginTx(ctx, opts)
	return tx, translate(err)
}

func (c *conn) ExecContext(ctx context.Context, query string, args []driver.NamedValue) (driver.Result, error) {
	pg, err := c.pg()
	if err != nil {
		return nil, err
	}
	q, err := c.adapt(ctx, query)
	if err != nil {
		return nil, err
	}
	res, err := pg.ExecContext(ctx, q, args)
	return res, translate(err)
}

func (c *conn) QueryContext(ctx context.Context, query string, args []driver.NamedValue) (driver.Rows, error) {
	pg, err := c.pg()
	if err != nil {
		return nil, err
	}
	q, err := c.adapt(ctx, query)
	if err != nil {
		return nil, err
	}
	rows, err := pg.QueryContext(ctx, q, args)
	if err != nil {
		return nil, translate(err)
	}
	return rows, nil
}

func (c *conn) Ping(ctx context.Context) error {
	pg, err := c.pg()
	if err != nil {
		return err
	}
	return pg.Ping(ctx)
}

func (c *conn) CheckNamedValue(v *driver.NamedValue) error {
	pg, err := c.pg()
	if err != nil {
		return err
	}
	return pg.CheckNamedValue(v)
}

func (c *conn) ResetSession(ctx context.Context) error {
	pg, err := c.pg()
	if err != nil {
		return err
	}
	return pg.ResetSession(ctx)
}

func (c *conn) adapt(ctx context.Context, query string) (string, error) {
	q := Rewrite(query)
	if !strings.Contains(q, "ON CONFLICT DO UPDATE") {
		return q, nil
	}
	table, cols, ok := InsertSpec(q)
	if !ok {
		return q, nil
	}
	target, err := c.conflictColumns(ctx, table, cols)
	if err != nil || len(target) == 0 {
		return q, err
	}
	return WithConflictTarget(q, target), nil
}

func (c *conn) conflictColumns(ctx context.Context, table string, insertCols []string) ([]string, error) {
	indexes, err := c.indexes(ctx, table)
	if err != nil {
		return nil, err
	}
	have := map[string]bool{}
	for _, col := range insertCols {
		have[strings.ToLower(col)] = true
	}
	var primary, longest []string
	covered := 0
	for _, idx := range indexes {
		if !covers(have, idx.cols) {
			continue
		}
		if idx.primary {
			primary = idx.cols
		}
		if len(idx.cols) > covered {
			longest = idx.cols
			covered = len(idx.cols)
		}
	}
	if len(primary) > 0 {
		return primary, nil
	}
	return longest, nil
}

func covers(have map[string]bool, cols []string) bool {
	if len(cols) == 0 {
		return false
	}
	for _, col := range cols {
		if !have[strings.ToLower(col)] {
			return false
		}
	}
	return true
}

func (c *conn) indexes(ctx context.Context, table string) ([]uniqueIndex, error) {
	c.cache.mu.Lock()
	if got, ok := c.cache.m[table]; ok {
		c.cache.mu.Unlock()
		return got, nil
	}
	c.cache.mu.Unlock()

	pg, err := c.pg()
	if err != nil {
		return nil, err
	}
	rows, err := pg.Conn().Query(ctx, `SELECT idx.indisprimary, idx.indexrelid::text, att.attname
FROM pg_index idx
JOIN pg_class tbl ON tbl.oid = idx.indrelid
JOIN pg_namespace ns ON ns.oid = tbl.relnamespace
JOIN LATERAL unnest(idx.indkey) WITH ORDINALITY AS u(attnum, ord) ON u.attnum > 0
JOIN pg_attribute att ON att.attrelid = tbl.oid AND att.attnum = u.attnum
WHERE ns.nspname = 'public' AND tbl.relname = $1 AND idx.indisunique
ORDER BY idx.indexrelid, u.ord`, table)
	if err != nil {
		return nil, translate(err)
	}
	defer rows.Close()
	byID := map[string]*uniqueIndex{}
	var order []string
	for rows.Next() {
		var primary bool
		var id, col string
		if err := rows.Scan(&primary, &id, &col); err != nil {
			return nil, err
		}
		idx := byID[id]
		if idx == nil {
			idx = &uniqueIndex{primary: primary}
			byID[id] = idx
			order = append(order, id)
		}
		idx.cols = append(idx.cols, col)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	out := make([]uniqueIndex, 0, len(order))
	for _, id := range order {
		out = append(out, *byID[id])
	}
	c.cache.mu.Lock()
	if c.cache.m == nil {
		c.cache.m = map[string][]uniqueIndex{}
	}
	c.cache.m[table] = out
	c.cache.mu.Unlock()
	return out, nil
}
