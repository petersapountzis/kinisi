package mobile

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"

	"github.com/petersapountzis/kinisi/internal/coach"
	"github.com/petersapountzis/kinisi/internal/store"
	"github.com/petersapountzis/kinisi/internal/web"
)

type testGenerator func(string, json.RawMessage) string

func (f testGenerator) Generate(_ context.Context, _, input string, schema json.RawMessage) (json.RawMessage, error) {
	return []byte(f(input, schema)), nil
}

const requestJSON = `{"conversation":[{"prompt":"Train tomorrow","reply":"Easy session","drafts":[{"date":"2027-01-05","kind":"run","title":"Recovery jog"}]}],"prompt":"45 minute upper body workout plus my Sunday run","today":"2027-01-04","weekly_goals":{"lifts":3,"runs":2,"miles":12},"history":[{"date":"2026-12-08","kind":"strength","sets":[{"exercise":"Bench Press","reps":8,"weight":135,"unit":"lb"}]}],"upcoming":[{"date":"2027-01-10","kind":"run","title":"Long run"}]}`
const scheduleJSON = `{"action":"propose","message":"Based on your recent sets","sessions":[{"date":"2027-01-04","title":"Strength","kind":"strength","notes":"Rest 90s","exercises":[{"exercise_id":"364","sets":3,"reps":8,"seconds":null,"weight":50,"unit":"lb"},{"exercise_id":"369","sets":1,"reps":null,"seconds":30,"weight":null,"unit":"kg"}]},{"date":"2027-01-08","title":"Easy run","kind":"run","notes":"30 minutes easy","exercises":[]}]}`

