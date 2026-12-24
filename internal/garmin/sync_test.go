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
func (f fakeClient) Activities(_ context.Context, _ string, start, _ int) ([]Activity, error) {
	if f.fail > 0 && start == f.fail {
		return nil, errors.New("network failure")
	}
	return f.pages[start], nil
}

type fakeStore struct {
	items  []Activity
	called bool
}

func (f *fakeStore) ImportActivities(_ context.Context, items []Activity) error {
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

func (n notifyingStore) ImportActivities(context.Context, []Activity) error {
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
