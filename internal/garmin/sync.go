package garmin

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"sync"
	"time"
)

type ActivityClient interface {
	Token(context.Context, string) (string, error)
	Activities(context.Context, string, int, int, string, string) ([]Activity, error)
}
type ActivityStore interface {
	GarminSyncState(context.Context) (SyncCheckpoint, error)
	SaveGarminSync(context.Context, []Activity, SyncCheckpoint) error
}
type Syncer struct {
	Client   ActivityClient
	Store    ActivityStore
	Key      string
	mu       sync.Mutex
	statusMu sync.RWMutex
	status   SyncStatus
}

// SyncCheckpoint records committed Garmin import timestamps.
type SyncCheckpoint struct {
	LastSuccess     time.Time
	LastFullSuccess time.Time
}

// SyncStatus contains no credentials or health information.
type SyncStatus struct {
	Running     bool       `json:"running"`
	LastAttempt *time.Time `json:"last_attempt"`
	LastSuccess *time.Time `json:"last_success"`
	LastOutcome string     `json:"last_outcome"`
}

func (s *Syncer) Status() SyncStatus { s.statusMu.RLock(); defer s.statusMu.RUnlock(); return s.status }

var ErrSyncInProgress = errors.New("Garmin sync is already running")

// Sync retrieves pages before making any database changes, preventing partial imports.
func (s *Syncer) Sync(ctx context.Context) (count int, syncErr error) {
	if !s.mu.TryLock() {
		return 0, ErrSyncInProgress
	}
	defer s.mu.Unlock()
	now := time.Now().UTC()
	s.statusMu.Lock()
	s.status.Running = true
	s.status.LastAttempt = &now
	s.statusMu.Unlock()
	defer func() {
		s.statusMu.Lock()
		defer s.statusMu.Unlock()
		s.status.Running = false
		if syncErr != nil {
			s.status.LastOutcome = "failed"
		} else {
			success := time.Now().UTC()
			s.status.LastSuccess = &success
			s.status.LastOutcome = "succeeded"
		}
	}()
	if strings.TrimSpace(s.Key) == "" {
		return 0, errors.New("Garmin key is not configured")
	}
	checkpoint, err := s.Store.GarminSyncState(ctx)
	if err != nil {
		return 0, err
	}
	if !checkpoint.LastSuccess.IsZero() {
		s.statusMu.Lock()
		if s.status.LastSuccess == nil {
			last := checkpoint.LastSuccess
			s.status.LastSuccess = &last
		}
		s.statusMu.Unlock()
	}
	full := checkpoint.LastFullSuccess.IsZero() || now.Sub(checkpoint.LastFullSuccess) >= 7*24*time.Hour || checkpoint.LastFullSuccess.After(now) || checkpoint.LastSuccess.IsZero() || checkpoint.LastSuccess.After(now)
	from, to := "", ""
	if !full {
		from = checkpoint.LastSuccess.AddDate(0, 0, -14).Format("2006-01-02")
		to = now.AddDate(0, 0, 2).Format("2006-01-02")
	}
	token, err := s.Client.Token(ctx, s.Key)
	if err != nil {
		return 0, err
	}
	const pageSize, maxPages = 100, 100
	all := []Activity{}
	seen := map[int64]bool{}
	for page := 0; page < maxPages; page++ {
		items, err := s.Client.Activities(ctx, token, page*pageSize, pageSize, from, to)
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
			next := SyncCheckpoint{LastSuccess: now, LastFullSuccess: checkpoint.LastFullSuccess}
			if full {
				next.LastFullSuccess = now
			}
			if err = s.Store.SaveGarminSync(ctx, all, next); err != nil {
				return 0, fmt.Errorf("save Garmin activities: %w", err)
			}
			return len(all), nil
		}
	}
	return 0, errors.New("Garmin sync exceeded its page limit; no data was saved")
}

// Run periodically synchronizes until ctx is canceled. Failures never stop future attempts.
func (s *Syncer) Run(ctx context.Context, interval time.Duration, report func(error)) {
	if interval <= 0 {
		return
	}
	for {
		syncCtx, cancel := context.WithTimeout(ctx, 10*time.Minute)
		_, err := s.Sync(syncCtx)
		cancel()
		if err != nil && ctx.Err() == nil && report != nil {
			report(err)
		}
		timer := time.NewTimer(interval)
		select {
		case <-ctx.Done():
			if !timer.Stop() {
				select {
				case <-timer.C:
				default:
				}
			}
			return
		case <-timer.C:
		}
	}
}
