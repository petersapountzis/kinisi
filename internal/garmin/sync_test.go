package garmin

import (
	"context"
	"errors"
	"testing"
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
