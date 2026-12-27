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
	go func() { done <- run.Run("Fitbit", "secret") }()
	select {
	case <-started:
	case result := <-done:
		t.Fatal("refresh ended before transport started", result)
	}
	if got := e.NewRefresh().Run("Fitbit", "secret"); got != "busy" {
		t.Fatal(got)
	}
	run.Cancel()
	if got := <-done; got != "cancelled" {
		t.Fatal(got)
	}
	run = e.NewRefresh()
	run.Cancel()
	if got := run.Run("Fitbit", "secret"); got != "cancelled" {
		t.Fatal(got)
	}
	for _, tc := range []struct {
		provider string
		status   int
		want     string
	}{
		{"Garmin", 401, "credentials"}, {"Fitbit", 403, "credentials"}, {"Fitbit", 0, "network"}, {"Garmin", 0, "network"}, {"Fitbit", 500, "failed"}, {"Fitbit", 200, "success"}, {"Fitbit", 200, "success"},
	} {
		http.DefaultTransport = fakeTransport(func(r *http.Request) (*http.Response, error) {
			if tc.status == 0 {
				return nil, errors.New("secret")
			}
			body := "secret"
			if tc.status == 200 {
				body = `{"dataPoints":[{"name":"abc","exercise":{"exerciseType":"RUNNING","interval":{"startTime":"2026-12-24T01:00:00Z","endTime":"2026-12-24T02:00:00Z","startUtcOffset":"-18000s"},"metricsSummary":{"distanceMillimeters":5000000,"averageHeartRateBeatsPerMinute":"145"}}}]}`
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
