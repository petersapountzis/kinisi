package wearable

import (
	"context"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"
)

const workoutPage = `{"dataPoints":[{"name":"abc","exercise":{"exerciseType":"RUNNING","interval":{"startTime":"2026-12-24T01:00:00Z","endTime":"2026-12-24T02:00:00Z","startUtcOffset":"-18000s"},"metricsSummary":{"distanceMillimeters":5000000,"averageHeartRateBeatsPerMinute":"145"}}}],"nextPageToken":"more"}`

func TestFitbitWorkouts(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer sample" {
			t.Error("authorization")
		}
		if r.URL.Query().Get("pageToken") == "more" {
			fmt.Fprint(w, `{"dataPoints":[]}`)
			return
		}
		fmt.Fprint(w, workoutPage)
	}))
	defer server.Close()
	var id int64
	for i := 0; i < 2; i++ {
		items, err := fetch(context.Background(), server.Client(), server.URL, "sample")
		if err != nil || len(items) != 1 {
			t.Fatal(items, err)
		}
		a := items[0]
		if a.StartLocal != "2026-12-23 20:00:00" || a.Type.Key != "running" || *a.Duration != 3600 || *a.Distance != 5000 || *a.AverageHR != 145 || a.ID>>51 != 1 || i > 0 && a.ID != id {
			t.Fatal(a)
		}
		id = a.ID
	}
}

func TestFailedPageDiscardsBatch(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.RawQuery != "" {
			http.Error(w, "sensitive", 401)
			return
		}
		fmt.Fprint(w, workoutPage)
	}))
	defer server.Close()
	items, err := fetch(context.Background(), server.Client(), server.URL, "sample")
	if err == nil || items != nil || err.Error() != "replace the access token and check workout permissions" {
		t.Fatal(items, err)
	}
}
