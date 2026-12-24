package main

import (
	"log"
	"net/http"
	"os"
	"time"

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
	var syncer web.Syncer
	if key := os.Getenv("KINISI_GARMIN_KEY"); key != "" {
		syncer = &garmin.Syncer{Client: garmin.NewClient(), Store: db, Key: key}
	}
	server := &http.Server{Addr: addr, Handler: web.Handler(db, syncer), ReadHeaderTimeout: 5 * time.Second}
	log.Printf("Kinisi listening at http://%s", addr)
	log.Fatal(server.ListenAndServe())
}
