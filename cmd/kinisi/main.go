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
	"github.com/petersapountzis/kinisi/internal/coachopenai"
	"github.com/petersapountzis/kinisi/internal/garmin"
	"github.com/petersapountzis/kinisi/internal/store"
	"github.com/petersapountzis/kinisi/internal/web"
)

func main() {
	cfg, err := readConfig(".env")
	if err != nil {
		log.Fatal(err)
	}
	addr := cfg.addr
	db, err := store.Open(cfg.dbPath)
	if err != nil {
		log.Fatal(err)
	}
	defer db.Close()
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	var syncer web.Syncer
	var workers sync.WaitGroup
	if key := cfg.garminKey; key != "" {
		worker := &garmin.Syncer{Client: garmin.NewClient(), Store: db, Key: key}
		syncer = worker
		workers.Add(1)
		go func() {
			defer workers.Done()
			// Development rebuilds restart this process. Avoid re-syncing on every save.
			if os.Getenv("KINISI_DEV_RELOAD") == "1" {
				if checkpoint, err := db.GarminSyncState(ctx); err == nil && !checkpoint.LastSuccess.IsZero() {
					if delay := time.Until(checkpoint.LastSuccess.Add(time.Hour)); delay > 0 && delay <= time.Hour {
						timer := time.NewTimer(delay)
						defer timer.Stop()
						select {
						case <-ctx.Done():
							return
						case <-timer.C:
						}
					}
				}
			}
			worker.Run(ctx, time.Hour, func(error) { log.Print("Garmin sync failed; will retry automatically") })
		}()
	}
	var adviser web.Suggester
	if key := cfg.openAIKey; key != "" {
		adviser = coach.NewClient(key, cfg.openAIModel)
	}
	mux := http.NewServeMux()
	var generator web.Generator
	if client, err := coachopenai.NewClient(); err == nil {
		generator = client
	}
	mux.Handle("/api/coach/proposals", web.ProposalHandler(os.Getenv("KINISI_COACH_TOKEN"), generator))
	mux.Handle("/", web.HandlerWithCoach(db, adviser, syncer))
	server := &http.Server{Addr: addr, Handler: mux, ReadHeaderTimeout: 5 * time.Second}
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
