package mobile

import (
	"context"
	"encoding/json"
	"time"

	"github.com/petersapountzis/kinisi/internal/garmin"
)

// RunRoute returns GPS segments without writing coordinates to database exports.
func RunRoute(key string, id int64) (string, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 45*time.Second)
	defer cancel()
	track, err := garmin.NewClient().Route(ctx, key, id)
	if err != nil {
		return "", err
	}
	data, err := json.Marshal(track)
	return string(data), err
}
