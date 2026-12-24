package garmin

import (
	"context"
	"errors"
	"fmt"
	"strings"
)

type ActivityClient interface {
	Token(context.Context, string) (string, error)
	Activities(context.Context, string, int, int) ([]Activity, error)
}
type ActivityStore interface {
	ImportActivities(context.Context, []Activity) error
}
type Syncer struct {
	Client ActivityClient
	Store  ActivityStore
	Key    string
}

// Sync retrieves pages before making any database changes, preventing partial imports.
func (s *Syncer) Sync(ctx context.Context) (int, error) {
	if strings.TrimSpace(s.Key) == "" {
		return 0, errors.New("Garmin key is not configured")
	}
	token, err := s.Client.Token(ctx, s.Key)
	if err != nil {
		return 0, err
	}
	const pageSize, maxPages = 100, 100
	all := []Activity{}
	seen := map[int64]bool{}
	for page := 0; page < maxPages; page++ {
		items, err := s.Client.Activities(ctx, token, page*pageSize, pageSize)
		if err != nil {
			return 0, err
		}
		if len(items) > pageSize {
			return 0, errors.New("Garmin returned an oversized page")
		}
		for _, item := range items {
			if item.ID <= 0 {
				return 0, errors.New("Garmin returned an activity without an ID")
			}
			if seen[item.ID] {
				return 0, errors.New("Garmin returned duplicate activities while paging; retry sync")
			}
			seen[item.ID] = true
			all = append(all, item)
		}
		if len(items) < pageSize {
			if err = s.Store.ImportActivities(ctx, all); err != nil {
				return 0, fmt.Errorf("save Garmin activities: %w", err)
			}
			return len(all), nil
		}
	}
	return 0, errors.New("Garmin sync exceeded its page limit; no data was saved")
}
