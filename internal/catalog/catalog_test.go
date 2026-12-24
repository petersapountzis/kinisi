package catalog

import "testing"

func TestCatalogIntegrity(t *testing.T) {
	c, err := Load()
	if err != nil {
		t.Fatal(err)
	}
	if len(c.Exercises) < 800 || len(c.Muscles) < 60 {
		t.Fatalf("catalog unexpectedly small: %d exercises %d muscles", len(c.Exercises), len(c.Muscles))
	}
	for _, e := range c.Exercises {
		found, ok := c.Lookup(e.ID)
		if !ok || found.Name != e.Name {
			t.Fatalf("missing stable id %q", e.ID)
		}
		for _, m := range e.Muscles {
			if m.ID == "" || m.Name == "" || m.Group == "" {
				t.Fatalf("invalid muscle: %+v", m)
			}
		}
	}
}

func TestCategoriesFollowPrimaryMuscles(t *testing.T) {
	c, err := Load()
	if err != nil {
		t.Fatal(err)
	}
	exercise, ok := c.Lookup("1583")
	if !ok {
		t.Fatal("missing exercise")
	}
	got := map[string]bool{}
	for _, category := range exercise.Categories {
		got[category] = true
	}
	if !got["Chest"] || !got["Triceps"] || got["Back"] {
		t.Fatalf("unexpected categories: %+v", exercise.Categories)
	}
}
