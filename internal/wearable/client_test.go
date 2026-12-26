package wearable

import (
	"context"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestWorkoutFeeds(t *testing.T) {
	for provider, body := range map[string]string{
		"Fitbit": `{"dataPoints":[{"name":"abc","exercise":{"exerciseType":"RUNNING","interval":{"startTime":"2026-12-24T01:00:00Z","endTime":"2026-12-24T02:00:00Z","startUtcOffset":"-18000s"},"metricsSummary":{"distanceMillimeters":5000000,"averageHeartRateBeatsPerMinute":"145"}}}],"nextPageToken":"more"}`,
		"WHOOP":  `{"records":[{"id":"abc","sport_name":"running","start":"2026-12-24T01:00:00Z","end":"2026-12-24T02:00:00Z","timezone_offset":"-05:00","score":{"distance_meter":5000,"average_heart_rate":145}}],"next_token":"more"}`,
	} {
		t.Run(provider, func(t *testing.T) {
			f := feeds[provider]
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if r.Header.Get("Authorization") != "Bearer sample" {
					t.Error("authorization")
				}
				if r.URL.Query().Get(f.cursor) == "more" {
					fmt.Fprint(w, `{"records":[],"dataPoints":[]}`)
					return
				}
				fmt.Fprint(w, body)
			}))
			defer server.Close()
			f.endpoint = server.URL
			var id int64
			for i := 0; i < 2; i++ {
				items, err := f.fetch(context.Background(), server.Client(), provider, "sample")
				if err != nil || len(items) != 1 {
					t.Fatal(items, err)
				}
				a := items[0]
				if a.StartLocal != "2026-12-23 20:00:00" || a.Type.Key != "running" || *a.Duration != 3600 || *a.Distance != 5000 || *a.AverageHR != 145 || a.ID>>51 != f.namespace || i > 0 && a.ID != id {
					t.Fatal(a)
				}
				id = a.ID
			}
		})
	}
}

func TestFailedPageDiscardsBatch(t *testing.T) {
	f := feeds["WHOOP"]
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.RawQuery != "" {
			http.Error(w, "sensitive", 401)
			return
		}
		fmt.Fprint(w, `{"records":[{"id":"abc","sport_name":"running","start":"2026-12-24T01:00:00Z","end":"2026-12-24T02:00:00Z","timezone_offset":"+00:00"}],"next_token":"more"}`)
	}))
	defer server.Close()
	f.endpoint = server.URL
	items, err := f.fetch(context.Background(), server.Client(), "WHOOP", "sample")
	if err == nil || items != nil || err.Error() != "replace the access token and check workout permissions" {
		t.Fatal(items, err)
	}
}
