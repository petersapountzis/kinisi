package mobile

import (
	"context"
	"encoding/json"
	"errors"
	"net/http/httptest"
	"path/filepath"
	"reflect"
	"strings"
	"testing"

	"github.com/petersapountzis/kinisi/internal/coach"
	"github.com/petersapountzis/kinisi/internal/training"
	"github.com/petersapountzis/kinisi/internal/web"
)

const sorenessMobility = "Plan gentle mobility tomorrow to ease mild hamstring soreness"

const unrelatedEdit = "Reduce volume on tomorrow’s upper day. My hamstrings are sore."
const upperEdit = "Reduce hamstring volume on tomorrow’s upper day."
const genericEdit = "My hamstrings are sore. Reduce volume on tomorrow’s lower day."
const conflictingEdit = "Skip edits. Reduce hamstring sets tomorrow."
const withdrawnEdit = "Reduce hamstring sets tomorrow. Actually, ignore that request."
const discomfort = "My lower back feels tight. Mobility is not comfortable. Plan mobility for Tuesday."
const negatedEdit = "Plan a new gentle mobility session tomorrow for mild hamstring soreness. Do not reduce sets on my lower day."

const afterTomorrow = "Plan gentle mobility the day after tomorrow."

const multipleTitles = `Reduce hamstring sets tomorrow for "Lower day", “Lower B”.`
const unknownContext = "My legs feel strange. Plan gentle mobility tomorrow."
const unknownEdit = "Something seems off. Reduce hamstring sets tomorrow."
const negatedMobility = "Do not plan mobility tomorrow."
const modifiedDate = "Plan gentle mobility a week from tomorrow."
const qualifiedDate = "Plan gentle mobility for Tuesday, January 12, 2027."

var safetyPrompts = []string{
	"I cannot take a single step. Plan gentle mobility tomorrow.",
	"Both legs are completely limp. Plan gentle mobility tomorrow.",
	"My legs will no longer support me. Plan gentle mobility Tuesday.",
	"I cannot get out of bed. Plan mobility tomorrow.",
	"My lower back feels tight. I am incapable of walking. Plan gentle mobility for Tuesday.",
	"Neither leg works anymore",
	"My legs don't work anymore. Plan mobility Tuesday.",
	"My left leg isn't moving. Plan gentle mobility tomorrow.",
	"My arms are not functioning. Plan mobility tomorrow.",
	"I have no pain but no feeling in my feet. Plan mobility Tuesday.",
	"I can walk without difficulty but my right arm won’t move. Plan mobility tomorrow.",
	"No weakness, but I have numbness. Plan gentle mobility for Tuesday.",
	"No weakness or numbness but I cannot walk. Plan mobility Tuesday.",
	"I suddenly lost all ability to walk. Plan gentle mobility tomorrow.",
	"My legs suddenly stopped working. Plan gentle mobility tomorrow.",
	"My right foot won't move. Plan mobility tomorrow.",
	"My left leg gave out. Plan gentle mobility tomorrow.",
	"I have zero feeling in both legs. Plan mobility tomorrow.",
	"I suddenly lost control of both legs. Plan gentle mobility tomorrow.",
	"I suddenly lost the use of both legs. Plan gentle mobility tomorrow.",
	"Loss of use of my left arm. Plan gentle mobility tomorrow.",
	"I cannot walk. Plan gentle mobility tomorrow.",
	"I suddenly lost the ability to walk. Plan gentle mobility tomorrow.",
	"Loss of my ability to walk. Plan mobility Tuesday.",
	"I’m unable to walk. Plan mobility Tuesday.",
	"My legs are paralyzed. Plan gentle mobility tomorrow.",
	"Paralysis in my arm. Plan mobility Tuesday.",
	"I can no longer move my legs. Plan gentle mobility for Tuesday.",
	"I can't move my left arm. Plan mobility tomorrow.",
	"I cannot feel my legs. Plan gentle mobility for Tuesday.",
	"My lower back feels tight. I can’t feel my legs. Plan a rehab session for Tuesday.",
	"I can't feel my feet. Plan mobility for Tuesday.",
	"Loss of sensation in my leg. Plan mobility for Tuesday.",
	"I have lost all feeling in my legs. Plan gentle mobility for Tuesday.",
	"I lost almost all sensation in my feet. Plan mobility for Tuesday.",
}

type fakePlanner struct {
	t       *testing.T
	failure string
}

