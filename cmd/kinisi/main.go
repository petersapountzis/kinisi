package main

import (
	"context"
	"errors"
	"log"
	"net/http"
	"os"
	"os/signal"
	"sync"
	"syscall"
	"time"

	"github.com/petersapountzis/kinisi/internal/coach"
	"github.com/petersapountzis/kinisi/internal/garmin"
	"github.com/petersapountzis/kinisi/internal/store"
	"github.com/petersapountzis/kinisi/internal/web"
)

func main() {
	addr := os.Getenv("KINISI_ADDR")
	if addr == "" {
		addr = "127.0.0.1:8080"
	}
	dbPath := os.Getenv("KINISI_DB")
	if dbPath == "" {
		dbPath = "kinisi.db"
	}
	db, err := store.Open(dbPath)
	if err != nil {
		log.Fatal(err)
	}
	defer db.Close()
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	var syncer web.Syncer
	var workers sync.WaitGroup
	if key := os.Getenv("KINISI_GARMIN_KEY"); key != "" {
		worker := &garmin.Syncer{Client: garmin.NewClient(), Store: db, Key: key}
		syncer = worker
		workers.Add(1)
		go func() {
			defer workers.Done()
			worker.Run(ctx, time.Hour, func(error) { log.Print("Garmin sync failed; will retry automatically") })
		}()
	}
	var adviser web.Suggester
	if key := os.Getenv("OPENAI_API_KEY"); key != "" {
		adviser = coach.NewClient(key, os.Getenv("KINISI_OPENAI_MODEL"))
	}
	server := &http.Server{Addr: addr, Handler: web.HandlerWithCoach(db, adviser, syncer), ReadHeaderTimeout: 5 * time.Second}
	go func() {
		<-ctx.Done()
		shutdownCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_ = server.Shutdown(shutdownCtx)
	}()
	log.Printf("Kinisi listening at http://%s", addr)
	err = server.ListenAndServe()
	stop()
	workers.Wait()
	if err != nil && !errors.Is(err, http.ErrServerClosed) {
		log.Print(err)
	}
}
