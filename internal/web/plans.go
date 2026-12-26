package web

import (
	"context"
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
	mux.HandleFunc("GET /api/routines", func(w http.ResponseWriter, r *http.Request) {
		items, err := store.Routines(r.Context())
		if err != nil {
			http.Error(w, "could not load routines", 500)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(items)
	})
	editorRoutes(mux, "plan", func(p *training.Plan) *int64 { return &p.ID }, (*training.Plan).Validate, store.SavePlan, store.DeletePlan)
	editorRoutes(mux, "routine", func(r *training.Routine) *int64 { return &r.ID }, (*training.Routine).Validate, store.SaveRoutine, store.DeleteRoutine)
}

func editorRoutes[T any](mux *http.ServeMux, name string, idOf func(*T) *int64, validate func(*T) error,
	persist func(context.Context, *T) error, remove func(context.Context, int64) error) {
	save := func(w http.ResponseWriter, r *http.Request) {
		var item T
		dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 131072))
		dec.DisallowUnknownFields()
		if err := dec.Decode(&item); err != nil {
			http.Error(w, "invalid "+name, 400)
			return
		}
		if err := dec.Decode(&struct{}{}); err != io.EOF {
			http.Error(w, "invalid "+name, 400)
			return
		}
		if r.Method == http.MethodPost {
			*idOf(&item) = 0
		} else {
			id, err := strconv.ParseInt(r.PathValue("id"), 10, 64)
			if err != nil || id < 1 {
				http.Error(w, "invalid id", 400)
				return
			}
			*idOf(&item) = id
		}
		if err := validate(&item); err != nil {
			http.Error(w, err.Error(), 400)
			return
		}
		if err := persist(r.Context(), &item); err != nil {
			if errors.Is(err, sql.ErrNoRows) {
				http.NotFound(w, r)
			} else {
				http.Error(w, "could not save "+name, 500)
			}
			return
		}
		w.Header().Set("Content-Type", "application/json")
		if r.Method == http.MethodPost {
			w.WriteHeader(http.StatusCreated)
		}
		_ = json.NewEncoder(w).Encode(item)
	}
	mux.HandleFunc("POST /api/"+name+"s", save)
	mux.HandleFunc("PUT /api/"+name+"s/{id}", save)
	mux.HandleFunc("DELETE /api/"+name+"s/{id}", func(w http.ResponseWriter, r *http.Request) {
		id, err := strconv.ParseInt(r.PathValue("id"), 10, 64)
		if err != nil || id < 1 {
			http.Error(w, "invalid id", 400)
			return
		}
		if err = remove(r.Context(), id); err != nil {
			if errors.Is(err, sql.ErrNoRows) {
				http.NotFound(w, r)
			} else {
				http.Error(w, "could not delete "+name, 500)
			}
			return
		}
		w.WriteHeader(http.StatusNoContent)
	})
}
