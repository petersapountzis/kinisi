package web

import (
	"github.com/petersapountzis/kinisi/internal/store"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
)

func TestPlanAPI(t *testing.T) {
	db, err := store.Open(filepath.Join(t.TempDir(), "data.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	handler := Handler(db)
	cases := []struct {
		method, url, body string
		want              int
		contains          string
	}{
		{"POST", "/api/plans", `{"date":"2026-12-23","title":"Run","kind":"run","status":"planned","notes":"Easy"}`, 201, `"id":1`},
		{"PUT", "/api/plans/1", `{"date":"2026-12-24","title":"Run","kind":"run","status":"completed","notes":"Easy"}`, 200, `"status":"completed"`},
		{"GET", "/api/plans?from=2026-12-24&to=2026-12-24", "", 200, `"title":"Run"`},
		{"POST", "/api/plans", `{"date":"2026-12-23","title":"Run","kind":"run","status":"invalid","notes":""}`, 400, "valid status"},
		{"DELETE", "/api/plans/1", "", 204, ""}, {"DELETE", "/api/plans/1", "", 404, ""},
	}
	for _, c := range cases {
		req := httptest.NewRequest(c.method, c.url, strings.NewReader(c.body))
		res := httptest.NewRecorder()
		handler.ServeHTTP(res, req)
		if res.Code != c.want || !strings.Contains(res.Body.String(), c.contains) {
			t.Fatalf("%s %s: got %d %s", c.method, c.url, res.Code, res.Body.String())
		}
	}
}
