package garmin

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestPersonalAPI(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case tokenPath:
			if r.Method != "POST" || r.Header.Get("Authorization") != "ApiKey secret" {
				t.Errorf("unexpected token request")
			}
			fmt.Fprint(w, "access-token")
		case activitiesPath:
			if r.Header.Get("Authorization") != "Bearer access-token" || r.URL.Query().Get("start") != "0" || r.URL.Query().Get("limit") != "20" || r.URL.Query().Get("startDate") != "2026-12-01" || r.URL.Query().Get("endDate") != "2026-12-31" {
				t.Errorf("unexpected activities request")
			}
			fmt.Fprint(w, `[{"activityId":123,"activityName":"Run","activityType":{"typeKey":"running"},"distance":5000,"duration":1800,"averageHR":150,"elevationGain":25}]`)
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()
	c := &Client{http: server.Client(), base: server.URL}
	token, err := c.Token(context.Background(), "secret")
	if err != nil {
		t.Fatal(err)
	}
	activities, err := c.Activities(context.Background(), token, 0, 20, "2026-12-01", "2026-12-31")
	if err != nil || len(activities) != 1 || activities[0].ID != 123 || *activities[0].Distance != 5000 || *activities[0].ElevationGain != 25 {
		t.Fatalf("activities: %+v %v", activities, err)
	}
}
func TestAPIErrorDoesNotLeakBody(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { http.Error(w, "sensitive key or data", 429) }))
	defer server.Close()
	c := &Client{http: server.Client(), base: server.URL}
	_, err := c.Token(context.Background(), "secret")
	var apiErr *APIError
	if !errors.As(err, &apiErr) || apiErr.Status != 429 || err.Error() != "garmin API returned HTTP 429" {
		t.Fatalf("unexpected error: %v", err)
	}
}
