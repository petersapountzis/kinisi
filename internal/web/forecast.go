package web

import (
	"context"
	"encoding/json"
	"net/http"
	"strings"
	"time"

	"github.com/petersapountzis/kinisi/internal/training"
)

func forecastRoutes(mux *http.ServeMux, store Storage) {
	mux.HandleFunc("GET /api/progression", func(w http.ResponseWriter, r *http.Request) {
		today, err := time.Parse(time.DateOnly, r.URL.Query().Get("from"))
		name := strings.TrimSpace(r.URL.Query().Get("exercise"))
		if err != nil || len(name) == 0 || len(name) > 100 {
			http.Error(w, "invalid exercise or date", http.StatusBadRequest)
			return
		}
		history, err := store.List(r.Context(), today.AddDate(0, 0, -84).Format(time.DateOnly), today.Format(time.DateOnly))
		if err != nil {
			http.Error(w, "could not load training history", http.StatusInternalServerError)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Cache-Control", "no-store")
		_ = json.NewEncoder(w).Encode(training.Recommend(name, history))
	})
	mux.HandleFunc("GET /api/forecast", func(w http.ResponseWriter, r *http.Request) {
		// Use the client's local calendar day even if the server is in another zone.
		today, err := time.Parse(time.DateOnly, r.URL.Query().Get("from"))
		if err != nil {
			http.Error(w, "invalid forecast start date", http.StatusBadRequest)
			return
		}
		history, blocked, err := forecastInputs(r.Context(), store, today)
		if err != nil {
			http.Error(w, "could not load forecast inputs", http.StatusInternalServerError)
			return
		}
		suggestions := training.Forecast(today, history, blocked)
		if suggestions == nil {
			suggestions = []training.Suggestion{}
		}
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Cache-Control", "no-store")
		_ = json.NewEncoder(w).Encode(suggestions)
	})
}

func forecastInputs(ctx context.Context, store Storage, today time.Time) ([]training.Workout, map[string]bool, error) {
	from := today.Format(time.DateOnly)
	to := today.AddDate(0, 0, 6).Format(time.DateOnly)
	workouts, err := store.List(ctx, today.AddDate(0, 0, -12*7).Format(time.DateOnly), to)
	if err != nil {
		return nil, nil, err
	}
	plans, err := store.Plans(ctx, from, to)
	if err != nil {
		return nil, nil, err
	}
	activities, err := store.Activities(ctx, from, to)
	if err != nil {
		return nil, nil, err
	}

	// Forecast uses future drafts for scheduling only.

	blocked := make(map[string]bool)
	for _, workout := range workouts {
		if workout.Date >= from {
			blocked[workout.Date] = true
		}
	}
	for _, plan := range plans {
		blocked[plan.Date] = true
	}
	for _, activity := range activities {
		kind := strings.ToLower(activity.Type.Key)
		if len(activity.StartLocal) >= 10 && (strings.Contains(kind, "strength") || kind == "fitness_equipment") {
			blocked[activity.StartLocal[:10]] = true
		}
	}
	return workouts, blocked, nil
}
