// Command whoop-auth runs behind a TLS reverse proxy. Never log request URLs or bodies.
package main

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"log"
	"net/http"
	"net/url"
	"os"
	"strings"
	"sync"
	"time"
)

type ticket struct {
	code, challenge string
	until           time.Time
}

type broker struct {
	id, secret, redirect, endpoint string
	client                         *http.Client
	mu                             sync.Mutex
	pending                        map[string]ticket
}

var encode = base64.RawURLEncoding.EncodeToString

func (b *broker) issue(code, state string) string {
	b.mu.Lock()
	defer b.mu.Unlock()
	for k, t := range b.pending {
		if time.Now().After(t.until) {
			delete(b.pending, k)
		}
	}
	if len(b.pending) >= 1024 {
		return ""
	}
	var buf [32]byte
	rand.Read(buf[:])
	id := encode(buf[:])
	b.pending[id] = ticket{code, state, time.Now().Add(2 * time.Minute)}
	return id
}

func (b *broker) redeem(id, verifier string) string {
	b.mu.Lock()
	defer b.mu.Unlock()
	t := b.pending[id]
	sum := sha256.Sum256([]byte(verifier))
	if len(verifier) < 43 || encode(sum[:]) != t.challenge || time.Now().After(t.until) {
		return ""
	}
	delete(b.pending, id)
	return t.code
}

func (b *broker) callback(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Referrer-Policy", "no-referrer")
	q, err := url.ParseQuery(r.URL.RawQuery)
	state := q.Get("state")
	raw, e := base64.RawURLEncoding.DecodeString(state)
	if err != nil || e != nil || len(raw) != 32 || len(q["state"]) != 1 || len(q["error"])+len(q["code"]) != 1 {
		w.WriteHeader(400)
		return
	}
	out := url.Values{"state": {state}}
	if code := q.Get("code"); code != "" && len(code) <= 4096 {
		id := b.issue(code, state)
		if id == "" {
			w.WriteHeader(503)
			return
		}
		out.Set("code", id)
	} else if reason := q.Get("error"); reason != "" {
		// Forward only known values, never provider descriptions or arbitrary input.
		if reason == "access_denied" {
			out.Set("error", reason)
		} else {
			out.Set("error", "server_error")
		}
	} else {
		w.WriteHeader(400)
		return
	}
	w.Header().Set("Location", "kinisi-whoop:/oauth2redirect?"+out.Encode())
	w.WriteHeader(302)
}

func (b *broker) token(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	r.Body = http.MaxBytesReader(w, r.Body, 16384)
	if r.ParseForm() != nil {
		w.WriteHeader(400)
		return
	}
	f := r.PostForm
	v := url.Values{"client_id": {b.id}, "client_secret": {b.secret}, "grant_type": {f.Get("grant_type")}}
	switch v.Get("grant_type") {
	case "authorization_code":
		code := b.redeem(f.Get("code"), f.Get("code_verifier"))
		if code == "" {
			w.WriteHeader(400)
			return
		}
		v.Set("code", code)
		v.Set("redirect_uri", b.redirect)
	case "refresh_token":
		if f.Get("refresh_token") == "" {
			w.WriteHeader(400)
			return
		}
		v.Set("refresh_token", f.Get("refresh_token"))
		v.Set("scope", "offline")
	default:
		w.WriteHeader(400)
		return
	}
	resp, err := b.client.PostForm(b.endpoint, v)
	if err != nil {
		w.WriteHeader(502)
		return
	}
	defer resp.Body.Close()
	var result struct {
		Access  string `json:"access_token"`
		Refresh string `json:"refresh_token"`
		Seconds int    `json:"expires_in"`
		Error   string `json:"error,omitempty"`
	}
	err = json.NewDecoder(resp.Body).Decode(&result)
	w.Header().Set("Content-Type", "application/json")
	if result.Error == "invalid_grant" {
		w.WriteHeader(400)
		w.Write([]byte(`{"error":"invalid_grant"}`))
		return
	}
	if err != nil || resp.StatusCode != 200 || result.Access == "" || result.Refresh == "" || result.Seconds <= 0 || result.Error != "" {
		w.WriteHeader(502)
		return
	}
	json.NewEncoder(w).Encode(result)
}

func main() {
	origin := os.Getenv("WHOOP_ORIGIN")
	b := broker{
		id:       os.Getenv("WHOOP_CLIENT_ID"),
		secret:   os.Getenv("WHOOP_CLIENT_SECRET"),
		redirect: origin + "/callback",
		endpoint: "https://api.prod.whoop.com/oauth/oauth2/token",
		pending:  make(map[string]ticket),
		client: &http.Client{
			Timeout:       15 * time.Second,
			CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
		},
	}
	if !strings.HasPrefix(origin, "https://") || b.id == "" || b.secret == "" {
		log.Fatal("configure WHOOP_ORIGIN, WHOOP_CLIENT_ID and WHOOP_CLIENT_SECRET")
	}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /callback", b.callback)
	mux.HandleFunc("POST /token", b.token)
	server := http.Server{Addr: "127.0.0.1:8091", Handler: mux, ReadTimeout: 10 * time.Second, WriteTimeout: 20 * time.Second}
	log.Fatal(server.ListenAndServe())
}
