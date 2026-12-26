package store

import (
	"context"
	"database/sql"
	"errors"
	"path/filepath"
	"testing"

	"github.com/petersapountzis/kinisi/internal/training"
)

func TestPlanLifecycle(t *testing.T) {
	ctx := context.Background()
	path := filepath.Join(t.TempDir(), "data.db")
	db, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	p := training.Plan{Date: "2026-12-23", Title: "Easy run", Kind: "run", Status: "planned", Notes: "Comfortable"}
	if err = db.SavePlan(ctx, &p); err != nil {
		t.Fatal(err)
	}
	db.Close()
	db, err = Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	got, err := db.Plans(ctx, "2026-12-21", "2026-12-27")
	if err != nil || len(got) != 1 || got[0].Notes != "Comfortable" {
		t.Fatalf("read plan: %+v %v", got, err)
	}
	p.Date = "2026-12-25"
	p.Status = "completed"
	if err = db.SavePlan(ctx, &p); err != nil {
		t.Fatal(err)
	}
	got, err = db.Plans(ctx, "2026-12-25", "2026-12-25")
	if err != nil || len(got) != 1 || got[0].Status != "completed" {
		t.Fatalf("update plan: %+v %v", got, err)
	}
	if err = db.DeletePlan(ctx, p.ID); err != nil {
		t.Fatal(err)
	}
	if err = db.DeletePlan(ctx, p.ID); !errors.Is(err, sql.ErrNoRows) {
		t.Fatalf("missing delete: %v", err)
	}
}
func TestRejectInvalidPlan(t *testing.T) {
	p := training.Plan{Date: "2026-12-23", Title: "Run", Kind: "run", Status: "unknown"}
	if p.Validate() == nil {
		t.Fatal("invalid status accepted")
	}
}

func TestPlanSurvivesFailedStart(t *testing.T) {
	ctx := context.Background()
	db, err := Open(filepath.Join(t.TempDir(), "training.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	p := training.Plan{Title: "Upper", Date: "2026-12-28", Kind: "strength", Status: "planned", Sets: []training.Set{{Exercise: "Bench", Unit: "lb"}}}
	if err := db.SavePlan(ctx, &p); err != nil {
		t.Fatal(err)
	}
	// Force a foreign key violation after the plan is claimed.
	missing := int64(42)
	w := training.Workout{Date: p.Date, Title: p.Title, SourcePlanID: &p.ID, Sets: p.Sets, GarminActivityID: &missing}
	if err := db.Save(ctx, &w); err == nil {
		t.Fatal("missing activity accepted")
	}
	plans, err := db.Plans(ctx, p.Date, p.Date)
	if err != nil || len(plans) != 1 || len(plans[0].Sets) != 1 || plans[0].Sets[0].Exercise != "Bench" {
		t.Fatalf("lost plan on failure: %+v %v", plans, err)
	}
	w.GarminActivityID = nil
	p.Status = "skipped"
	if err := db.SavePlan(ctx, &p); err != nil {
		t.Fatal(err)
	}
	if err := db.Save(ctx, &w); !errors.Is(err, sql.ErrNoRows) {
		t.Fatalf("started skipped plan: %v", err)
	}
}

func TestPlanTargets(t *testing.T) {
	reps, weight, done, rir := 8, 90.0, true, 2
	p := training.Plan{Title: "Upper", Date: "2026-12-28", Kind: "run", Status: "planned", Sets: []training.Set{{Exercise: "Bench", Unit: "lb", Reps: &reps, Weight: &weight, Completed: &done, RIR: &rir}}}
	if err := p.Validate(); err == nil {
		t.Fatal("run accepted strength targets")
	}
	p.Kind = "strength"
	if err := p.Validate(); err != nil {
		t.Fatal(err)
	}
	if *p.Sets[0].Completed || p.Sets[0].RIR != nil {
		t.Fatal("plan counted as logged work")
	}
	reps = -1
	if err := p.Validate(); err == nil {
		t.Fatal("invalid target accepted")
	}
}
