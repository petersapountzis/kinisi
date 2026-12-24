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
	"strconv"
	"strings"
	"time"

	"github.com/petersapountzis/kinisi/internal/training"
)

//go:embed static/*
var assets embed.FS

type Storage interface {
	Save(context.Context, *training.Workout) error
	List(context.Context, string, string) ([]training.Workout, error)
	Delete(context.Context, int64) error
}

func Handler(store Storage) http.Handler {
	mux := http.NewServeMux()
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
		dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 65536))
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
	static, err := fs.Sub(assets, "static")
	if err != nil {
		panic(err)
	}
	mux.Handle("/", http.FileServer(http.FS(static)))
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("X-Content-Type-Options", "nosniff")
		if strings.HasPrefix(r.URL.Path, "/api/") {
			w.Header().Set("Cache-Control", "no-store")
		}
		mux.ServeHTTP(w, r)
	})
}
