package web

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"strings"
	"time"

	"github.com/petersapountzis/kinisi/internal/training"
)

type Suggester interface {
	Suggest(context.Context, string, string) (string, error)
}

func coachRoutes(mux *http.ServeMux, db Storage, client Suggester) {
	mux.HandleFunc("GET /api/coach/status", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]bool{"configured": client != nil})
	})
	mux.HandleFunc("GET /api/coach/context", func(w http.ResponseWriter, r *http.Request) {
		day, err := time.Parse("2006-01-02", r.URL.Query().Get("date"))
		if err != nil {
			http.Error(w, "invalid date", 400)
			return
		}
		from := day.AddDate(0, 0, -13).Format("2006-01-02")
		today := day.Format("2006-01-02")
		end := day.AddDate(0, 0, 7).Format("2006-01-02")
		lifts, err := db.List(r.Context(), from, today)
		if err != nil {
			http.Error(w, "could not prepare context", 500)
			return
		}
		activities, err := db.Activities(r.Context(), from, today)
		if err != nil {
			http.Error(w, "could not prepare context", 500)
			return
		}
		plans, err := db.Plans(r.Context(), today, end)
		if err != nil {
			http.Error(w, "could not prepare context", 500)
			return
		}
		// Build an explicit allowlist: no food, Garmin IDs, routes, or notes are included.
		type lift struct {
			Date  string `json:"date"`
			Title string `json:"title"`
			Sets  any    `json:"sets"`
		}
		liftData := make([]lift, 0, len(lifts))
		for _, v := range lifts {
			completed := make([]training.Set, 0, len(v.Sets))
			for _, set := range v.Sets {
				if set.Completed != nil && *set.Completed && set.Reps != nil && set.Weight != nil {
					completed = append(completed, set)
				}
			}
			if len(completed) > 0 {
				liftData = append(liftData, lift{v.Date, v.Title, completed})
			}
		}
		type activity struct {
			Date       string   `json:"date"`
			Type       string   `json:"type"`
			DistanceM  *float64 `json:"distance_m,omitempty"`
			DurationS  *float64 `json:"duration_s,omitempty"`
			AverageHR  *float64 `json:"average_hr_bpm,omitempty"`
			ElevationM *float64 `json:"elevation_gain_m,omitempty"`
		}
		activityData := make([]activity, 0, len(activities))
		for _, v := range activities {
			activityData = append(activityData, activity{v.StartLocal, v.Type.Key, v.Distance, v.Duration, v.AverageHR, v.ElevationGain})
		}
		type plan struct {
			Date   string `json:"date"`
			Title  string `json:"title"`
			Kind   string `json:"kind"`
			Status string `json:"status"`
		}
		planData := make([]plan, 0, len(plans))
		for _, v := range plans {
			planData = append(planData, plan{v.Date, v.Title, v.Kind, v.Status})
		}
		data := struct {
			From            string     `json:"recent_from"`
			Through         string     `json:"recent_through"`
			UpcomingThrough string     `json:"upcoming_through"`
			Lifts           []lift     `json:"lifts"`
			Activities      []activity `json:"activities"`
			Plans           []plan     `json:"plans"`
		}{from, today, end, liftData, activityData, planData}
		body, err := json.MarshalIndent(data, "", "  ")
		if err != nil || len(body) > 24000 {
			http.Error(w, "training history is too large to prepare; shorten it manually", 400)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]string{"context": string(body)})
	})
	mux.HandleFunc("POST /api/coach/suggest", func(w http.ResponseWriter, r *http.Request) {
		if client == nil {
			http.Error(w, "OpenAI is not configured", 503)
			return
		}
		var input struct {
			Question  string `json:"question"`
			Context   string `json:"context"`
			Confirmed bool   `json:"confirmed"`
		}
		dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 32000))
		dec.DisallowUnknownFields()
		if err := dec.Decode(&input); err != nil {
			http.Error(w, "invalid suggestion request", 400)
			return
		}
		if err := dec.Decode(&struct{}{}); err != io.EOF {
			http.Error(w, "invalid suggestion request", 400)
			return
		}
		if !input.Confirmed || strings.TrimSpace(input.Question) == "" || len(input.Question) > 2000 || len(input.Context) > 24000 {
			http.Error(w, "review the request and confirm before sending", 400)
			return
		}
		answer, err := client.Suggest(r.Context(), input.Question, input.Context)
		if err != nil {
			http.Error(w, "Could not get a suggestion. Check your OpenAI configuration and try again.", 502)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]string{"suggestion": answer})
	})
}
