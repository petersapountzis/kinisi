package coach

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestSuggestUsesReviewedContext(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer test-key" {
			t.Error("missing authorization")
		}
		var payload map[string]any
		if err := json.NewDecoder(r.Body).Decode(&payload); err != nil {
			t.Error(err)
		}
		if payload["store"] != false || payload["model"] != "test-model" || !strings.Contains(payload["input"].(string), "reviewed context") {
			t.Errorf("unexpected request: %+v", payload)
		}
		fmt.Fprint(w, `{"status":"completed","output":[{"type":"reasoning"},{"type":"message","content":[{"type":"output_text","text":"Easy run"}]}]}`)
	}))
	defer server.Close()
	client := &Client{http: server.Client(), url: server.URL, key: "test-key", model: "test-model"}
	got, err := client.Suggest(context.Background(), "What today?", "reviewed context")
	if err != nil || got != "Easy run" {
		t.Fatalf("suggestion: %q %v", got, err)
	}
}
func TestRejectIncompleteResponse(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { fmt.Fprint(w, `{"status":"incomplete","output":[]}`) }))
	defer server.Close()
	client := &Client{http: server.Client(), url: server.URL, key: "key", model: "model"}
	if _, err := client.Suggest(context.Background(), "Today?", ""); err == nil {
		t.Fatal("expected incomplete response error")
	}
}
