package garmin

import (
	"context"
	"errors"
	"testing"
	"time"
)

type fakeClient struct {
	pages map[int][]Activity
	fail  int
}

func (f fakeClient) Token(context.Context, string) (string, error) { return "token", nil }
func (f fakeClient) Activities(_ context.Context, _ string, start, _ int, _, _ string) ([]Activity, error) {
	if f.fail > 0 && start == f.fail {
		return nil, errors.New("network failure")
	}
	return f.pages[start], nil
}

type fakeStore struct {
	items      []Activity
	called     bool
	checkpoint SyncCheckpoint
}

func (f *fakeStore) GarminSyncState(context.Context) (SyncCheckpoint, error) {
	return f.checkpoint, nil
}
func (f *fakeStore) SaveGarminSync(_ context.Context, items []Activity, checkpoint SyncCheckpoint) error {
	f.checkpoint = checkpoint
	f.called = true
	f.items = items
	return nil
}
func TestSyncDoesNotSavePartialPages(t *testing.T) {
	page := make([]Activity, 100)
	for i := range page {
		page[i].ID = int64(i + 1)
	}
	store := &fakeStore{}
	s := Syncer{Client: fakeClient{pages: map[int][]Activity{0: page}, fail: 100}, Store: store, Key: "key"}
	if _, err := s.Sync(context.Background()); err == nil || store.called {
		t.Fatal("partial sync was saved")
	}
}
func TestSyncSavesCompletePages(t *testing.T) {
	store := &fakeStore{}
	s := Syncer{Client: fakeClient{pages: map[int][]Activity{0: {{ID: 1}}}}, Store: store, Key: "key"}
	n, err := s.Sync(context.Background())
	if err != nil || n != 1 || !store.called {
		t.Fatalf("sync: %d %v", n, err)
	}
}

type notifyingStore struct{ called chan struct{} }

func (n notifyingStore) GarminSyncState(context.Context) (SyncCheckpoint, error) {
	return SyncCheckpoint{}, nil
}
func (n notifyingStore) SaveGarminSync(context.Context, []Activity, SyncCheckpoint) error {
	select {
	case n.called <- struct{}{}:
	default:
	}
	return nil
}
func TestRunSyncsImmediatelyAndStops(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	store := notifyingStore{called: make(chan struct{}, 1)}
	s := Syncer{Client: fakeClient{}, Store: store, Key: "key"}
	done := make(chan struct{})
	go func() { defer close(done); s.Run(ctx, time.Hour, nil) }()
	select {
	case <-store.called:
	case <-time.After(time.Second):
		t.Fatal("initial sync did not run")
	}
	cancel()
	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatal("sync did not stop")
	}
}

func TestSyncStatusReportsFailureWithoutLosingLastSuccess(t *testing.T) {
	store := &fakeStore{}
	s := Syncer{Client: fakeClient{pages: map[int][]Activity{0: {{ID: 1}}}}, Store: store, Key: "key"}
	if _, err := s.Sync(context.Background()); err != nil {
		t.Fatal(err)
	}
	success := s.Status()
	if success.LastSuccess == nil || success.LastAttempt == nil || success.LastOutcome != "succeeded" || success.Running {
		t.Fatalf("success status: %+v", success)
	}
	page := make([]Activity, 100)
	for i := range page {
		page[i].ID = int64(i + 1)
	}
	s.Client = fakeClient{pages: map[int][]Activity{0: page}, fail: 100}
	if _, err := s.Sync(context.Background()); err == nil {
		t.Fatal("expected failure")
	}
	failed := s.Status()
	if failed.LastOutcome != "failed" || failed.LastSuccess == nil || !failed.LastSuccess.Equal(*success.LastSuccess) || failed.Running {
		t.Fatalf("failure status: %+v", failed)
	}
}

type rangeClient struct{ from, to string }

func (r *rangeClient) Token(context.Context, string) (string, error) { return "token", nil }
func (r *rangeClient) Activities(_ context.Context, _ string, _, _ int, from, to string) ([]Activity, error) {
	r.from, r.to = from, to
	return []Activity{}, nil
}
func TestSyncUsesFullThenIncrementalAndFullAgain(t *testing.T) {
	store := &fakeStore{}
	client := &rangeClient{}
	s := Syncer{Client: client, Store: store, Key: "key"}
	if _, err := s.Sync(context.Background()); err != nil {
		t.Fatal(err)
	}
	if client.from != "" || store.checkpoint.LastFullSuccess.IsZero() {
		t.Fatalf("first sync should be full: %+v", store.checkpoint)
	}
	if _, err := s.Sync(context.Background()); err != nil {
		t.Fatal(err)
	}
	if client.from == "" || client.to == "" {
		t.Fatal("expected bounded incremental sync")
	}
	store.checkpoint.LastFullSuccess = time.Now().Add(-8 * 24 * time.Hour)
	if _, err := s.Sync(context.Background()); err != nil {
		t.Fatal(err)
	}
	if client.from != "" || client.to != "" {
		t.Fatal("expected periodic full sync")
	}
}

func TestFailedFirstAttemptShowsPersistedSuccess(t *testing.T) {
	previous := time.Now().Add(-time.Hour).UTC()
	store := &fakeStore{checkpoint: SyncCheckpoint{LastSuccess: previous, LastFullSuccess: previous}}
	page := make([]Activity, 100)
	for i := range page {
		page[i].ID = int64(i + 1)
	}
	s := Syncer{Client: fakeClient{pages: map[int][]Activity{0: page}, fail: 100}, Store: store, Key: "key"}
	if _, err := s.Sync(context.Background()); err == nil {
		t.Fatal("expected failure")
	}
	status := s.Status()
	if status.LastSuccess == nil || !status.LastSuccess.Equal(previous) || status.LastOutcome != "failed" {
		t.Fatalf("unexpected status: %+v", status)
	}
}
