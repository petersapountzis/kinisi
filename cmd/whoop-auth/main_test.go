package main

import (
	"crypto/sha256"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"
)

func TestExchange(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.FormValue("client_secret") != "private" || r.FormValue("client_id") != "app" {
			t.Error("missing client")
		}
		if r.FormValue("grant_type") == "authorization_code" {
			if r.FormValue("code") != "original" || r.FormValue("redirect_uri") != "https://example.org/callback" {
				t.Error("wrong exchange")
			}
		} else if r.FormValue("refresh_token") == "expired" {
			w.WriteHeader(400)
			w.Write([]byte(`{"error":"invalid_grant","error_description":"private"}`))
			return
		} else if r.FormValue("scope") != "offline" || r.FormValue("refresh_token") != "rotate" {
			t.Error("wrong refresh")
		}
		w.Write([]byte(`{"access_token":"fresh","refresh_token":"next","expires_in":3600,"extra":"private"}`))
	}))
	defer server.Close()
	b := broker{id: "app", secret: "private", endpoint: server.URL, client: server.Client(), redirect: "https://example.org/callback", pending: map[string]ticket{}}
	verifier := strings.Repeat("v", 43)
	sum := sha256.Sum256([]byte(verifier))
	state := encode(sum[:])
	callback := func(query string) *httptest.ResponseRecorder {
		w := httptest.NewRecorder()
		b.callback(w, httptest.NewRequest("GET", "/callback?state="+state+query, nil))
		return w
	}
	if callback("&code=a&code=b").Code != 400 || !strings.Contains(callback("&error=access_denied").Header().Get("Location"), "error=access_denied") {
		t.Fatal("callback validation")
	}
	if !strings.Contains(callback("&error=server_error").Header().Get("Location"), "error=server_error") || callback("&code=").Code != 400 {
		t.Fatal("provider failure or empty code treated as cancellation")
	}
	u, err := url.Parse(callback("&code=original").Header().Get("Location"))
	if err != nil || u.Scheme != "kinisi-whoop" || u.Query().Get("state") != state || strings.Contains(u.String(), "original") {
		t.Fatal("redirect")
	}
	id := u.Query().Get("code")
	post := func(body string, status int, expected string) {
		r := httptest.NewRequest("POST", "/token", strings.NewReader(body))
		r.Header.Set("Content-Type", "application/x-www-form-urlencoded")
		w := httptest.NewRecorder()
		b.token(w, r)
		if w.Code != status || !strings.Contains(w.Body.String(), expected) || strings.Contains(w.Body.String(), "private") {
			t.Errorf("%d %s", w.Code, w.Body.String())
		}
	}
	body := "grant_type=authorization_code&code=" + id + "&code_verifier="
	post(body+"bad", 400, "")
	post(body+verifier, 200, "next")
	post(body+verifier, 400, "")
	b.pending[id] = ticket{"old", state, time.Now().Add(-time.Minute)}
	post(body+verifier, 400, "")
	post("grant_type=refresh_token&refresh_token=rotate", 200, "fresh")
	post("grant_type=refresh_token&refresh_token=expired", 400, "invalid_grant")
}
