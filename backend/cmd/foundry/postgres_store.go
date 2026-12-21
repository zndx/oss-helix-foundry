package main

import (
	"fmt"
	"strings"
)

// refusePostgresDSN reports that dsn is a Postgres URL the app store will not
// open. Hosted Helix applies store/migrations in one goose version table with
// its own MySQL migrations, and a shipped migration is not rewritten. mysqlDB
// speaks that dialect (ON DUPLICATE KEY UPDATE, NOW(6), JSON_EXTRACT, and
// ClientFoundRows). A Postgres database on Signals :5455 can hold a later
// store. It is not this one, and these migrations are not applied to it.
func refusePostgresDSN(dsn string) error {
	s := strings.ToLower(strings.TrimSpace(dsn))
	if strings.HasPrefix(s, "postgres://") || strings.HasPrefix(s, "postgresql://") {
		return fmt.Errorf("db.dsn is a Postgres URL; the app store opens MySQL only (hosted shares store/migrations and mysqlDB)")
	}
	return nil
}
