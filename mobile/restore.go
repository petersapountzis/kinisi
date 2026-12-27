package mobile

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"io"
	"net/url"
	"os"
	"path/filepath"

	"github.com/petersapountzis/kinisi/internal/store"
	"github.com/petersapountzis/kinisi/internal/store/db"
)

func (e *Engine) discard() {
	if e.staged != "" {
		os.RemoveAll(filepath.Dir(e.staged))
		e.staged = ""
	}
}

func (e *Engine) CancelRestore() {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.discard()
}

// StageRestore only opens the private copy with SQLite. The picker can
// release security-scoped access as soon as this returns.
func (e *Engine) StageRestore(path string) (string, error) {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.discard()
	if e.db == nil {
		return "", errClosed
	}
	src, err := os.Open(path)
	if err != nil {
		return "", err
	}
	defer src.Close()
	dir, err := os.MkdirTemp("", "kinisi-restore-")
	if err != nil {
		return "", err
	}
	staged := filepath.Join(dir, "copy.db")
	defer func() {
		if e.staged == "" {
			os.RemoveAll(dir)
		}
	}()
	dst, err := os.Create(staged)
	if err != nil {
		return "", err
	}
	_, err = io.Copy(dst, src)
	closeErr := dst.Close()
	if err != nil {
		return "", err
	}
	if closeErr != nil {
		return "", closeErr
	}
	uri := (&url.URL{Scheme: "file", Path: staged}).String()
	preview, err := validateBackup(uri)
	if err != nil {
		return "", fmt.Errorf("Cannot restore this Kinisi backup: %w", err)
	}
	e.staged = staged
	return preview, nil
}

func validateBackup(uri string) (string, error) {
	candidate, err := sql.Open("sqlite", uri+"?mode=rw")
	if err != nil {
		return "", err
	}
	defer candidate.Close()
	candidate.SetMaxOpenConns(1)
	reference, err := sql.Open("sqlite", ":memory:")
	if err != nil {
		return "", err
	}
	defer reference.Close()
	ctx := context.Background()
	if err = db.Migrate(ctx, reference); err != nil {
		return "", err
	}
	var version, current int
	if err = reference.QueryRow("PRAGMA user_version").Scan(&current); err != nil {
		return "", err
	}
	if err = candidate.QueryRow("PRAGMA user_version").Scan(&version); err != nil {
		return "", err
	}
	if version > current {
		return "", errors.New("backup requires a newer Kinisi version")
	}
	if version < 1 {
		return "", errors.New("missing Kinisi schema version")
	}
	var unsafe bool
	if err = candidate.QueryRow("SELECT EXISTS(SELECT 1 FROM sqlite_schema WHERE type IN ('trigger','view') OR upper(sql) LIKE 'CREATE VIRTUAL%')").Scan(&unsafe); err != nil {
		return "", err
	}
	if unsafe {
		return "", errors.New("unexpected database objects")
	}
	if err = checkIntegrity(candidate); err != nil {
		return "", err
	}
	if err = db.Migrate(ctx, candidate); err != nil {
		return "", err
	}
	// Compare the migrated schema against a fresh install before copying rows.
	const schema = "SELECT group_concat(sql, char(10)) FROM (SELECT sql FROM sqlite_schema WHERE name NOT GLOB 'sqlite_*' ORDER BY type,name)"
	var want, got string
	if err = reference.QueryRow(schema).Scan(&want); err != nil {
		return "", err
	}
	if err = candidate.QueryRow(schema).Scan(&got); err != nil {
		return "", err
	}
	if got != want {
		return "", errors.New("unrecognized Kinisi schema")
	}
	if err = checkIntegrity(candidate); err != nil {
		return "", err
	}
	if err = store.ValidateBackupReads(ctx, candidate); err != nil {
		return "", err
	}
	var workouts, activities, plans, routines int
	err = candidate.QueryRow("SELECT (SELECT count(*) FROM workouts),(SELECT count(*) FROM garmin_activities),(SELECT count(*) FROM planned_sessions),(SELECT count(*) FROM routines)").Scan(&workouts, &activities, &plans, &routines)
	return fmt.Sprintf("Workouts: %d, activities: %d, plans: %d, routines: %d", workouts, activities, plans, routines), err
}

func checkIntegrity(conn *sql.DB) error {
	var status string
	if err := conn.QueryRow("PRAGMA integrity_check").Scan(&status); err != nil {
		return err
	}
	if status != "ok" {
		return errors.New("database integrity check failed")
	}
	var broken bool
	if err := conn.QueryRow("SELECT EXISTS(SELECT 1 FROM pragma_foreign_key_check)").Scan(&broken); err != nil {
		return err
	}
	if broken {
		return errors.New("broken database references")
	}
	return nil
}

// Restore excludes requests and sync from snapshot through commit. Only
// main is written, so SQLite handles rollback and WAL visibility normally.
func (e *Engine) Restore(recovery string) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.db == nil {
		return errClosed
	}
	if e.staged == "" {
		return errors.New("select a backup first")
	}
	defer e.discard()
	if err := e.export(recovery); err != nil {
		return fmt.Errorf("save recovery backup: %w", err)
	}
	conn, err := sql.Open("sqlite", e.path+"?mode=rw")
	if err != nil {
		return err
	}
	defer conn.Close()
	conn.SetMaxOpenConns(1)
	if _, err = conn.Exec("PRAGMA foreign_keys=ON"); err != nil {
		return err
	}
	uri := (&url.URL{Scheme: "file", Path: e.staged}).String()
	if _, err = conn.Exec("ATTACH DATABASE ? AS backup", uri+"?mode=ro"); err != nil {
		return err
	}
	tx, err := conn.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	tables := []string{"garmin_activities", "workouts", "sets", "automatic_strength_links", "planned_sessions", "food_entries", "garmin_sync_state", "routines"}
	for i := len(tables) - 1; i >= 0; i-- {
		if _, err = tx.Exec("DELETE FROM main." + tables[i]); err != nil {
			return err
		}
	}
	for _, table := range tables {
		if _, err = tx.Exec("INSERT INTO main." + table + " SELECT * FROM backup." + table); err != nil {
			return err
		}
	}
	// DELETE leaves the live AUTOINCREMENT counter in place. Preserve
	// IDs reserved by deleted routines in the snapshot as well.
	if _, err = tx.Exec(`DELETE FROM main.sqlite_sequence WHERE name='routines';
		INSERT INTO main.sqlite_sequence(name, seq)
		SELECT name, seq FROM backup.sqlite_sequence WHERE name='routines'`); err != nil {
		return err
	}
	return tx.Commit()
}
