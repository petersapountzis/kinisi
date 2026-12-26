package coach

import (
	"encoding/json"
	"os"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/petersapountzis/kinisi/internal/catalog"
	"github.com/petersapountzis/kinisi/internal/training"
)

func fixture(t *testing.T, name string) []byte {
	t.Helper()
	b, err := os.ReadFile("testdata/" + name + ".json")
	if err != nil {
		t.Fatal(err)
	}
	return b
}

func exampleContext() Context {
	return Context{
		Date:       "2027-01-05",
		Candidates: []training.Plan{{ID: 42, Date: "2027-01-05", Title: "Legs", Kind: "strength", Status: "planned", Notes: " keep "}},
		Catalog:    []catalog.Exercise{{ID: "squat"}, {ID: "leg-curl", Muscles: []catalog.Target{{ID: "hamstrings"}}}, {ID: "hip-circles"}},
	}
}

func TestLowerBodyEdit(t *testing.T) {
	ctx := exampleContext()
	original := ctx.Candidates[0]
	p, preview, err := ParseProposal(fixture(t, "update"), ctx)
	if err != nil {
		t.Fatal(err)
	}
	want := original
	want.Title = "Lower body"
	if p.Action != UpdatePlan || preview == nil || !reflect.DeepEqual(*preview, want) || !reflect.DeepEqual(ctx.Candidates[0], original) {
		t.Fatalf("unexpected edit %+v", preview)
	}
	var before []Exercise
	if err := json.Unmarshal(fixture(t, "before"), &before); err != nil {
		t.Fatal(err)
	}
	if len(p.Exercises) != 2 || !reflect.DeepEqual(before[0], p.Exercises[0]) {
		t.Fatal("changed unrelated squat or order")
	}
	hamstringLoads := func(exercises []Exercise) []float64 {
		var loads []float64
		for _, e := range exercises {
			for _, item := range ctx.Catalog {
				if item.ID != e.ExerciseID {
					continue
				}
				for _, target := range item.Muscles {
					if target.ID == "hamstrings" {
						for _, set := range e.Sets {
							if set.LoadKG == nil {
								t.Fatal("missing example load")
							}
							loads = append(loads, *set.LoadKG)
						}
					}
				}
			}
		}
		return loads
	}
	old, next := hamstringLoads(before), hamstringLoads(p.Exercises)
	if len(old) != 3 || len(next) != 1 || next[0] > old[0] {
		t.Fatalf("loads %v -> %v", old, next)
	}
}

func TestTuesdayMobility(t *testing.T) {
	ctx := exampleContext()
	ctx.Candidates = nil
	p, plan, err := ParseProposal(fixture(t, "create"), ctx)
	if err != nil {
		t.Fatal(err)
	}
	day, _ := time.Parse(time.DateOnly, ctx.Date)
	want := training.Plan{Date: ctx.Date, Title: "Tuesday mobility", Kind: "strength", Status: "planned"}
	if day.Weekday() != time.Tuesday || p.Action != CreatePlan || plan == nil || !reflect.DeepEqual(*plan, want) || *p.Exercises[0].Sets[0].Seconds != 30 {
		t.Fatalf("unexpected creation %+v", plan)
	}
}

func TestNoPreview(t *testing.T) {
	ctx := exampleContext()
	other := ctx.Candidates[0]
	other.ID++
	ctx.Candidates = append(ctx.Candidates, other)
	if _, _, err := ParseProposal(fixture(t, "update"), ctx); err == nil {
		t.Fatal("accepted ambiguous edit")
	}
	for _, action := range []Action{Clarify, SafetyStop, Error} {
		b := fixture(t, string(action))
		p, plan, err := ParseProposal(b, ctx)
		if err != nil || plan != nil || p.Action != action {
			t.Fatalf("%s: %+v %v", action, plan, err)
		}
		for _, field := range []string{"plan_id", "date", "title", "exercises"} {
			var obj map[string]any
			json.Unmarshal(b, &obj)
			var update map[string]any
			json.Unmarshal(fixture(t, "update"), &update)
			obj[field] = update[field]
			bad, _ := json.Marshal(obj)
			reject(t, bad, ctx)
		}
	}
}

func reject(t *testing.T, b []byte, ctx Context) {
	t.Helper()
	if p, preview, err := ParseProposal(b, ctx); err == nil || preview != nil || p.Action != "" {
		t.Fatalf("accepted %.300s", b)
	}
}

func TestCandidateAndCatalog(t *testing.T) {
	ctx := exampleContext()
	reject(t, fixture(t, "invalid-id"), ctx)
	b := fixture(t, "update")
	for _, change := range []func(*Context){
		func(c *Context) { c.Candidates = nil },
		func(c *Context) { c.Candidates[0].ID++ },
		func(c *Context) { c.Candidates[0].Status = "completed" },
		func(c *Context) { c.Candidates[0].Status = "skipped" },
		func(c *Context) { c.Candidates[0].Date = "2027-01-06" },
		func(c *Context) { c.Catalog = nil },
	} {
		c := exampleContext()
		change(&c)
		reject(t, b, c)
	}
	ctx.Date = "2027-02-30"
	reject(t, []byte(strings.ReplaceAll(string(fixture(t, "create")), "2027-01-05", ctx.Date)), ctx)
}

