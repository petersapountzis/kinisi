package coachopenai

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"reflect"
	"strings"
	"testing"
	"time"
)

const schema = `{"type":"object","properties":{"ok":{"type":"boolean"}},"required":["ok"],"additionalProperties":false}`

func testClient(t *testing.T, h http.HandlerFunc) *Client {
	t.Helper()
	t.Setenv("OPENAI_API_KEY", "private-fixture")
	t.Setenv("KINISI_OPENAI_MODEL", "fixture")
	c, err := NewClient()
	if err != nil {
		t.Fatal(err)
	}
	if c.url != "https://api.openai.com/v1/responses" || c.http.Timeout != 60*time.Second {
		t.Fatal("unexpected endpoint or timeout")
	}
	s := httptest.NewServer(h)
	t.Cleanup(s.Close)
	c.url = s.URL + "/v1/responses"
	return c
}

func checkError(t *testing.T, err error, kind Kind, status int) {
	t.Helper()
	var e *Error
	if !errors.As(err, &e) || e.Kind != kind || e.Status != status || strings.Contains(err.Error(), "private") {
		t.Fatalf("expected %s (%d), got %#v", kind, status, err)
	}
}

func TestConfiguration(t *testing.T) {
	for _, pair := range [][2]string{{" ", "fixture"}, {"a\nb", "fixture"}, {"private-fixture", ""}} {
		t.Setenv("OPENAI_API_KEY", pair[0])
		t.Setenv("KINISI_OPENAI_MODEL", pair[1])
		c, err := NewClient()
		if c != nil {
			t.Fatal("configured unexpectedly")
		}
		checkError(t, err, Unconfigured, 0)
	}
}

func message(text string) string {
	return fmt.Sprintf(`{"status":"completed","error":null,"output":[{"type":"reasoning"},{"type":"message","status":"completed","content":[{"type":"output_text","text":%q}]}]}`, text)
}

func TestGenerate(t *testing.T) {
	c := testClient(t, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "POST" || r.URL.RequestURI() != "/v1/responses" || r.Header.Get("Content-Type") != "application/json" || r.Header.Get("Authorization") != "Bearer private-fixture" {
			t.Error("incorrect request")
		}
		var got, want any
		expected := `{"model":"fixture","instructions":"private instructions","input":"private input","store":false,"max_output_tokens":4096,"text":{"format":{"type":"json_schema","name":"proposal","strict":true,"schema":` + schema + `}}}`
		if json.NewDecoder(r.Body).Decode(&got) != nil || json.Unmarshal([]byte(expected), &want) != nil || !reflect.DeepEqual(got, want) {
			t.Error("incorrect payload")
		}
		io.WriteString(w, message(`{"ok":true}`))
	})
	got, err := c.Generate(context.Background(), "private instructions", "private input", json.RawMessage(schema))
	if err != nil || string(got) != `{"ok":true}` {
		t.Fatalf("got %s, %v", got, err)
	}
}

func TestResponseErrors(t *testing.T) {
	for _, tc := range []struct {
		name   string
		status int
		body   string
		kind   Kind
	}{
		{"refusal", 200, `{"status":"completed","output":[{"type":"message","content":[{"type":"refusal","refusal":"private"}]}]}`, Refused},
		{"incomplete", 200, `{"status":"incomplete"}`, Incomplete},
		{"partial message", 200, strings.Replace(message("{}"), `"status":"completed","content"`, `"status":"incomplete","content"`, 1), Incomplete},
		{"failed", 200, `{"status":"failed"}`, Upstream},
		{"embedded error", 200, `{"status":"completed","error":{"message":"private"}}`, Upstream},
		{"bad envelope", 200, "private", InvalidOutput},
		{"missing status", 200, "{}", InvalidOutput},
		{"missing text", 200, `{"status":"completed","output":[]}`, InvalidOutput},
		{"prose", 200, message("private {}"), InvalidOutput},
		{"malformed", 200, message("{"), InvalidOutput},
		{"nonbreaking space", 200, message("\u00a0{}"), InvalidOutput},
		{"null", 200, message("null"), InvalidOutput},
		{"multiple", 200, strings.Replace(message("{}"), `"content":[`, `"content":[{"type":"output_text","text":"{}"},`, 1), InvalidOutput},
		{"oversized", 200, message("{}") + strings.Repeat(" ", maxResponse), InvalidOutput},
		{"limited", 429, "private", RateLimited},
		{"failure", 503, "private", Upstream},
		{"redirect", 307, "private", Upstream},
	} {
		t.Run(tc.name, func(t *testing.T) {
			c := testClient(t, func(w http.ResponseWriter, r *http.Request) {
				if r.URL.Path != "/v1/responses" {
					t.Error("redirect followed")
					return
				}
				w.Header().Set("Location", "/other")
				w.WriteHeader(tc.status)
				io.WriteString(w, tc.body)
			})
			got, err := c.Generate(context.Background(), "private", "private", json.RawMessage(schema))
			if got != nil {
				t.Fatal("unexpected output")
			}
			status := tc.status
			if status == 200 {
				status = 0
			}
			checkError(t, err, tc.kind, status)
		})
	}
}

func TestLocalErrors(t *testing.T) {
	c := testClient(t, func(http.ResponseWriter, *http.Request) { t.Error("unexpected request") })
	for _, bad := range []string{"null", "{", "[]"} {
		_, err := c.Generate(context.Background(), "", "", json.RawMessage(bad))
		checkError(t, err, InvalidSchema, 0)
	}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	_, err := c.Generate(ctx, "", "", json.RawMessage(schema))
	checkError(t, err, Canceled, 0)
	if !errors.Is(err, context.Canceled) {
		t.Fatal("lost cancellation")
	}
}

func TestTimeout(t *testing.T) {
	c := testClient(t, func(w http.ResponseWriter, r *http.Request) {
		io.Copy(io.Discard, r.Body)
		w.WriteHeader(200)
		w.(http.Flusher).Flush()
		<-r.Context().Done()
	})
	c.http.Timeout = 100 * time.Millisecond
	_, err := c.Generate(context.Background(), "", "", json.RawMessage(schema))
	checkError(t, err, Timeout, 0)
	if !errors.Is(err, context.DeadlineExceeded) {
		t.Fatal("lost deadline")
	}
}
