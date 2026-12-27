package web

import (
	"context"
	"database/sql"
	"embed"
	"encoding/json"
	"errors"
	"io"
	"io/fs"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"github.com/petersapountzis/kinisi/internal/catalog"
	"github.com/petersapountzis/kinisi/internal/garmin"
	"github.com/petersapountzis/kinisi/internal/store"
	"github.com/petersapountzis/kinisi/internal/training"
)

//go:embed static/*
var assets embed.FS

type Storage interface {
	Save(context.Context, *training.Workout) error
	List(context.Context, string, string) ([]training.Workout, error)
	Delete(context.Context, int64) error
	Activities(context.Context, string, string) ([]store.ImportedActivity, error)
	SetActivityNotes(context.Context, int64, string) error
	Routines(context.Context) ([]training.Routine, error)
	SaveRoutine(context.Context, *training.Routine) error
	DeleteRoutine(context.Context, int64) error
	Plans(context.Context, string, string) ([]training.Plan, error)
	SavePlan(context.Context, *training.Plan) error
	DeletePlan(context.Context, int64) error
	Food(context.Context, string, string) ([]training.FoodEntry, error)
	SaveFood(context.Context, *training.FoodEntry) error
	DeleteFood(context.Context, int64) error
}

type Syncer interface {
	Sync(context.Context) (int, error)
}

func Handler(store Storage, syncers ...Syncer) http.Handler {
	return HandlerWithCoach(store, nil, syncers...)
}

