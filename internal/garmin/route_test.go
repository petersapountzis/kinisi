package garmin

import (
	"archive/zip"
	"bytes"
	"context"
	"encoding/binary"
	"fmt"
	"math"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/tormoder/fit"
)

func testFIT(t *testing.T, gps bool) []byte {
	t.Helper()
	f, err := fit.NewFile(fit.FileTypeActivity, fit.NewHeader(fit.V20, false))
	if err != nil {
		t.Fatal(err)
	}
	a, err := f.Activity()
	if err != nil {
		t.Fatal(err)
	}
	for _, sec := range []int{0, 1, 2, 3, 4, 75, 76} {
		sample := fit.NewRecordMsg()
		sample.Timestamp = time.Unix(1750000000+int64(sec), 0)
		if gps && sec != 2 {
			sample.PositionLat = fit.NewLatitudeDegrees(40 + float64(sec)*0.00001)
			sample.PositionLong = fit.NewLongitudeDegrees(-74)
		}
		a.Records = append(a.Records, sample)
	}
	var data bytes.Buffer
	if err := fit.Encode(&data, f, binary.LittleEndian); err != nil {
		t.Fatal(err)
	}
	return data.Bytes()
}

func TestRunRoute(t *testing.T) {
	data := testFIT(t, true)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case tokenPath:
			fmt.Fprint(w, "token")
		case "/download-service/files/activity/42":
			if r.Method != "GET" || r.Header.Get("Authorization") != "Bearer token" {
				t.Error("wrong request")
			}
			out := zip.NewWriter(w)
			entry, err := out.Create("42_ACTIVITY.FIT")
			if err != nil {
				t.Error(err)
				return
			}
			if _, err := entry.Write(data); err != nil {
				t.Error(err)
			}
			if err := out.Close(); err != nil {
				t.Error(err)
			}
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()
	c := Client{http: server.Client(), base: server.URL}
	segments, err := c.Route(context.Background(), "key", 42)
	if err != nil || len(segments) != 3 {
		t.Fatalf("track = %v, err = %v", segments, err)
	}
	for i, start := range []int{0, 3, 75} {
		if len(segments[i]) != 2 || segments[i][0].Seconds != start || math.Abs(segments[i][0].Latitude-(40+float64(start)*0.00001)) > 1e-6 || math.Abs(segments[i][0].Longitude+74) > 1e-6 {
			t.Errorf("segment = %v", segments[i])
		}
	}
}

func TestUnavailableRunRoute(t *testing.T) {
	segments, err := decodeTrack(bytes.NewReader(testFIT(t, false)))
	if err != nil || segments == nil || len(segments) != 0 {
		t.Errorf("indoor track = %v err = %v", segments, err)
	}
	if _, err := decodeTrack(bytes.NewReader([]byte("invalid"))); err == nil {
		t.Error("accepted invalid file")
	}
	for _, id := range []int64{0, -1, 1 << 51, 2 << 51} {
		if _, err := (&Client{}).Route(context.Background(), "key", id); err == nil {
			t.Error("accepted non-Garmin ID")
		}
	}
}
