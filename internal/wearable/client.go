// Package wearable adapts OAuth workout feeds to Kinisi's activity format.
package wearable

import (
	"context"
	"crypto/sha256"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"github.com/petersapountzis/kinisi/internal/garmin"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

var ErrCredentials = errors.New("replace the access token and check workout permissions")

var ErrNetwork = errors.New("could not reach activity service")

type feed struct {
	endpoint, cursor string
	namespace        int64
}

var feeds = map[string]feed{
	"Fitbit": {"https://health.googleapis.com/v4/users/me/dataTypes/exercise/dataPoints", "pageToken", 1},
	"WHOOP":  {"https://api.prod.whoop.com/developer/v2/activity/workout", "nextToken", 2},
}

type page struct {
	NextPageToken string
	Next          string `json:"next_token"`
	Records       []struct {
		ID         string
		Sport      string `json:"sport_name"`
		Start, End time.Time
		Offset     string `json:"timezone_offset"`
		Score      struct {
			Distance *float64 `json:"distance_meter"`
			Gain     *float64 `json:"altitude_gain_meter"`
			Average  *float64 `json:"average_heart_rate"`
			Max      *float64 `json:"max_heart_rate"`
		}
	}
	DataPoints []struct {
		Name     string
		Exercise struct {
			ExerciseType, DisplayName, ActiveDuration string
			Interval                                  struct {
				StartTime, EndTime time.Time
				StartUtcOffset     string
			}
			MetricsSummary struct {
				DistanceMillimeters, ElevationGainMillimeters *float64
				Average                                       *float64 `json:"averageHeartRateBeatsPerMinute,string"`
			}
		}
	}
}

func Fetch(ctx context.Context, provider, token string) ([]garmin.Activity, error) {
	f, ok := feeds[provider]
	if !ok || strings.TrimSpace(token) == "" || strings.ContainsAny(token, "\r\n") {
		return nil, errors.New("invalid activity provider or token")
	}
	client := &http.Client{Timeout: 30 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	return f.fetch(ctx, client, provider, token)
}

func (f feed) fetch(ctx context.Context, c *http.Client, provider, token string) ([]garmin.Activity, error) {
	var all []garmin.Activity
	seen := map[string]bool{}
	params := url.Values{}
	for i := 0; i < 500; i++ {
		req, err := http.NewRequestWithContext(ctx, "GET", f.endpoint+"?"+params.Encode(), nil)
		if err != nil {
			return nil, errors.New("invalid activity request")
		}
		req.Header.Set("Authorization", "Bearer "+token)
		resp, err := c.Do(req)
		if err != nil {
			return nil, ErrNetwork
		}
		var p page
		body, err := io.ReadAll(io.LimitReader(resp.Body, 8<<20))
		resp.Body.Close()
		if resp.StatusCode == 401 || resp.StatusCode == 403 {
			return nil, ErrCredentials
		}
		if resp.StatusCode != 200 {
			return nil, fmt.Errorf("activity service returned HTTP %d", resp.StatusCode)
		}
		if err != nil || json.Unmarshal(body, &p) != nil {
			return nil, errors.New("invalid activity response")
		}
		items, next, err := f.convert(provider, p)
		if err != nil {
			return nil, err
		}
		all = append(all, items...)
		if next == "" {
			return all, nil
		}
		if seen[next] {
			return nil, errors.New("repeated activity page")
		}
		seen[next] = true
		params.Set(f.cursor, next)
	}
	return nil, errors.New("activity history exceeds page limit")
}

func meters(v *float64) *float64 {
	if v == nil {
		return nil
	}
	m := *v / 1000
	return &m
}

func (f feed) convert(provider string, p page) ([]garmin.Activity, string, error) {
	var out []garmin.Activity
	invalid := errors.New("invalid workout data")
	add := func(id, name, sport string, start, end time.Time, offset time.Duration, a garmin.Activity) error {
		if id == "" || start.IsZero() || !end.After(start) || offset > 24*time.Hour || offset < -24*time.Hour {
			return invalid
		}
		// Keep IDs exact in JavaScript and separate from ordinary Garmin IDs.
		digest := sha256.Sum256([]byte(id))
		a.ID = f.namespace<<51 | int64(binary.BigEndian.Uint64(digest[:8])&((1<<51)-1))
		kind := strings.ReplaceAll(strings.ToLower(sport), " ", "_")
		switch kind {
		case "weightlifting", "weight_lifting", "weight_training", "strength_trainer", "functional_strength_training":
			kind = "strength_training"
		case "run", "track_run", "trail_run", "treadmill", "ultra_running":
			kind = "running"
		}
		if name == "" {
			name = strings.ReplaceAll(strings.ToLower(sport), "_", " ")
		}
		a.Name = provider + " · " + name
		a.Type.Key = kind
		a.StartGMT = start.UTC().Format(time.DateTime)
		a.StartLocal = start.UTC().Add(offset).Format(time.DateTime)
		if a.Duration == nil {
			d := end.Sub(start).Seconds()
			a.Duration = &d
		}
		out = append(out, a)
		return nil
	}
	if provider == "WHOOP" {
		if p.Records == nil {
			return nil, "", invalid
		}
		for _, r := range p.Records {
			zone, err := time.Parse("Z07:00", r.Offset)
			if err != nil {
				return nil, "", invalid
			}
			_, seconds := zone.Zone()
			s := r.Score
			if err := add(r.ID, r.Sport, r.Sport, r.Start, r.End, time.Duration(seconds)*time.Second, garmin.Activity{Distance: s.Distance, ElevationGain: s.Gain, AverageHR: s.Average, MaxHR: s.Max}); err != nil {
				return nil, "", err
			}
		}
		return out, p.Next, nil
	}
	for _, r := range p.DataPoints {
		e := r.Exercise
		t, m := e.Interval, e.MetricsSummary
		offset, err := time.ParseDuration(t.StartUtcOffset)
		if err != nil {
			return nil, "", invalid
		}
		a := garmin.Activity{Distance: meters(m.DistanceMillimeters), ElevationGain: meters(m.ElevationGainMillimeters), AverageHR: m.Average}
		if e.ActiveDuration != "" {
			d, err := time.ParseDuration(e.ActiveDuration)
			if err != nil || d < 0 {
				return nil, "", invalid
			}
			seconds := d.Seconds()
			a.Duration = &seconds
		}
		if err := add(r.Name, e.DisplayName, e.ExerciseType, t.StartTime, t.EndTime, offset, a); err != nil {
			return nil, "", err
		}
	}
	return out, p.NextPageToken, nil
}
