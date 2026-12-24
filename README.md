# Kinisi

A personal training app for strength and running, intended for iPhone and Mac. The first local preview supports creating, editing, deleting and viewing strength sessions by week or month. Garmin sync, planning, accounts and hosting are not implemented yet.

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
