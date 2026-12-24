# Kinisi

A personal training app for strength and running, intended for iPhone and Mac. The first local preview supports creating, editing, deleting and viewing strength sessions by week or month. Garmin integration can be configured for automatic sync. Basic planning, a searchable exercise catalog, approximate muscle targets, and optional food notes with protein are available. Accounts and hosting are not implemented yet.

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

Garmin's Personal API requires a key created in Garmin Connect. Set `GARMIN_KEY` (or `KINISI_GARMIN_KEY`) in the server environment or in a gitignored `.env` file in the project directory. Existing environment variables take precedence over `.env`. Keep your key private and never commit it. Restart the server after changing configuration. When configured, Kinisi attempts a sync on startup and again one hour after each attempt completes. The app must be running for these syncs to occur. The local preview also offers a manual refresh. A full import and a subsequent incremental sync have also been checked with one real account; field availability and historical coverage can differ by account. Sync failures are retried on the next scheduled attempt, without saving a partial import. After the first full import, hourly sync checks a 14-day overlap and performs a full refresh at least weekly to catch older updates.

Kinisi automatically links a strength workout to a Garmin strength activity on the same local day when there is exactly one of each. Automatic links are reconsidered if a later import makes the day ambiguous; explicitly selected links are preserved. Sync and linking do not delete workout sets or Garmin activity data.

The personal API is for personal, non-commercial use; see [Garmin's Personal API FAQ](https://developer.garmin.com/gc-developer-program/personal/personal-faq/).

## Workout ideas (optional)

Set `OPENAI_API_KEY` in the server environment to enable the Ideas screen. The default model is `gpt-6.1-terra`; override it with `KINISI_OPENAI_MODEL` if desired. API use is billed separately and may require available credits. Never commit or share the key in chat.

Before each request, review and edit the displayed question and training context and explicitly check the consent box. The preview includes the past 14 days of lift sets and Garmin activity summaries, plus the next seven days of plans. Food entries and activity and plan notes are excluded unless you add them yourself. The suggestion is an editable draft and does not modify plans or workouts. Requests set `store: false`; OpenAI's default abuse-monitoring retention can still apply. No live API request has been verified yet.

## Exercise catalog and muscle targets

Search exercises by name or muscle and filter by category when logging a lift; custom names remain available. The week and month views summarize the primary muscle targets of catalog-linked sets. Diagrams approximate the listed targets, not muscle activation, and may omit some targets. Custom and older sets without a catalog selection are not classified. A set may count toward more than one muscle.

The catalog is derived from [OpenExerciseDB](https://github.com/rfivesix/OpenExerciseDB), licensed CC BY-SA 4.0; its attribution and license are in `internal/catalog/data`. Diagrams use paths from [Body Muscles](https://github.com/vulovix/body-muscles), licensed Apache 2.0; its notice and license are in `internal/web/static`.
