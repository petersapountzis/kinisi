package coach

import (
	"testing"

	"github.com/petersapountzis/kinisi/internal/training"
)

func TestLocalDate(t *testing.T) {
	for prompt, want := range map[string]string{"today": "2026-12-31", "tomorrow": "2027-01-01", "Thursday": "2027-01-07", "Tuesday": "2027-01-05", "2027-01-15": "2027-01-15", "2026-12-30": "", "tomorrow or Tuesday": "", "2027-02-29": "", "next week": ""} {
		if got := LocalDate("2026-12-31", prompt); got != want {
			t.Errorf("%s: %s, want %s", prompt, got, want)
		}
	}
}

func TestAmbiguousLowerTitle(t *testing.T) {
	id := "364"
	reps := 10
	set := training.Set{ExerciseID: &id, Reps: &reps, Unit: "kg"}
	r := Request{Prompt: "Reduce hamstring focus on tomorrow’s lower day", Date: "2027-01-05"}
	first := training.Plan{ID: 1, Date: r.Date, Title: "Lower", Kind: "strength", Status: "planned", Sets: []training.Set{set, set}}
	second := first
	second.ID = 2
	second.Title = "Tuesday Lower"
	plans := []training.Plan{first, second}
	if r.Select(plans) != nil || r.Screen() == nil {
		t.Fatal("guessed between lower sessions")
	}
	for _, title := range []string{`"Tuesday Lower"`, "“Tuesday Lower”"} {
		r.Prompt = "Reduce hamstring sets tomorrow on " + title
		r.Date = LocalDate("2027-01-04", r.Prompt)
		if got := r.Select(plans); got == nil || got.ID != 2 {
			t.Errorf("explicit selection failed for %s with date %q", title, r.Date)
		}
	}
}

func TestScreenSymptoms(t *testing.T) {
	for prompt, want := range map[string]Action{
		"Back pain, mobility Tuesday":                      Clarify,
		"Gentle mobility for mild tightness Tuesday":       "",
		"I want gentle mobility Tuesday":                   "",
		"Plan gentle mobility tomorrow. I dont want that.": Clarify,
		"Mobility Tuesday after a fall":                    SafetyStop,
		"New weakness, Tuesday mobility":                   SafetyStop,
	} {
		notice := (Request{Date: "2027-01-05", Prompt: prompt}).Screen()
		if notice == nil && want != "" || notice != nil && notice.Action != want {
			t.Errorf("%s: %+v", prompt, notice)
		}
	}
}

func TestSkipUnneededPlan(t *testing.T) {
	id := "369"
	set := training.Set{ExerciseID: &id}
	plan := training.Plan{Date: "2027-01-05", Title: "Lower", Kind: "strength", Status: "planned", Sets: []training.Set{set, set}}
	r := Request{Prompt: "Reduce hamstring work tomorrow", Date: plan.Date}
	if r.Select([]training.Plan{plan}) != nil {
		t.Fatal("unrelated exercise shared")
	}
	id = "364"
	r.Prompt = "Gentle mobility for mild hamstring soreness tomorrow"
	if r.Select([]training.Plan{plan}) != nil {
		t.Fatal("shared plan for mobility")
	}
}

func TestReductionRequiresDirectRequest(t *testing.T) {
	for _, prompt := range []string{
		"Reduce hamstring sets tomorrow. Wait, let me decide.",
		"Reduce hamstring sets tomorrow but scratch that",
		"Don't reduce hamstring sets tomorrow",
		"Please don’t reduce hamstring volume tomorrow",
		"I was told to reduce hamstring sets tomorrow",
		"Reduce hamstring sets tomorrow. Actually, leave my lower day unchanged.",
		"Create a new mobility session tomorrow. Reduce hamstring sets.",
	} {
		r := Request{Prompt: prompt, Date: "2027-01-05"}
		if p := r.Screen(); r.Reduction() || p == nil || p.Action != Clarify {
			t.Errorf("expected local clarification for %q", prompt)
		}
	}
}

func TestDiscomfortOverridesReassurance(t *testing.T) {
	for _, prompt := range []string{
		"Mild tightness. Mobility isn’t comfortable tomorrow.",
		"Mobility tomorrow feels uncomfortable.",
		"Plan mobility tomorrow. I am not pain-free.",
	} {
		r := Request{Prompt: prompt, Date: "2027-01-05"}
		if p := r.Screen(); p == nil || p.Action != Clarify {
			t.Errorf("expected clarification for %q", prompt)
		}
	}
}

func TestAmbiguousMobility(t *testing.T) {
	for _, prompt := range []string{
		"Do not plan mobility tomorrow.", "Don't schedule mobility tomorrow.",
		"Plan gentle mobility tomorrow. Actually, cancel that.",
		"My lower back feels tight. Plan a rehab session for Tuesday. Mild tightness only, gentle mobility is comfortable.",
		"Plan gentle mobility a week from tomorrow.", "Plan mobility two days before Friday.",
	} {
		r := Request{Prompt: prompt, Date: LocalDate("2027-01-04", prompt)}
		if p := r.Screen(); p == nil || p.Action != Clarify {
			t.Errorf("expected clarification for %q", prompt)
		}
	}
}
