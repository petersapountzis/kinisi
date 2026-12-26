package coach

import (
	"bytes"
	_ "embed"
	"encoding/json"
	"errors"
	"fmt"
	"slices"
	"strings"
	"unicode/utf8"

	"github.com/petersapountzis/kinisi/internal/catalog"
	"github.com/petersapountzis/kinisi/internal/training"
)

//go:embed proposal.schema.json
var ProposalSchema string

type Action string

const (
	UpdatePlan Action = "update_plan"
	CreatePlan Action = "create_plan"
	Clarify    Action = "clarify"
	SafetyStop Action = "safety_stop"
	Error      Action = "error"
)

type Proposal struct {
	Version   int        `json:"version"`
	Action    Action     `json:"action"`
	PlanID    *int64     `json:"plan_id"`
	Date      *string    `json:"date"`
	Title     *string    `json:"title"`
	Exercises []Exercise `json:"exercises"`
	Message   string     `json:"message"`
	Warnings  []string   `json:"warnings"`
}

type Exercise struct {
	ExerciseID string `json:"exercise_id"`
	Sets       []Set  `json:"sets"`
}

type Set struct {
	Reps    *int     `json:"reps"`
	Seconds *int     `json:"seconds"`
	LoadKG  *float64 `json:"load_kg"`
}

type Context struct {
	Date       string
	Candidates []training.Plan
	Catalog    []catalog.Exercise
}

// ParseProposal returns a validated response and a detached plan preview.
// Clarifications, safety stops and errors have no preview.
func ParseProposal(data []byte, ctx Context) (Proposal, *training.Plan, error) {
	if len(data) > 64<<10 || !utf8.Valid(data) {
		return Proposal{}, nil, errors.New("invalid proposal size or encoding")
	}
	var shape wireShape
	if err := json.Unmarshal([]byte(ProposalSchema), &shape); err != nil {
		return Proposal{}, nil, err
	}
	// Check key presence and spelling before decoding. encoding/json alone
	// accepts duplicate and case-insensitive keys and silently drops nulls.
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.UseNumber()
	if err := shape.check(dec); err != nil {
		return Proposal{}, nil, err
	}
	var p Proposal
	if err := json.Unmarshal(data, &p); err != nil {
		return Proposal{}, nil, err
	}
	plan, err := p.validate(ctx)
	if err != nil {
		return Proposal{}, nil, err
	}
	return p, plan, nil
}

// All object properties in the strict schema are required. Scalar types
// are checked by decoding into Proposal, except for explicit nulls.
type wireShape struct {
	Type       json.RawMessage      `json:"type"`
	Properties map[string]wireShape `json:"properties"`
	Items      *wireShape           `json:"items"`
}

func (s wireShape) check(d *json.Decoder) error {
	token, err := d.Token()
	if err != nil {
		return err
	}
	switch token {
	case json.Delim('{'):
		if s.Properties == nil {
			return errors.New("unexpected object")
		}
		seen := make(map[string]bool)
		for d.More() {
			k, err := d.Token()
			if err != nil {
				return err
			}
			key, ok := k.(string)
			child, known := s.Properties[key]
			if !ok || !known || seen[key] {
				return fmt.Errorf("unknown or duplicate key %q", key)
			}
			seen[key] = true
			if err := child.check(d); err != nil {
				return fmt.Errorf("%s: %w", key, err)
			}
		}
		if len(seen) != len(s.Properties) {
			return errors.New("missing required field")
		}
	case json.Delim('['):
		if s.Items == nil {
			return errors.New("unexpected array")
		}
		for d.More() {
			if err := s.Items.check(d); err != nil {
				return err
			}
		}
	case nil:
		if !bytes.Contains(s.Type, []byte(`"null"`)) {
			return errors.New("unexpected null")
		}
		return nil
	default:
		return nil
	}
	_, err = d.Token()
	return err
}

func validText(s string, max int) bool { return len(s) <= max && strings.TrimSpace(s) != "" }

func (p Proposal) validate(ctx Context) (*training.Plan, error) {
	if p.Version != 1 || !validText(p.Message, 500) || len(p.Warnings) > 5 {
		return nil, errors.New("invalid version, message or warnings")
	}
	for _, w := range p.Warnings {
		if !validText(w, 200) {
			return nil, errors.New("invalid warning")
		}
	}
	plan := training.Plan{Kind: "strength", Status: "planned"}
	switch p.Action {
	case Clarify, SafetyStop, Error:
		if p.PlanID != nil || p.Date != nil || p.Title != nil || len(p.Exercises) != 0 {
			return nil, errors.New("unexpected plan data")
		}
		return nil, nil
	case CreatePlan:
		if p.PlanID != nil {
			return nil, errors.New("creation cannot specify a plan ID")
		}
	case UpdatePlan:
		if p.PlanID == nil || *p.PlanID <= 0 {
			return nil, errors.New("expected a positive plan ID")
		}
		matches := 0
		for _, candidate := range ctx.Candidates {
			if candidate.Date == ctx.Date && candidate.Status == "planned" {
				matches++
				plan = candidate
				plan.Sets = slices.Clone(candidate.Sets)
				for i := range plan.Sets {
					set := &plan.Sets[i]
					set.ExerciseID = copyTarget(set.ExerciseID)
					set.Reps = copyTarget(set.Reps)
					set.DurationSeconds = copyTarget(set.DurationSeconds)
					set.Weight = copyTarget(set.Weight)
					set.RIR = copyTarget(set.RIR)
					set.Completed = copyTarget(set.Completed)
				}
			}
		}
		if matches != 1 || plan.ID != *p.PlanID {
			return nil, errors.New("expected one matching planned session")
		}
	default:
		return nil, errors.New("unknown action")
	}
	if p.Date == nil || *p.Date != ctx.Date || p.Title == nil || !validText(*p.Title, 100) {
		return nil, errors.New("invalid proposal date or title")
	}
	plan.Date, plan.Title = *p.Date, *p.Title
	// Validate normalizes notes. Run it on a copy to preserve original metadata.
	check := plan
	check.Sets = slices.Clone(plan.Sets)
	if err := check.Validate(); err != nil {
		return nil, err
	}
	if len(p.Exercises) == 0 || len(p.Exercises) > 20 {
		return nil, errors.New("expected 1 to 20 exercises")
	}
	ids := make(map[string]bool, len(ctx.Catalog))
	for _, e := range ctx.Catalog {
		ids[e.ID] = true
	}
	for i, e := range p.Exercises {
		if !validText(e.ExerciseID, 200) || !ids[e.ExerciseID] || len(e.Sets) == 0 || len(e.Sets) > 10 {
			return nil, fmt.Errorf("invalid exercise or set count at index %d", i)
		}
		for j, s := range e.Sets {
			if (s.Reps == nil) == (s.Seconds == nil) ||
				s.Reps != nil && (*s.Reps <= 0 || *s.Reps > 1000) ||
				s.Seconds != nil && (*s.Seconds <= 0 || *s.Seconds > 3600) ||
				s.LoadKG != nil && (*s.LoadKG <= 0 || *s.LoadKG > 1000) {
				return nil, fmt.Errorf("invalid target at exercise %d set %d", i, j)
			}
		}
	}
	return &plan, nil
}

func copyTarget[T any](value *T) *T {
	if value == nil {
		return nil
	}
	target := *value
	return &target
}
