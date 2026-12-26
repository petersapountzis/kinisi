package mobile

import (
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"path/filepath"
	"strings"
	"testing"
)

type fakeTransport func(*http.Request) (*http.Response, error)

func (f fakeTransport) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func TestActivityRefresh(t *testing.T) {
	e, err := Open(filepath.Join(t.TempDir(), "test.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer e.Close()
	original := http.DefaultTransport
	defer func() { http.DefaultTransport = original }()
	started := make(chan struct{})
	http.DefaultTransport = fakeTransport(func(r *http.Request) (*http.Response, error) {
		close(started)
		<-r.Context().Done()
		return nil, r.Context().Err()
	})
	run := e.NewRefresh()
	done := make(chan string, 1)
	go func() { done <- run.Run("WHOOP", "secret") }()
	<-started
	if got := e.NewRefresh().Run("WHOOP", "secret"); got != "busy" {
		t.Fatal(got)
	}
	run.Cancel()
	if got := <-done; got != "cancelled" {
		t.Fatal(got)
	}
	run = e.NewRefresh()
	run.Cancel()
	if got := run.Run("WHOOP", "secret"); got != "cancelled" {
		t.Fatal(got)
	}
	for _, tc := range []struct {
		provider string
		status   int
		want     string
	}{
		{"Garmin", 401, "credentials"}, {"Fitbit", 403, "credentials"}, {"WHOOP", 0, "network"}, {"Garmin", 0, "network"}, {"WHOOP", 500, "failed"}, {"WHOOP", 200, "success"}, {"WHOOP", 200, "success"},
	} {
		http.DefaultTransport = fakeTransport(func(r *http.Request) (*http.Response, error) {
			if tc.status == 0 {
				return nil, errors.New("secret")
			}
			body := "secret"
			if tc.status == 200 {
				body = `{"records":[{"id":"abc","sport_name":"running","start":"2026-12-24T01:00:00Z","end":"2026-12-24T02:00:00Z","timezone_offset":"-05:00"}]}`
			}
			return &http.Response{StatusCode: tc.status, Body: io.NopCloser(strings.NewReader(body))}, nil
		})
		if got := e.NewRefresh().Run(tc.provider, "secret"); got != tc.want {
			t.Fatalf("%v: %s", tc, got)
		}
	}
	data, err := e.Request("GET", "/api/activities?from=2026-12-22&to=2026-12-26", "")
	var rows []json.RawMessage
	if err != nil || json.Unmarshal([]byte(data), &rows) != nil || len(rows) != 1 {
		t.Fatal(data, err)
	}
}