func TestHistoryPlanner(t *testing.T) {
	calls := 0
	output := scheduleJSON
	generator := testGenerator(func(input string, schema json.RawMessage) string {
		calls++
		for _, field := range []string{"Train tomorrow", "Easy session", "Recovery jog", "45 minute", "Long run", `"weight":135`, `"lifts":3`, `"364":"Leg Curl"`} {
			if !strings.Contains(input, field) {
				t.Errorf("provider missing %s", field)
			}
		}
		if string(schema) != coach.ScheduleSchema || strings.Contains(input, "private") {
			t.Fatal("invalid provider contract")
		}
		return output
	})
	send := func(body string, ok bool) []byte {
		t.Helper()
		data, err := generateWorkouts(body, generator)
		if (err == nil) != ok {
			t.Fatalf("unexpected response: %s %v", data, err)
		}
		return []byte(data)
	}
	if _, err := GenerateWorkouts("", requestJSON); err == nil {
		t.Fatal("missing key")
	}
	for _, bad := range []string{strings.Replace(requestJSON, "12-08", "12-07", 1), strings.Replace(requestJSON, "01-10", "01-11", 1), strings.Replace(requestJSON, `"weight":135`, `"notes":"secret"`, 1), requestJSON + "{}"} {
		send(bad, false)
	}
	if calls != 0 {
		t.Fatal("invalid request reached provider")
	}
	var result coach.Drafts
	if err := json.Unmarshal(send(requestJSON, true), &result); err != nil || len(result.Plans) != 2 {
		t.Fatal(result, err)
	}
	p := result.Plans[0]
	if p.ID != 0 || p.Status != "planned" || len(p.Sets) != 4 || p.Sets[0].Exercise != "Leg Curl" || *p.Sets[0].Completed || *p.Sets[3].DurationSeconds != 30 {
		t.Fatal(p)
	}
	db, err := store.Open(filepath.Join(t.TempDir(), "training.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	api := web.Handler(db)
	for _, plan := range result.Plans {
		data, _ := json.Marshal(plan)
		res := httptest.NewRecorder()
		api.ServeHTTP(res, httptest.NewRequest("POST", "/api/plans", bytes.NewReader(data)))
		if res.Code != 201 {
			t.Fatal(res.Body.String())
		}
	}
	plans, err := db.Plans(context.Background(), "2027-01-04", "2027-01-10")
	if err != nil || len(plans) != 2 {
		t.Fatal(plans, err)
	}
	for _, change := range [][2]string{{"364", "invalid"}, {"2027-01-04", "2026-12-30"}, {`"sets":3`, `"sets":0`}, {`"seconds":null`, `"seconds":55`}, {`"propose"`, `"safety_stop"`}, {`"kind":"strength"`, `"kind":"run"`}, {`"kind":"strength"`, `"id":1,"kind":"strength"`}} {
		output = strings.Replace(scheduleJSON, change[0], change[1], 1)
		send(requestJSON, false)
	}
	for _, action := range []string{"clarify", "safety_stop"} {
		output = `{"action":"` + action + `","message":"No draft","sessions":[]}`
		if !bytes.Contains(send(requestJSON, true), []byte(`"plans":[]`)) {
			t.Fatal("unexpected plan")
		}
	}
}

func TestPlannerPersonalKey(t *testing.T) {
	original := http.DefaultTransport
	defer func() { http.DefaultTransport = original }()
	const key = "sk-synthetic-planner-test"
	t.Setenv("KINISI_OPENAI_MODEL", "server-only")
	status := 200
	output := scheduleJSON
	http.DefaultTransport = fakeTransport(func(r *http.Request) (*http.Response, error) {
		if r.Method != "POST" || r.URL.String() != "https://api.openai.com/v1/responses" || r.Header.Get("Authorization") != "Bearer "+key {
			t.Fatal("unexpected API destination or authorization")
		}
		body, err := io.ReadAll(r.Body)
		var payload struct {
			Model     string
			Store     *bool
			MaxTokens int `json:"max_output_tokens"`
			Reasoning struct{ Effort string }
			Text      struct {
				Format struct {
					Type   string
					Strict bool
					Schema json.RawMessage
				}
			}
		}
		if err != nil || bytes.Contains(body, []byte(key)) || json.Unmarshal(body, &payload) != nil {
			t.Fatal("invalid request payload")
		}
		if payload.Model != "gpt-6-luna" || payload.Reasoning.Effort != "none" {
			t.Fatal("expected Luna with reasoning disabled")
		}
		format := payload.Text.Format
		var schema bytes.Buffer
		if payload.Store == nil || *payload.Store || payload.MaxTokens != 4096 ||
			format.Type != "json_schema" || !format.Strict || json.Compact(&schema, []byte(coach.ScheduleSchema)) != nil ||
			!bytes.Equal(format.Schema, schema.Bytes()) {
			t.Fatal("unexpected storage, token limit or schedule schema")
		}
		text, _ := json.Marshal(output)
		result := `{"status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":` + string(text) + `}]}]}`
		if status != 200 {
			result = key
		}
		return &http.Response{StatusCode: status, Body: io.NopCloser(strings.NewReader(result))}, nil
	})
	data, err := GenerateWorkouts(key, requestJSON)
	if err != nil || strings.Contains(data, key) || !strings.Contains(data, "Leg Curl") {
		t.Fatal("invalid draft", err)
	}
	for _, action := range []string{"clarify", "safety_stop"} {
		output = `{"action":"` + action + `","message":"No draft","sessions":[]}`
		data, err = GenerateWorkouts(key, requestJSON)
		var reply coach.Drafts
		if err != nil || json.Unmarshal([]byte(data), &reply) != nil || reply.Action != action || len(reply.Plans) != 0 {
			t.Fatalf("expected %s without drafts", action)
		}
	}
	for _, status = range []int{401, 429, 500} {
		data, err = GenerateWorkouts(key, requestJSON)
		if err == nil || data != "" || strings.Contains(err.Error(), key) {
			t.Fatal("unsafe provider error")
		}
	}
}

func TestCoachUsesLocalProgression(t *testing.T) {
	reps, load, failure := 8, 135.0, 0
	row := workoutTarget{Exercise: "Bench", Reps: &reps, Weight: &load, Unit: "lb"}
	targets := func() []loadTarget {
		return nextSets([]sessionContext{{Date: "2026-12-20", Sets: []workoutTarget{row, row}}})["bench"]
	}
	if got := targets(); len(got) != 2 || got[0] != (loadTarget{6, 145, "lb"}) {
		t.Fatal(got)
	}
	row.RIR = &failure
	if got := targets(); len(got) != 2 || got[0].Weight != 135 {
		t.Fatal(got)
	}
	row.RIR = nil
	row.Hold = true
	if got := targets(); len(got) != 0 {
		t.Fatal(got)
	}
	row.Hold = false
	row.Unit = "kg"
	if got := targets(); len(got) != 2 || got[0].Weight != 135 || got[0].Unit != "kg" {
		t.Fatal(got)
	}
}
