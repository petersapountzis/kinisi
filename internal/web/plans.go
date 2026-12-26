package web

import (
	"database/sql"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strconv"
	"time"

	"github.com/petersapountzis/kinisi/internal/training"
)

func planRoutes(mux *http.ServeMux, store Storage) {
	mux.HandleFunc("GET /api/plans", func(w http.ResponseWriter, r *http.Request) {
		from, to := r.URL.Query().Get("from"), r.URL.Query().Get("to")
		if _, err := time.Parse("2006-01-02", from); err != nil {
			http.Error(w, "invalid start date", 400)
			return
		}
		if _, err := time.Parse("2006-01-02", to); err != nil || to < from {
			http.Error(w, "invalid end date", 400)
			return
		}
		plans, err := store.Plans(r.Context(), from, to)
		if err != nil {
			http.Error(w, "could not load plans", 500)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(plans)
	})
	save := func(w http.ResponseWriter, r *http.Request) {
		var plan training.Plan
		dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 131072))
		dec.DisallowUnknownFields()
		if err := dec.Decode(&plan); err != nil {
			http.Error(w, "invalid plan", 400)
			return
		}
		if err := dec.Decode(&struct{}{}); err != io.EOF {
			http.Error(w, "invalid plan", 400)
			return
		}
		if r.Method == http.MethodPost {
			plan.ID = 0
		} else {
			id, err := strconv.ParseInt(r.PathValue("id"), 10, 64)
			if err != nil || id < 1 {
				http.Error(w, "invalid id", 400)
				return
			}
			plan.ID = id
		}
		if err := plan.Validate(); err != nil {
			http.Error(w, err.Error(), 400)
			return
		}
		if err := store.SavePlan(r.Context(), &plan); err != nil {
			if errors.Is(err, sql.ErrNoRows) {
				http.NotFound(w, r)
			} else {
				http.Error(w, "could not save plan", 500)
			}
			return
		}
		w.Header().Set("Content-Type", "application/json")
		if r.Method == http.MethodPost {
			w.WriteHeader(http.StatusCreated)
		}
		_ = json.NewEncoder(w).Encode(plan)
	}
	mux.HandleFunc("POST /api/plans", save)
	mux.HandleFunc("PUT /api/plans/{id}", save)
	mux.HandleFunc("DELETE /api/plans/{id}", func(w http.ResponseWriter, r *http.Request) {
		id, err := strconv.ParseInt(r.PathValue("id"), 10, 64)
		if err != nil || id < 1 {
			http.Error(w, "invalid id", 400)
			return
		}
		if err = store.DeletePlan(r.Context(), id); err != nil {
			if errors.Is(err, sql.ErrNoRows) {
				http.NotFound(w, r)
			} else {
				http.Error(w, "could not delete plan", 500)
			}
			return
		}
		w.WriteHeader(http.StatusNoContent)
	})
}
