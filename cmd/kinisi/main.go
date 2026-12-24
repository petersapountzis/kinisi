package main

import (
	"log"
	"net/http"
	"os"

	"github.com/petersapountzis/kinisi/internal/web"
)

func main() {
	addr := os.Getenv("KINISI_ADDR")
	if addr == "" {
		addr = "127.0.0.1:8080"
	}
	log.Printf("Kinisi listening at http://%s", addr)
	log.Fatal(http.ListenAndServe(addr, web.Handler()))
}
