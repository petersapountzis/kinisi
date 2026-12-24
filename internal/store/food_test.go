package store

import (
	"context"
	"github.com/petersapountzis/kinisi/internal/training"
	"path/filepath"
	"testing"
)

func TestFoodOptionalProtein(t *testing.T) {
	ctx := context.Background()
	db, err := Open(filepath.Join(t.TempDir(), "data.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	f := training.FoodEntry{Date: "2026-12-23", Description: "Eggs"}
	if err = db.SaveFood(ctx, &f); err != nil {
		t.Fatal(err)
	}
	got, err := db.Food(ctx, "2026-12-23", "2026-12-23")
	if err != nil || len(got) != 1 || got[0].ProteinG != nil {
		t.Fatalf("food: %+v %v", got, err)
	}
	protein := 18.0
	f.ProteinG = &protein
	if err = db.SaveFood(ctx, &f); err != nil {
		t.Fatal(err)
	}
	got, err = db.Food(ctx, "2026-12-23", "2026-12-23")
	if err != nil || got[0].ProteinG == nil || *got[0].ProteinG != 18 {
		t.Fatalf("protein: %+v %v", got, err)
	}
	if err = db.DeleteFood(ctx, f.ID); err != nil {
		t.Fatal(err)
	}
}
