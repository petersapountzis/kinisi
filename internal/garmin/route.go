package garmin

import (
	"archive/zip"
	"bytes"
	"context"
	"errors"
	"io"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/tormoder/fit"
)

type TrackPoint struct {
	Latitude  float64 `json:"lat"`
	Longitude float64 `json:"lon"`
	Seconds   int     `json:"seconds"`
}

var errRoute = errors.New("could not read Garmin activity file")

// Route fetches only the selected activity. Never persist original files, which
// contain substantially more private data than the trace displayed in the app.
func (c *Client) Route(ctx context.Context, key string, id int64) ([][]TrackPoint, error) {
	if id <= 0 || id >= 1<<51 {
		return nil, errors.New("expected a Garmin activity ID")
	}
	token, err := c.Token(ctx, key)
	if err != nil {
		return nil, err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.base+"/download-service/files/activity/"+strconv.FormatInt(id, 10), nil)
	if err != nil {
		return nil, errRoute
	}
	req.Header.Set("Authorization", "Bearer "+token)
	req.Header.Set("Accept", "application/zip, application/x-zip-compressed, application/octet-stream")
	resp, err := c.http.Do(req)
	if err != nil {
		return nil, errRoute
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, &APIError{Status: resp.StatusCode}
	}
	data, err := io.ReadAll(io.LimitReader(resp.Body, maxResponse+1))
	if err != nil || len(data) > maxResponse {
		return nil, errRoute
	}
	archive, err := zip.NewReader(bytes.NewReader(data), int64(len(data)))
	if err != nil {
		return nil, errRoute
	}
	for _, item := range archive.File {
		if !strings.HasSuffix(strings.ToLower(item.Name), ".fit") {
			continue
		}
		if item.UncompressedSize64 > maxResponse {
			return nil, errRoute
		}
		src, err := item.Open()
		if err != nil {
			return nil, errRoute
		}
		defer src.Close()
		return decodeTrack(io.LimitReader(src, maxResponse))
	}
	return nil, errors.New("activity has no FIT file")
}

func decodeTrack(r io.Reader) (track [][]TrackPoint, err error) {
	// A malformed device file must not unwind through the mobile bridge.
	defer func() {
		if recover() != nil {
			track, err = nil, errRoute
		}
	}()
	file, err := fit.Decode(r)
	if err != nil {
		return nil, errRoute
	}
	activity, err := file.Activity()
	if err != nil {
		return nil, errRoute
	}
	track = [][]TrackPoint{}
	var segment []TrackPoint
	var start, previous time.Time
	flush := func() {
		if len(segment) > 1 {
			track = append(track, segment)
		}
		segment = nil
	}
	for _, sample := range activity.Records {
		if sample.Timestamp.IsZero() || sample.Timestamp.Before(previous) {
			continue
		}
		if start.IsZero() {
			start = sample.Timestamp
		}
		if sample.PositionLat.Invalid() || sample.PositionLong.Invalid() {
			flush()
			continue
		}
		// Don't draw a shortcut across an extended pause or GPS outage.
		if sample.Timestamp.Sub(previous) > time.Minute {
			flush()
		}
		previous = sample.Timestamp
		segment = append(segment, TrackPoint{sample.PositionLat.Degrees(), sample.PositionLong.Degrees(), int(sample.Timestamp.Sub(start).Seconds())})
	}
	flush()
	return track, nil
}
