// Package db owns and migrates the SQLite schema.
package db

import (
	"context"
	"database/sql"
	"embed"
	"fmt"
	"io/fs"
	"strconv"
	"strings"
)

//go:embed migrations/*.sql
var migrations embed.FS

// Migrate applies ordered migrations atomically and preserves existing data.
func Migrate(ctx context.Context, conn *sql.DB) error {
	entries, err := fs.ReadDir(migrations, "migrations")
	if err != nil {
		return err
	}
	var version int
	if err = conn.QueryRowContext(ctx, "PRAGMA user_version").Scan(&version); err != nil {
		return err
	}
	for _, entry := range entries {
		name := entry.Name()
		prefix, _, ok := strings.Cut(name, "_")
		if !ok {
			return fmt.Errorf("invalid migration name %q", name)
		}
		number, err := strconv.Atoi(prefix)
		if err != nil || number < 1 {
			return fmt.Errorf("invalid migration version %q", name)
		}
		if number <= version {
			continue
		}
		if number != version+1 {
			return fmt.Errorf("missing migration after version %d", version)
		}
		script, err := migrations.ReadFile("migrations/" + name)
		if err != nil {
			return err
		}
		tx, err := conn.BeginTx(ctx, nil)
		if err != nil {
			return err
		}
		// Both variants of version 9 shipped during development. Preserve
		// explicit Done values on databases that already have the column.
		var alreadyApplied bool
		if number == 10 {
			err = tx.QueryRowContext(ctx, "SELECT EXISTS(SELECT 1 FROM pragma_table_info('sets') WHERE name = 'completed')").Scan(&alreadyApplied)
		}
		if err == nil && !alreadyApplied {
			_, err = tx.ExecContext(ctx, string(script))
		}
		if err == nil {
			_, err = tx.ExecContext(ctx, fmt.Sprintf("PRAGMA user_version = %d", number))
		}
		if err != nil {
			tx.Rollback()
			return fmt.Errorf("migration %s: %w", name, err)
		}
		if err = tx.Commit(); err != nil {
			return err
		}
		version = number
	}
	return nil
}
