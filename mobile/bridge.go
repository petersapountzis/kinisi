// Package mobile exposes Kinisi's local Go API to Swift via gomobile bind.
package mobile

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/petersapountzis/kinisi/internal/garmin"
	"github.com/petersapountzis/kinisi/internal/store"
	"github.com/petersapountzis/kinisi/internal/wearable"
	"github.com/petersapountzis/kinisi/internal/web"
)

// Engine owns one SQLite store. Swift keeps the Garmin key in Keychain.
type Engine struct {
	mu      sync.RWMutex
	syncing sync.Mutex
	db      *store.Store
	api     http.Handler
	path    string
	staged  string
}

var errClosed = errors.New("Kinisi database is closed")

// Open creates or migrates a database at an absolute path in the app sandbox.
func Open(path string) (*Engine, error) {
	if !filepath.IsAbs(path) {
		return nil, errors.New("expected an absolute database path")
	}
	uri := (&url.URL{Scheme: "file", Path: path}).String()
	db, err := store.Open(uri)
	if err != nil {
		return nil, err
	}
	// Keep per-device exclusions outside source control and database exports.
	data, readErr := os.ReadFile(path + ".excluded-runs.json")
	if readErr == nil {
		var runs map[int64]string
		if err = json.Unmarshal(data, &runs); err == nil {
			err = db.ExcludeRuns(context.Background(), runs)
		}
	} else if !errors.Is(readErr, os.ErrNotExist) {
		err = readErr
	}
	if err != nil {
		db.Close()
		return nil, fmt.Errorf("apply run exclusions: %w", err)
	}
	return &Engine{db: db, api: web.Handler(db), path: uri}, nil
}

// Request runs an API operation in-process. It never starts an HTTP listener.
// Successful operations return JSON or the empty string for no-content responses.
func (e *Engine) Request(method, path, body string) (string, error) {
	e.mu.RLock()
	defer e.mu.RUnlock()
	if e.db == nil {
		return "", errClosed
	}
	if !strings.HasPrefix(path, "/api/") {
		return "", errors.New("expected a local API path")
	}
	req, err := http.NewRequest(method, "http://kinisi.local"+path, strings.NewReader(body))
	if err != nil {
		return "", errors.New("invalid API request")
	}
	req.Header.Set("Content-Type", "application/json")
	response := httptest.NewRecorder()
	e.api.ServeHTTP(response, req)
	if response.Code < 200 || response.Code >= 300 {
		return "", fmt.Errorf("Kinisi (%d): %s", response.Code, strings.TrimSpace(response.Body.String()))
	}
	return response.Body.String(), nil
}

// Sync retrieves Garmin activities without blocking local reads during download.
func (e *Engine) Sync(key string) error {
	return e.SyncProvider("Garmin", key)
}

func (e *Engine) SyncProvider(provider, key string) error {
	return e.syncProvider(context.Background(), provider, key)
}

func (e *Engine) syncProvider(parent context.Context, provider, key string) error {
	ctx, cancel := context.WithTimeout(parent, 10*time.Minute)
	defer cancel()
	if err := ctx.Err(); err != nil {
		return err
	}
	e.mu.RLock()
	defer e.mu.RUnlock()
	if e.db == nil {
		return errClosed
	}
	if !e.syncing.TryLock() {
		return garmin.ErrSyncInProgress
	}
	defer e.syncing.Unlock()

	if provider != "Garmin" {
		activities, err := wearable.Fetch(ctx, provider, key)
		if err != nil {
			return err
		}
		return e.db.ImportActivities(ctx, activities)
	}
	syncer := garmin.Syncer{Client: garmin.NewClient(), Store: e.db, Key: key}
	_, err := syncer.Sync(ctx)
	return err
}

// Export writes a standalone snapshot, including any committed WAL data.
// The caller must provide a fresh destination path.
func (e *Engine) Export(path string) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.db == nil {
		return errClosed
	}
	return e.export(path)
}

func (e *Engine) export(path string) error {
	if !filepath.IsAbs(path) {
		return errors.New("expected an absolute export path")
	}
	conn, err := sql.Open("sqlite", e.path+"?mode=ro")
	if err != nil {
		return err
	}
	defer conn.Close()
	file, err := os.OpenFile(path, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if err != nil {
		return err
	}
	if err = file.Close(); err == nil {
		_, err = conn.Exec("VACUUM INTO ?", path)
	}
	if err != nil {
		_ = os.Remove(path)
	}
	return err
}

// Close waits for pending operations before releasing the database.
func (e *Engine) Close() error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.db == nil {
		return nil
	}
	e.discard()
	err := e.db.Close()
	e.db = nil
	e.api = nil
	return err
}
