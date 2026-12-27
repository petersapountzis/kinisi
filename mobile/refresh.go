package mobile

import (
	"context"
	"errors"
	"net/url"

	"github.com/petersapountzis/kinisi/internal/garmin"
	"github.com/petersapountzis/kinisi/internal/wearable"
)

// Refresh is a one-shot import. Allocate before dispatch so expiration can
// cancel a queued request without affecting a later import.
type Refresh struct {
	engine *Engine
	ctx    context.Context
	cancel context.CancelFunc
}

func (e *Engine) NewRefresh() *Refresh {
	ctx, cancel := context.WithCancel(context.Background())
	return &Refresh{e, ctx, cancel}
}

func (r *Refresh) Cancel() { r.cancel() }

// Run exposes only stable outcomes to Swift, never provider error details.
func (r *Refresh) Run(provider, key string) string {
	defer r.cancel()
	err := r.engine.syncProvider(r.ctx, provider, key)
	var api *garmin.APIError
	var transport *url.Error
	switch {
	case r.ctx.Err() != nil:
		return "cancelled"
	case err == nil:
		return "success"
	case errors.Is(err, garmin.ErrSyncInProgress):
		return "busy"
	case errors.Is(err, wearable.ErrCredentials), errors.As(err, &api) && (api.Status == 401 || api.Status == 403):
		return "credentials"
	case errors.Is(err, wearable.ErrNetwork), errors.As(err, &transport), errors.Is(err, context.DeadlineExceeded):
		return "network"
	default:
		return "failed"
	}
}
