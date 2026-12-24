package main

import (
	"log"
	"net/http"
	"os"
	"time"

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
	server := &http.Server{Addr: addr, Handler: web.Handler(db), ReadHeaderTimeout: 5 * time.Second}
	log.Printf("Kinisi listening at http://%s", addr)
	log.Fatal(server.ListenAndServe())
}