func HandlerWithCoach(store Storage, coach Suggester, syncers ...Syncer) http.Handler {
	mux := http.NewServeMux()
	coachRoutes(mux, store, coach)
	planRoutes(mux, store)
	forecastRoutes(mux, store)
	foodRoutes(mux, store)
	mux.HandleFunc("GET /api/exercises", func(w http.ResponseWriter, r *http.Request) {
		library, err := catalog.Load()
		if err != nil {
			http.Error(w, "exercise catalog unavailable", http.StatusInternalServerError)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(library)
	})
	mux.HandleFunc("GET /api/workouts", func(w http.ResponseWriter, r *http.Request) {
		from, to := r.URL.Query().Get("from"), r.URL.Query().Get("to")
		if _, err := time.Parse("2006-01-02", from); err != nil {
			http.Error(w, "invalid start date", 400)
			return
		}
		if _, err := time.Parse("2006-01-02", to); err != nil || to < from {
			http.Error(w, "invalid end date", 400)
			return
		}
		workouts, err := store.List(r.Context(), from, to)
		if err != nil {
			http.Error(w, "could not load workouts", 500)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(workouts)
	})
	save := func(w http.ResponseWriter, r *http.Request) {
		var workout training.Workout
		dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 131072))
		dec.DisallowUnknownFields()
		if err := dec.Decode(&workout); err != nil {
			http.Error(w, "invalid workout", 400)
			return
		}
		if err := dec.Decode(&struct{}{}); err != io.EOF {
			http.Error(w, "invalid workout", 400)
			return
		}
		if r.Method == http.MethodPost {
			workout.ID = 0
		} else {
			id, err := strconv.ParseInt(r.PathValue("id"), 10, 64)
			if err != nil || id < 1 {
				http.Error(w, "invalid id", 400)
				return
			}
			workout.ID = id
		}
		if err := workout.Validate(); err != nil {
			http.Error(w, err.Error(), 400)
			return
		}
		if err := store.Save(r.Context(), &workout); err != nil {
			if errors.Is(err, sql.ErrNoRows) {
				http.NotFound(w, r)
			} else {
				http.Error(w, "could not save workout", 500)
			}
			return
		}
		w.Header().Set("Content-Type", "application/json")
		if r.Method == http.MethodPost {
			w.WriteHeader(http.StatusCreated)
		}
		json.NewEncoder(w).Encode(workout)
	}
	mux.HandleFunc("POST /api/workouts", save)
	mux.HandleFunc("PUT /api/workouts/{id}", save)
	mux.HandleFunc("DELETE /api/workouts/{id}", func(w http.ResponseWriter, r *http.Request) {
		id, err := strconv.ParseInt(r.PathValue("id"), 10, 64)
		if err != nil || id < 1 {
			http.Error(w, "invalid id", 400)
			return
		}
		if err = store.Delete(r.Context(), id); err != nil {
			if errors.Is(err, sql.ErrNoRows) {
				http.NotFound(w, r)
			} else {
				http.Error(w, "could not delete workout", 500)
			}
			return
		}
		w.WriteHeader(http.StatusNoContent)
	})

	mux.HandleFunc("GET /api/activities", func(w http.ResponseWriter, r *http.Request) {
		from, to := r.URL.Query().Get("from"), r.URL.Query().Get("to")
		if _, err := time.Parse("2006-01-02", from); err != nil {
			http.Error(w, "invalid start date", 400)
			return
		}
		if _, err := time.Parse("2006-01-02", to); err != nil || to < from {
			http.Error(w, "invalid end date", 400)
			return
		}
		activities, err := store.Activities(r.Context(), from, to)
		if err != nil {
			http.Error(w, "could not load activities", 500)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(activities)
	})
	mux.HandleFunc("PUT /api/activities/{id}/notes", func(w http.ResponseWriter, r *http.Request) {
		id, err := strconv.ParseInt(r.PathValue("id"), 10, 64)
		if err != nil || id < 1 {
			http.Error(w, "invalid id", 400)
			return
		}
		var input struct {
			Notes string `json:"notes"`
		}
		dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 16384))
		dec.DisallowUnknownFields()
		if err = dec.Decode(&input); err != nil {
			http.Error(w, "invalid notes", 400)
			return
		}
		if err = dec.Decode(&struct{}{}); err != io.EOF {
			http.Error(w, "invalid notes", 400)
			return
		}
		if len(input.Notes) > 10000 {
			http.Error(w, "notes are too long", 400)
			return
		}
		if err = store.SetActivityNotes(r.Context(), id, input.Notes); err != nil {
			if errors.Is(err, sql.ErrNoRows) {
				http.NotFound(w, r)
			} else {
				http.Error(w, "could not save notes", 500)
			}
			return
		}
		w.WriteHeader(http.StatusNoContent)
	})
	mux.HandleFunc("GET /api/garmin/status", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		result := struct {
			Configured bool               `json:"configured"`
			Status     *garmin.SyncStatus `json:"status,omitempty"`
		}{Configured: len(syncers) > 0 && syncers[0] != nil}
		if result.Configured {
			if provider, ok := syncers[0].(interface{ Status() garmin.SyncStatus }); ok {
				state := provider.Status()
				result.Status = &state
			}
		}
		_ = json.NewEncoder(w).Encode(result)
	})
	mux.HandleFunc("POST /api/garmin/sync", func(w http.ResponseWriter, r *http.Request) {
		if len(syncers) == 0 || syncers[0] == nil {
			http.Error(w, "Garmin is not configured", http.StatusServiceUnavailable)
			return
		}
		n, err := syncers[0].Sync(r.Context())
		if err != nil {
			if errors.Is(err, garmin.ErrSyncInProgress) {
				http.Error(w, "Garmin sync is already running", http.StatusConflict)
				return
			}
			http.Error(w, "Garmin sync failed; check the key and try again", http.StatusBadGateway)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(map[string]int{"imported": n})
	})
	static, err := fs.Sub(assets, "static")
	if err != nil {
		panic(err)
	}
	mux.Handle("/", http.FileServer(http.FS(static)))
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("X-Content-Type-Options", "nosniff")
		if r.Method != http.MethodGet && r.Method != http.MethodHead && r.Method != http.MethodOptions {
			if origin := r.Header.Get("Origin"); origin != "" {
				u, err := url.Parse(origin)
				if err != nil || u.Host != r.Host || (u.Scheme != "http" && u.Scheme != "https") {
					http.Error(w, "origin not allowed", http.StatusForbidden)
					return
				}
			}
		}
		if strings.HasPrefix(r.URL.Path, "/api/") {
			w.Header().Set("Cache-Control", "no-store")
		}
		mux.ServeHTTP(w, r)
	})
}
