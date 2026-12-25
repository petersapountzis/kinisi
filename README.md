# Kinisi

A personal training app for strength and running, intended for iPhone and Mac. The first local preview supports creating, editing, deleting and viewing strength sessions by week or month. Garmin integration can be configured for automatic sync. Basic planning, a searchable exercise catalog, approximate muscle targets, and optional food notes with protein are available. Accounts and hosting are not implemented yet.

## Run locally

Requires Go 1.23 or newer:

```sh
go run ./cmd/kinisi
```

Open http://127.0.0.1:8080. The SQLite database is stored in `kinisi.db` by default. Set `KINISI_DB` to use a different path. The server binds to localhost by default; it has **no authentication** and is not ready to expose to a network or the internet.

## Development with automatic reload

Requires Go 1.23+ and Node 22.18+ (the repository includes an `.nvmrc` for Node 22). From the repository root:

```sh
nvm use
npm ci --prefix frontend
node scripts/dev.mjs
```

Open http://127.0.0.1:8080. Stop any existing Kinisi server on that port first. The watcher rebuilds the React bundle and Go server when application source files change, then refreshes open development pages. If a form has been edited or a dialog is open, it offers a reload instead of discarding the current input. This is a full page reload, not React hot module replacement. Configuration changes in `.env` require restarting the watcher. Set `KINISI_DEV_PORT` to choose a different local port. The development proxy binds only to localhost and does not provide authentication.

The overview and week list use React; the workout editor and other screens still use plain JavaScript as the migration continues. The built React bundle is committed so `go run ./cmd/kinisi` remains available without Node. After changing React source, run `npm run build --prefix frontend` and commit the generated bundle with the source.

ESLint and Prettier are configured for React source. In VSCodium, the workspace recommends their extensions and enables formatting on save. Run `npm run lint --prefix frontend` and `npm run format:check --prefix frontend` to check the frontend, or `npm run format --prefix frontend` to format it.

## SQL queries

The SQL schema and named queries live under `internal/store/db`. Generated Go code is committed. To regenerate after changing SQL, install [sqlc](https://docs.sqlc.dev/) version 1.28.0 and run:

```sh
sqlc generate
go test ./...
```

See [the development plan](docs/plan.md) for the intended direction. Do not commit database files, Garmin credentials, API keys, or personal health data.

## Garmin (experimental)

Garmin's Personal API requires a key created in Garmin Connect. Set `GARMIN_KEY` (or `KINISI_GARMIN_KEY`) in the server environment or in a gitignored `.env` file in the project directory. Existing environment variables take precedence over `.env`. Keep your key private and never commit it. Restart the server after changing configuration. When configured, Kinisi attempts a sync on startup and again one hour after each attempt completes. The app must be running for these syncs to occur. The local preview also offers a manual refresh. A full import and a subsequent incremental sync have also been checked with one real account; field availability and historical coverage can differ by account. Sync failures are retried on the next scheduled attempt, without saving a partial import. After the first full import, hourly sync checks a 14-day overlap and performs a full refresh at least weekly to catch older updates.

Kinisi automatically links a strength workout to a Garmin strength activity on the same local day when there is exactly one of each. Automatic links are reconsidered if a later import makes the day ambiguous; explicitly selected links are preserved. Sync and linking do not delete workout sets or Garmin activity data.

The personal API is for personal, non-commercial use; see [Garmin's Personal API FAQ](https://developer.garmin.com/gc-developer-program/personal/personal-faq/).

## Seven-day forecast

Open **Forecast** or a suggested session in **Week**. Review the exercises, adjust loads or individual reps, and swap or remove movements. Accepting creates a prepared workout with all sets unchecked. Dismissing the preview writes nothing.

The forecast runs locally without an API key. It starts with Monday, Tuesday, Thursday and Friday, then ranks recurring training days using up to 12 weeks of logged workouts. Completed sessions supply upper, lower and full-body templates. Unrecognized lifts and limited history may lead to starter templates. Existing workouts, plans and Garmin strength sessions reserve their dates. Garmin recovery metrics are not used.

After all sets for an exercise in its most recent session hit the top of the range at the same positive load, the default increase is 10 lb for barbells and 5 lb for recognized dumbbell, cable and machine exercises. Ranges default to 6–8 for compound lifts, 8–12 for machines and cables, and 10–15 for isolation exercises. All recorded sets count toward this check, including warm-ups. Mixed loads, incomplete sessions, kg and unknown equipment do not trigger an automatic increase. Review targets before accepting.

The legacy coach API remains separate. The forecast never calls it.

## Strength workouts

Save exercises and optional target reps and weights before training. Mark each set **Done** when you complete it; only completed sets count toward lifting volume, muscle targets and activity days. Previously logged sets stay completed after the database migration. Enter zero weight for bodyweight movements.

## Exercise catalog and muscle targets

Search exercises by name or muscle and filter by category when logging a lift; custom names remain available. The week and month views summarize the primary muscle targets of catalog-linked sets. Diagrams approximate the listed targets, not muscle activation, and may omit some targets. For custom entries, a short list of recognized exercise names supplies estimated targets. Other unclassified exercises appear under Target details. A set may count toward more than one muscle.

The catalog is derived from [OpenExerciseDB](https://github.com/rfivesix/OpenExerciseDB), licensed CC BY-SA 4.0; its attribution and license are in `internal/catalog/data`. Diagrams use paths from [Body Muscles](https://github.com/vulovix/body-muscles), licensed Apache 2.0; its notice and license are in `internal/web/static`.

## Workout editor browser test

With Google Chrome installed and frontend dependencies available via `npm ci --prefix frontend`, run `go test -count=1 -tags browser ./internal/web -run TestWorkoutBrowser`. The test starts its own temporary server and SQLite database.