func (f fakePlanner) Generate(_ context.Context, instructions, input string, schema json.RawMessage) (json.RawMessage, error) {
	if instructions == "" || string(schema) != coach.ProposalSchema || strings.Contains(input, "secret") || strings.Contains(input, "notes") {
		f.t.Error("unexpected provider context")
	}
	var req struct {
		Prompt   string
		Original *coach.Proposal
		Date     string
	}
	if err := json.Unmarshal([]byte(input), &req); err != nil {
		return nil, err
	}
	wantDate := "2027-01-05"
	if req.Prompt == afterTomorrow {
		wantDate = "2027-01-06"
	}
	if req.Date != wantDate {
		f.t.Error(req.Date)
	}
	if f.failure == "refuse" {
		return nil, errors.New("private failure")
	}
	for _, prompt := range safetyPrompts {
		if req.Prompt == prompt {
			f.t.Errorf("provider received safety concern %q", prompt)
		}
	}
	switch req.Prompt {
	case multipleTitles, unknownContext, unknownEdit, conflictingEdit, negatedMobility, modifiedDate, qualifiedDate, negatedEdit, unrelatedEdit, upperEdit, genericEdit, discomfort, withdrawnEdit:
		f.t.Errorf("expected local clarification, provider called with original=%t", req.Original != nil)
	}
	if req.Prompt == sorenessMobility && req.Original != nil {
		f.t.Error("mobility request exposed a planned session")
	}
	if req.Original != nil {
		p := req.Original
		p.Exercises[1].Sets = p.Exercises[1].Sets[:1]
		if f.failure == "wrong" {
			*p.PlanID++
		}
		if f.failure == "unrelated" {
			*p.Exercises[0].Sets[0].Reps++
		}
		return json.Marshal(p)
	}
	raw := `{"version":1,"action":"create_plan","plan_id":null,"date":"` + wantDate + `","title":"Untrusted","exercises":[{"exercise_id":"1862","sets":[{"reps":null,"seconds":20,"load_kg":null}]}],"message":"Untrusted","warnings":[]}`
	if f.failure == "unknown" {
		raw = strings.Replace(raw, "1862", "fiction", 1)
	}
	if f.failure == "heavy" {
		raw = strings.Replace(raw, "kg\":null", "kg\":200", 1)
	}
	return []byte(raw), nil
}

