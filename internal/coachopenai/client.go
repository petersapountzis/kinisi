// Package coachopenai requests structured JSON from the OpenAI Responses API.
package coachopenai

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"os"
	"strings"
	"time"
	"unicode/utf8"
)

const maxResponse = 2 << 20

const PlannerModel = "gpt-6-luna"

// Error contains only safe, client-defined information.
type Error struct {
	Kind   Kind
	Status int // HTTP status for non-200 responses
}

type Kind string

const (
	Unconfigured  Kind = "client not configured"
	InvalidSchema Kind = "invalid schema"
	Refused       Kind = "request refused"
	Incomplete    Kind = "incomplete response"
	InvalidOutput Kind = "invalid structured output"
	RateLimited   Kind = "rate limited"
	Upstream      Kind = "upstream failure"
	Timeout       Kind = "request timed out"
	Canceled      Kind = "request canceled"
)

func (e *Error) Error() string { return "coachopenai: " + string(e.Kind) }

func (e *Error) Unwrap() error {
	switch e.Kind {
	case Canceled:
		return context.Canceled
	case Timeout:
		return context.DeadlineExceeded
	}
	return nil
}

type Client struct {
	key, model, url string
	http            *http.Client
}

// NewClient reads server configuration once.
func NewClient() (*Client, error) {
	return NewConfiguredClient(os.Getenv("OPENAI_API_KEY"), os.Getenv("KINISI_OPENAI_MODEL"))
}

// NewConfiguredClient accepts credentials explicitly, including a personal key from Keychain.
func NewConfiguredClient(key, model string) (*Client, error) {
	key, model = strings.TrimSpace(key), strings.TrimSpace(model)
	if key == "" || strings.ContainsAny(key, "\r\n") || model == "" {
		return nil, &Error{Kind: Unconfigured}
	}
	return &Client{key: key, model: model, url: "https://api.openai.com/v1/responses", http: &http.Client{
		Timeout:       60 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}}, nil
}

// Generate requests a single JSON object. Callers must validate proposal semantics.
func (c *Client) Generate(ctx context.Context, instructions, input string, schema json.RawMessage) (json.RawMessage, error) {
	if c == nil || c.http == nil {
		return nil, &Error{Kind: Unconfigured}
	}
	if !isObject(schema) {
		return nil, &Error{Kind: InvalidSchema}
	}
	request := map[string]any{
		"model": c.model, "instructions": instructions, "input": input, "store": false, "max_output_tokens": 4096,
		"text": map[string]any{"format": map[string]any{
			"type": "json_schema", "name": "proposal", "strict": true, "schema": schema,
		}},
	}
	if c.model == PlannerModel {
		// Keep Luna's default reasoning from consuming the draft's output budget.
		request["reasoning"] = map[string]string{"effort": "none"}
	}
	payload, err := json.Marshal(request)
	if err != nil {
		return nil, &Error{Kind: InvalidSchema}
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.url, bytes.NewReader(payload))
	if err != nil {
		return nil, &Error{Kind: Upstream}
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer "+c.key)
	resp, err := c.http.Do(req)
	if err != nil {
		return nil, requestError(ctx, err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		kind := Upstream
		if resp.StatusCode == http.StatusTooManyRequests {
			kind = RateLimited
		}
		return nil, &Error{Kind: kind, Status: resp.StatusCode}
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, maxResponse+1))
	if err != nil {
		return nil, requestError(ctx, err)
	}
	if len(body) > maxResponse {
		return nil, &Error{Kind: InvalidOutput}
	}
	return decode(body)
}

func requestError(ctx context.Context, err error) error {
	if ctx.Err() == context.Canceled || errors.Is(err, context.Canceled) {
		return &Error{Kind: Canceled}
	}
	if ctx.Err() == context.DeadlineExceeded || errors.Is(err, context.DeadlineExceeded) {
		return &Error{Kind: Timeout}
	}
	return &Error{Kind: Upstream}
}

func isObject(b []byte) bool {
	return utf8.Valid(b) && json.Valid(b) && bytes.HasPrefix(bytes.TrimSpace(b), []byte("{"))
}

func decode(body []byte) (json.RawMessage, error) {
	var response struct {
		Status string
		Error  json.RawMessage
		Output []struct {
			Type, Status string
			Content      []struct{ Type, Text string }
		}
	}
	if !utf8.Valid(body) || json.Unmarshal(body, &response) != nil {
		return nil, &Error{Kind: InvalidOutput}
	}
	if response.Status == "incomplete" {
		return nil, &Error{Kind: Incomplete}
	}
	if response.Status == "failed" || (response.Error != nil && string(response.Error) != "null") {
		return nil, &Error{Kind: Upstream}
	}
	if response.Status != "completed" {
		return nil, &Error{Kind: InvalidOutput}
	}
	var result json.RawMessage
	for _, item := range response.Output {
		if item.Type != "message" {
			continue
		}
		if item.Status != "" && item.Status != "completed" {
			return nil, &Error{Kind: Incomplete}
		}
		for _, part := range item.Content {
			if part.Type == "refusal" {
				return nil, &Error{Kind: Refused}
			}
			if part.Type != "output_text" || result != nil {
				return nil, &Error{Kind: InvalidOutput}
			}
			result = json.RawMessage(part.Text)
		}
	}
	if !isObject(result) {
		return nil, &Error{Kind: InvalidOutput}
	}
	return result, nil
}