func TestInvalidWire(t *testing.T) {
	ctx := exampleContext()
	raw := string(fixture(t, "update"))
	for _, pair := range [][2]string{
		{`"version": 1`, `"version": 2`}, {`"version"`, `"Version"`}, {`"version"`, `"version":1,"version"`},
		{`"action"`, `"extra":1,"action"`}, {"update_plan", "create_plan"}, {"update_plan", "unknown"},
		{"42", "null"}, {"42", "0"}, {"2027-01-05", "2027-01-06"}, {`"Lower body"`, "null"}, {"Lower body", " "}, {"Lower body", strings.Repeat("a", 101)},
		{`"exercise_id"`, `"extra":1,"exercise_id"`}, {`"sets"`, `"SETS"`},
		{`"seconds": null, `, ""}, {`"seconds": null`, `"seconds": 10`}, {`"load_kg"`, `"x":1,"load_kg"`},
		{"8", "null"}, {"8", "0"}, {"8", "1001"}, {"8", "1.5"}, {"30", "-1"}, {"30", "0"}, {"30", "1001"},
		{`"Review the load before starting."`, "null"},
		{"Keep", strings.Repeat("a", 501)}, {"Review", strings.Repeat("a", 201)},
	} {
		bad := strings.Replace(raw, pair[0], pair[1], 1)
		if bad == raw || !json.Valid([]byte(bad)) {
			t.Fatal(pair)
		}
		reject(t, []byte(bad), ctx)
	}
	for _, seconds := range []string{"0", "-1", "3601"} {
		reject(t, []byte(strings.Replace(string(fixture(t, "create")), "30", seconds, 1)), ctx)
	}
	reject(t, []byte(raw+"{}"), ctx)
	reject(t, []byte(raw+strings.Repeat(" ", 65536)), ctx)
	for _, change := range []func(*Proposal){
		func(p *Proposal) { p.Warnings = nil },
		func(p *Proposal) { p.Warnings = []string{"a", "b", "c", "d", "e", "f"} },
		func(p *Proposal) { p.Exercises = []Exercise{} },
		func(p *Proposal) { p.Exercises[0].Sets = []Set{} },
		func(p *Proposal) {
			for len(p.Exercises) < 21 {
				p.Exercises = append(p.Exercises, p.Exercises[0])
			}
		},
		func(p *Proposal) {
			e := &p.Exercises[0]
			for len(e.Sets) < 11 {
				e.Sets = append(e.Sets, e.Sets[0])
			}
		},
	} {
		var p Proposal
		json.Unmarshal([]byte(raw), &p)
		change(&p)
		b, _ := json.Marshal(p)
		reject(t, b, ctx)
	}
}

func TestStrictSchema(t *testing.T) {
	var check func(json.RawMessage)
	check = func(raw json.RawMessage) {
		var node struct {
			Type                 any
			Required             []string
			AdditionalProperties *bool
			Properties           map[string]json.RawMessage
			Items                json.RawMessage
		}
		if err := json.Unmarshal(raw, &node); err != nil {
			t.Fatal(err)
		}
		if node.Type == "array" {
			check(node.Items)
		}
		if node.Type != "object" {
			return
		}
		if node.AdditionalProperties == nil || *node.AdditionalProperties || len(node.Required) != len(node.Properties) {
			t.Fatal("object is not strict")
		}
		for _, key := range node.Required {
			check(node.Properties[key])
			delete(node.Properties, key)
		}
	}
	check(json.RawMessage(ProposalSchema))
}

func TestMissingFields(t *testing.T) {
	var root map[string]any
	if err := json.Unmarshal(fixture(t, "create"), &root); err != nil {
		t.Fatal(err)
	}
	exercise := root["exercises"].([]any)[0].(map[string]any)
	set := exercise["sets"].([]any)[0].(map[string]any)
	for _, obj := range []map[string]any{root, exercise, set} {
		for key, value := range obj {
			delete(obj, key)
			data, err := json.Marshal(root)
			if err != nil {
				t.Fatal(err)
			}
			reject(t, data, exampleContext())
			obj[key] = value
		}
	}
}

func TestPreviewOwnsSetTargets(t *testing.T) {
	ctx := exampleContext()
	seconds := 45
	ctx.Candidates[0].Sets = []training.Set{{Exercise: "Plank", Unit: "lb", DurationSeconds: &seconds}}
	_, preview, err := ParseProposal(fixture(t, "update"), ctx)
	if err != nil {
		t.Fatal(err)
	}
	preview.Sets[0].Exercise = "Side plank"
	*preview.Sets[0].DurationSeconds = 30
	original := ctx.Candidates[0].Sets[0]
	if original.Exercise != "Plank" || seconds != 45 || original.Completed != nil {
		t.Fatal("preview changed the original plan")
	}
}
