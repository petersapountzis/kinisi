// Package garmin communicates with the Garmin Connect Personal API.
package garmin

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
)

const apiBase = "https://personal.connectapi.garmin.com"
const tokenPath = "/personalapitoken-service/personal-api/personal-api-key/token"
const activitiesPath = "/activitylist-service/activities/search/activities"
const maxResponse = 8 << 20

type Client struct {
	http *http.Client
	base string
}

func NewClient() *Client {
	return &Client{http: &http.Client{Timeout: 30 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}, base: apiBase}
}

type ActivityType struct {
	Key string `json:"typeKey"`
}
type Activity struct {
	ID            int64        `json:"activityId"`
	Name          string       `json:"activityName"`
	Type          ActivityType `json:"activityType"`
	StartLocal    string       `json:"startTimeLocal"`
	StartGMT      string       `json:"startTimeGMT"`
	Distance      *float64     `json:"distance"`
	Duration      *float64     `json:"duration"`
	AverageHR     *float64     `json:"averageHR"`
	MaxHR         *float64     `json:"maxHR"`
	ElevationGain *float64     `json:"elevationGain"`
}

// APIError intentionally excludes response bodies and headers, which may contain sensitive data.
type APIError struct{ Status int }

func (e *APIError) Error() string { return fmt.Sprintf("garmin API returned HTTP %d", e.Status) }

// Token exchanges the personal key for a short-lived access token.
func (c *Client) Token(ctx context.Context, key string) (string, error) {
	key = strings.TrimSpace(key)
	if key == "" || strings.ContainsAny(key, "\r\n") {
		return "", errors.New("missing or invalid Garmin key")
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.base+tokenPath, nil)
	if err != nil {
		return "", err
	}
	req.Header.Set("Authorization", "ApiKey "+key)
	req.Header.Set("Accept", "*/*")
	resp, err := c.http.Do(req)
	if err != nil {
		return "", fmt.Errorf("request Garmin token: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return "", &APIError{Status: resp.StatusCode}
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, 65537))
	if err != nil {
		return "", err
	}
	if len(body) > 65536 {
		return "", errors.New("Garmin token response too large")
	}
	token := strings.TrimSpace(string(body))
	if token == "" || strings.ContainsAny(token, "\r\n") {
		return "", errors.New("invalid Garmin token response")
	}
	return token, nil
}

// Activities retrieves one page; callers decide pagination and synchronization policy.
func (c *Client) Activities(ctx context.Context, token string, start, limit int, from, to string) ([]Activity, error) {
	if strings.TrimSpace(token) == "" || strings.ContainsAny(token, "\r\n") {
		return nil, errors.New("missing or invalid Garmin token")
	}
	if start < 0 || limit < 1 || limit > 100 {
		return nil, errors.New("invalid activity page")
	}
	params := url.Values{"start": {strconv.Itoa(start)}, "limit": {strconv.Itoa(limit)}}
	if from != "" || to != "" {
		if _, err := time.Parse("2006-01-02", from); err != nil {
			return nil, errors.New("invalid start date")
		}
		if _, err := time.Parse("2006-01-02", to); err != nil || to < from {
			return nil, errors.New("invalid end date")
		}
		params.Set("startDate", from)
		params.Set("endDate", to)
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.base+activitiesPath+"?"+params.Encode(), nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Authorization", "Bearer "+token)
	req.Header.Set("Accept", "application/json")
	resp, err := c.http.Do(req)
	if err != nil {
		return nil, fmt.Errorf("request Garmin activities: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, &APIError{Status: resp.StatusCode}
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, maxResponse+1))
	if err != nil {
		return nil, err
	}
	if len(body) > maxResponse {
		return nil, errors.New("Garmin activity response too large")
	}
	var activities []Activity
	if err = json.Unmarshal(body, &activities); err != nil {
		return nil, fmt.Errorf("decode Garmin activities: %w", err)
	}
	return activities, nil
}
