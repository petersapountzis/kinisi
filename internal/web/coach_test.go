package web

import (
	"context"
	"github.com/petersapountzis/kinisi/internal/garmin"
	"github.com/petersapountzis/kinisi/internal/store"
	"github.com/petersapountzis/kinisi/internal/training"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
)

type fakeSuggester struct {
	called            bool
	question, context string
}

func (f *fakeSuggester) Suggest(_ context.Context, question, context string) (string, error) {
	f.called = true
	f.question = question
	f.context = context
	return "Suggested workout", nil
}
func TestCoachRequiresConfirmationAndUsesOnlyReviewedText(t *testing.T) {
	db, err := store.Open(filepath.Join(t.TempDir(), "data.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	client := &fakeSuggester{}
	handler := HandlerWithCoach(db, client)
	for _, test := range []struct {
		body   string
		want   int
		called bool
	}{{`{"question":"Today?","context":"approved","confirmed":false}`, 400, false}, {`{"question":"Today?","context":"approved","confirmed":true}`, 200, true}} {
		req := httptest.NewRequest(http.MethodPost, "/api/coach/suggest", strings.NewReader(test.body))
		w := httptest.NewRecorder()
		handler.ServeHTTP(w, req)
		if w.Code != test.want || client.called != test.called {
			t.Fatalf("suggest: %d called %v", w.Code, client.called)
		}
	}
	if client.context != "approved" || client.question != "Today?" {
		t.Fatalf("unexpected request: %+v", client)
	}
}
func TestCoachContextExcludesPrivateNotesAndFood(t *testing.T) {
	db, err := store.Open(filepath.Join(t.TempDir(), "data.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ctx := context.Background()
	a := garmin.Activity{ID: 42, Name: "Private activity name", Type: garmin.ActivityType{Key: "running"}, StartLocal: "2026-12-23 07:00:00"}
	if err = db.ImportActivities(ctx, []garmin.Activity{a}); err != nil {
		t.Fatal(err)
	}
	if err = db.SetActivityNotes(ctx, 42, "private run note"); err != nil {
		t.Fatal(err)
	}
	food := training.FoodEntry{Date: "2026-12-23", Description: "private meal"}
	if err = db.SaveFood(ctx, &food); err != nil {
		t.Fatal(err)
	}
	p := training.Plan{Date: "2026-12-24", Title: "Easy run", Kind: "run", Status: "planned", Notes: "private plan note"}
	if err = db.SavePlan(ctx, &p); err != nil {
		t.Fatal(err)
	}
	handler := Handler(db)
	req := httptest.NewRequest("GET", "/api/coach/context?date=2026-12-23", nil)
	w := httptest.NewRecorder()
	handler.ServeHTTP(w, req)
	body := w.Body.String()
	if w.Code != 200 || !strings.Contains(body, "running") || !strings.Contains(body, "Easy run") || strings.Contains(body, "private") || strings.Contains(body, "42") {
		t.Fatalf("context: %d %s", w.Code, body)
	}
}
