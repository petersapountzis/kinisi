//go:build browser

package web

import (
	"net/http/httptest"
	"os/exec"
	"path/filepath"
	"testing"

	"github.com/petersapountzis/kinisi/internal/store"
)

// Requires Google Chrome and npm ci --prefix frontend.
// Run with go test -count=1 -tags browser ./internal/web -run TestWorkoutBrowser.
func TestWorkoutBrowser(t *testing.T) {
	db, err := store.Open(filepath.Join(t.TempDir(), "workout.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	server := httptest.NewServer(Handler(db))
	defer server.Close()
	cmd := exec.Command("node", "../../frontend/tests/workout.mjs", server.URL)
	if output, err := cmd.CombinedOutput(); err != nil {
		t.Fatalf("%v\n%s", err, output)
	}
}
