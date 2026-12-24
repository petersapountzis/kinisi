package web

import (
	"github.com/petersapountzis/kinisi/internal/store"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
)

func TestFoodAPI(t *testing.T) {
	db, err := store.Open(filepath.Join(t.TempDir(), "data.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	h := Handler(db)
	cases := []struct {
		method, url, body string
		want              int
		contains          string
	}{{"POST", "/api/food", `{"date":"2026-12-23","description":"Eggs","protein_g":null}`, 201, `"protein_g":null`}, {"PUT", "/api/food/1", `{"date":"2026-12-23","description":"Eggs","protein_g":18}`, 200, `"protein_g":18`}, {"GET", "/api/food?from=2026-12-23&to=2026-12-23", "", 200, `"description":"Eggs"`}, {"POST", "/api/food", `{"date":"2026-12-23","description":"Eggs","protein_g":-1}`, 400, "valid protein"}, {"DELETE", "/api/food/1", "", 204, ""}}
	for _, c := range cases {
		r := httptest.NewRequest(c.method, c.url, strings.NewReader(c.body))
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		if w.Code != c.want || !strings.Contains(w.Body.String(), c.contains) {
			t.Fatalf("%s %s: %d %s", c.method, c.url, w.Code, w.Body.String())
		}
	}
}
