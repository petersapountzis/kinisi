# Kinisi

A personal training app for strength and running, intended for iPhone and Mac. The first local preview supports creating, editing, deleting and viewing strength sessions by week or month. Garmin integration can be configured for automatic sync; real-account compatibility is not yet verified. Basic planning and optional food notes with protein are available. Accounts and hosting are not implemented yet.

## Run locally

Requires Go 1.23 or newer:

```sh
go run ./cmd/kinisi
```

Open http://127.0.0.1:8080. The SQLite database is stored in `kinisi.db` by default. Set `KINISI_DB` to use a different path. The server binds to localhost by default; it has **no authentication** and is not ready to expose to a network or the internet.

## SQL queries

The SQL schema and named queries live under `internal/store/db`. Generated Go code is committed. To regenerate after changing SQL, install [sqlc](https://docs.sqlc.dev/) version 1.28.0 and run:

```sh
sqlc generate
go test ./...
```

See [the development plan](docs/plan.md) for the intended direction. Do not commit database files, Garmin credentials, API keys, or personal health data.

## Garmin (experimental)

Garmin's Personal API requires a key created in Garmin Connect. Set `KINISI_GARMIN_KEY` in the server environment without sharing it in chat or committing it to the repository. When configured, Kinisi attempts a sync on startup and again one hour after each attempt completes. The app must be running for these syncs to occur. The local preview also offers a manual refresh. The integration has been tested with simulated API responses but not yet with a real account; field availability and historical coverage still need verification. Sync failures are retried on the next scheduled attempt, without saving a partial import.

The personal API is for personal, non-commercial use; see [Garmin's Personal API FAQ](https://developer.garmin.com/gc-developer-program/personal/personal-faq/).
