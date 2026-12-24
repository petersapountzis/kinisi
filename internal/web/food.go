package web

import (
	"database/sql"
	"encoding/json"
	"errors"
	"github.com/petersapountzis/kinisi/internal/training"
	"io"
	"net/http"
	"strconv"
	"time"
)

func foodRoutes(mux *http.ServeMux, store Storage) {
	mux.HandleFunc("GET /api/food", func(w http.ResponseWriter, r *http.Request) {
		from, to := r.URL.Query().Get("from"), r.URL.Query().Get("to")
		if _, err := time.Parse("2006-01-02", from); err != nil {
			http.Error(w, "invalid start date", 400)
			return
		}
		if _, err := time.Parse("2006-01-02", to); err != nil || to < from {
			http.Error(w, "invalid end date", 400)
			return
		}
		items, err := store.Food(r.Context(), from, to)
		if err != nil {
			http.Error(w, "could not load food notes", 500)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(items)
	})
	save := func(w http.ResponseWriter, r *http.Request) {
		var entry training.FoodEntry
		dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 8192))
		dec.DisallowUnknownFields()
		if err := dec.Decode(&entry); err != nil {
			http.Error(w, "invalid food entry", 400)
			return
		}
		if err := dec.Decode(&struct{}{}); err != io.EOF {
			http.Error(w, "invalid food entry", 400)
			return
		}
		if r.Method == http.MethodPost {
			entry.ID = 0
		} else {
			id, err := strconv.ParseInt(r.PathValue("id"), 10, 64)
			if err != nil || id < 1 {
				http.Error(w, "invalid id", 400)
				return
			}
			entry.ID = id
		}
		if err := entry.Validate(); err != nil {
			http.Error(w, err.Error(), 400)
			return
		}
		if err := store.SaveFood(r.Context(), &entry); err != nil {
			if errors.Is(err, sql.ErrNoRows) {
				http.NotFound(w, r)
			} else {
				http.Error(w, "could not save food entry", 500)
			}
			return
		}
		w.Header().Set("Content-Type", "application/json")
		if r.Method == http.MethodPost {
			w.WriteHeader(http.StatusCreated)
		}
		_ = json.NewEncoder(w).Encode(entry)
	}
	mux.HandleFunc("POST /api/food", save)
	mux.HandleFunc("PUT /api/food/{id}", save)
	mux.HandleFunc("DELETE /api/food/{id}", func(w http.ResponseWriter, r *http.Request) {
		id, err := strconv.ParseInt(r.PathValue("id"), 10, 64)
		if err != nil || id < 1 {
			http.Error(w, "invalid id", 400)
			return
		}
		if err = store.DeleteFood(r.Context(), id); err != nil {
			if errors.Is(err, sql.ErrNoRows) {
				http.NotFound(w, r)
			} else {
				http.Error(w, "could not delete food entry", 500)
			}
			return
		}
		w.WriteHeader(http.StatusNoContent)
	})
}
