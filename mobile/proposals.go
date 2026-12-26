package mobile

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"reflect"
	"strings"
	"time"

	"github.com/petersapountzis/kinisi/internal/coach"
	"github.com/petersapountzis/kinisi/internal/training"
)

type approval struct {
	id       string
	input    coach.Request
	snapshot []training.Plan
	raw      []byte
}

type review struct {
	Proposal coach.Proposal    `json:"proposal"`
	Original *coach.Proposal   `json:"original"`
	Names    map[string]string `json:"names"`
	Ticket   string            `json:"ticket"`
}

func (v review) encode() (string, error) {
	data, err := json.Marshal(v)
	return string(data), err
}

var unavailable = errors.New("cannot prepare a valid proposal")

// PreviewProposal is called only by the explicit send button.
func (e *Engine) PreviewProposal(origin, token, today, prompt string, consent bool) (string, error) {
	client := &http.Client{Timeout: 70 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	return e.preview(client, origin, token, today, prompt, consent)
}

func (e *Engine) preview(client *http.Client, origin, token, today, prompt string, consent bool) (string, error) {
	u, err := url.Parse(origin)
	if err != nil || u.Scheme != "https" || u.Host == "" || u.User != nil || u.RawQuery != "" || u.Fragment != "" || (u.Path != "" && u.Path != "/") || token == "" || !consent || strings.TrimSpace(prompt) == "" || len(prompt) > 2000 {
		return "", unavailable
	}
	input := coach.Request{Prompt: prompt, Date: coach.LocalDate(today, prompt), Confirmed: true}
	e.mu.Lock()
	e.pending = nil
	if e.db == nil {
		e.mu.Unlock()
		return "", errClosed
	}
	plans, err := e.db.Plans(context.Background(), input.Date, input.Date)
	e.mu.Unlock()
	if err != nil {
		return "", err
	}
	original := input.Select(plans)
	if notice := input.Screen(); notice != nil {
		return review{Proposal: *notice}.encode()
	}
	ctx, err := input.Context()
	if err != nil {
		return review{Proposal: coach.Notice(coach.Clarify, "Choose a plan with distinct catalog exercises and complete set targets.")}.encode()
	}
	data, err := json.Marshal(input)
	if err != nil {
		return "", err
	}
	req, err := http.NewRequest("POST", "https://"+u.Host+"/api/coach/proposals", bytes.NewReader(data))
	if err != nil {
		return "", unavailable
	}
	req.Header.Set("Authorization", "Bearer "+token)
	req.Header.Set("Content-Type", "application/json")
	res, err := client.Do(req)
	if err != nil {
		return "", unavailable
	}
	defer res.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(res.Body, (64<<10)+1))
	if err != nil {
		return "", unavailable
	}
	p, plan, err := input.Review(raw, original)
	if err != nil || res.StatusCode != 200 && p.Action != coach.Error {
		return "", unavailable
	}
	v := review{Proposal: p, Original: input.Original, Names: map[string]string{}}
	for _, ex := range ctx.Catalog {
		v.Names[ex.ID] = ex.Name
	}
	if plan != nil {
		var nonce [16]byte
		if _, err := rand.Read(nonce[:]); err != nil {
			return "", err
		}
		v.Ticket = fmt.Sprintf("%x", nonce)
		e.mu.Lock()
		e.pending = &approval{v.Ticket, input, plans, raw}
		e.mu.Unlock()
	}
	return v.encode()
}

// ConfirmProposal consumes the local preview once. Hold the engine's exclusive
// lock across comparison and dispatch to exclude concurrent plan edits.
func (e *Engine) ConfirmProposal(ticket string) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	a := e.pending
	if e.db == nil || a == nil || ticket != a.id {
		return unavailable
	}
	e.pending = nil
	plans, err := e.db.Plans(context.Background(), a.input.Date, a.input.Date)
	if err != nil || !reflect.DeepEqual(plans, a.snapshot) {
		return unavailable
	}
	input := a.input
	input.Original = nil
	original := input.Select(plans)
	_, plan, err := input.Review(a.raw, original)
	if err != nil || plan == nil {
		return unavailable
	}
	method, path := "POST", "/api/plans"
	if plan.ID != 0 {
		method, path = "PUT", fmt.Sprintf("/api/plans/%d", plan.ID)
	} else {
		for _, p := range plans {
			if p.Title == plan.Title && p.Status == "planned" && reflect.DeepEqual(p.Sets, plan.Sets) {
				return unavailable
			}
		}
	}
	data, err := json.Marshal(plan)
	if err != nil {
		return err
	}
	_, err = e.request(method, path, string(data))
	return err
}