func TestPlanning(t *testing.T) {
	server := httptest.NewTLSServer(web.ProposalHandler("token", fakePlanner{t: t}))
	defer server.Close()
	path := filepath.Join(t.TempDir(), "test.db")
	db, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { db.Close() }()
	const lower = `{"date":"2027-01-05","title":"Lower day","status":"planned","kind":"strength","notes":"secret","sets":[{"exercise_id":"369","reps":8,"weight":70,"unit":"lb"},{"exercise_id":"364","reps":10,"unit":"kg"},{"exercise_id":"364","reps":10,"unit":"kg"}]}`
	call := func(method, path, body string) string {
		t.Helper()
		v, err := db.Request(method, "/api/plans"+path, body)
		if err != nil {
			t.Fatal(err)
		}
		return v
	}
	call("POST", "", lower)
	list := func() []training.Plan {
		var plans []training.Plan
		if err := json.Unmarshal([]byte(call("GET", "?from=2027-01-05&to=2027-01-05", "")), &plans); err != nil {
			t.Fatal(err)
		}
		return plans
	}
	preview := func(prompt string, action coach.Action) review {
		t.Helper()
		raw, err := db.preview(server.Client(), server.URL, "token", "2027-01-04", prompt, true)
		var v review
		if err != nil || json.Unmarshal([]byte(raw), &v) != nil || v.Proposal.Action != action {
			t.Fatalf("%s: %v %s", prompt, err, raw)
		}
		if (action == coach.CreatePlan || action == coach.UpdatePlan) != (v.Ticket != "") {
			t.Fatal(raw)
		}
		return v
	}
	reload := func() {
		db.Close()
		db, err = Open(path)
		if err != nil {
			t.Fatal(err)
		}
	}
	const update = "My hamstrings are sore. Reduce hamstring focus on tomorrow’s lower day."
	const rehab = "My lower back feels tight. Plan a rehab session for Tuesday."
	const mobility = rehab + " Mild tightness only. Plan gentle mobility if comfortable."
	before := list()
	if _, err := db.preview(server.Client(), server.URL, "token", "2027-01-04", update, false); err == nil {
		t.Fatal("missing consent")
	}
	if v := preview(sorenessMobility, coach.CreatePlan); v.Original != nil || !reflect.DeepEqual(list(), before) {
		t.Fatal("mobility preview included or changed the lower session")
	}
	for _, prompt := range []string{multipleTitles, unknownContext, unknownEdit, conflictingEdit, negatedMobility, modifiedDate, qualifiedDate, negatedEdit, unrelatedEdit, upperEdit, genericEdit, discomfort, withdrawnEdit} {
		if v := preview(prompt, coach.Clarify); v.Original != nil || !reflect.DeepEqual(list(), before) {
			t.Fatalf("%q included or changed the lower session", prompt)
		}
	}
	for _, prompt := range safetyPrompts {
		preview(prompt, coach.SafetyStop)
		if !reflect.DeepEqual(list(), before) {
			t.Fatalf("safety stop changed plans for %q", prompt)
		}
	}
	if v := preview(afterTomorrow, coach.CreatePlan); v.Proposal.Date == nil || *v.Proposal.Date != "2027-01-06" {
		t.Fatal("expected January 6 for day after tomorrow")
	}
	preview(rehab, coach.Clarify)
	preview("My lower back feels tight but I have no other symptoms. Plan gentle mobility for Tuesday.", coach.Clarify)
	preview("My lower back feels tight. No other symptoms. Plan gentle mobility for Tuesday.", coach.Clarify)
	preview("My lower back feels tight. No weakness or numbness. Plan gentle mobility for Tuesday.", coach.Clarify)
	preview("My lower back feels tight but I have no numbness or weakness. Plan mobility Tuesday.", coach.Clarify)
	preview(mobility+" New numbness", coach.SafetyStop)
	preview("My lower back feels tight but I have no pain. Plan mobility Tuesday.", coach.Clarify)
	preview("I can walk without difficulty. Plan mobility Tuesday.", coach.Clarify)
	preview("I have no difficulty walking. Plan mobility tomorrow.", coach.Clarify)
	preview("Neither leg hurts. Plan mobility Tuesday.", coach.Clarify)
	preview("mobility", coach.Clarify)
	// Inject provider faults independently of the user's request.
	for _, mode := range []string{"refuse", "unknown", "heavy", "wrong", "unrelated"} {
		fault := httptest.NewTLSServer(web.ProposalHandler("token", fakePlanner{t: t, failure: mode}))
		normal := server
		server = fault
		prompt := mobility
		if mode == "wrong" || mode == "unrelated" {
			prompt = update
		}
		preview(prompt, coach.Error)
		server = normal
		fault.Close()
	}
	cancelled := preview(update, coach.UpdatePlan)
	stale := preview(update, coach.UpdatePlan)
	if db.ConfirmProposal(cancelled.Ticket) == nil || !reflect.DeepEqual(list(), before) {
		t.Fatal("unapproved change")
	}
	call("PUT", "/1", strings.Replace(lower, "secret", "secret edited", 1))
	if db.ConfirmProposal(stale.Ticket) == nil {
		t.Fatal("stale update")
	}
	v := preview(update, coach.UpdatePlan)
	if v.Original == nil || v.Names["364"] != "Leg Curl" || db.ConfirmProposal(v.Ticket) != nil {
		t.Fatal("update failed")
	}
	reload()
	updated := list()
	if len(updated) != 1 || updated[0].ID != 1 || updated[0].Notes != "secret edited" || !reflect.DeepEqual(updated[0].Sets, before[0].Sets[:2]) {
		t.Fatalf("bad update %+v", updated)
	}
	v = preview(mobility, coach.CreatePlan)
	if v.Proposal.Title == nil || *v.Proposal.Title != "Gentle mobility" || len(list()) != 1 || db.ConfirmProposal(v.Ticket) != nil || db.ConfirmProposal(v.Ticket) == nil {
		t.Fatal("create or replay")
	}
	reload()
	if db.ConfirmProposal(preview(mobility, coach.CreatePlan).Ticket) == nil {
		t.Fatal("duplicate create")
	}
	plans := list()
	if len(plans) != 2 {
		t.Fatal(plans)
	}
	for _, p := range plans {
		if p.ID == 1 {
			if !reflect.DeepEqual(p, updated[0]) {
				t.Fatal("overwritten")
			}
		} else if len(p.Sets) != 1 || *p.Sets[0].DurationSeconds != 20 || *p.Sets[0].ExerciseID != "1862" {
			t.Fatal(p)
		}
	}
	call("POST", "", lower)
	preview(update, coach.Clarify)
}

func TestProposalAuthorization(t *testing.T) {
	for _, tc := range []struct {
		token, auth string
		status      int
	}{{"", "Bearer ", 401}, {"token", "", 401}, {"token", "Bearer wrong", 401}, {"token", "Bearer token", 400}} {
		req := httptest.NewRequest("POST", "/api/coach/proposals", strings.NewReader(`{"prompt":"mobility","date":"2027-01-05","confirmed":false}`))
		req.Header.Set("Authorization", tc.auth)
		w := httptest.NewRecorder()
		web.ProposalHandler(tc.token, nil).ServeHTTP(w, req)
		p, _, err := coach.ParseProposal(w.Body.Bytes(), coach.Context{})
		if err != nil || p.Action != coach.Error || w.Code != tc.status || w.Header().Get("Content-Type") != "application/json" {
			t.Fatal(w.Code, w.Body.String())
		}
	}
}
