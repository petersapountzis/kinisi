# Kinisi development plan

## Purpose

Kinisi is a private, hosted training app for iPhone and Mac. It brings running and strength work into one weekly view. The initial routine is roughly three runs and three or four upper/lower or full-body strength sessions a week. The goal is general fitness with an emphasis on strength, with the option to prepare for a half or full marathon later. Food tracking should be optional rather than a daily obligation.

This is a personal, non-commercial application. The local preview supports strength logging; hosting remains undecided.

## Product boundaries

- Log strength exercises, sets, reps, weight and optional perceived effort, with previous performance available while training.
- Import Garmin runs and display available details alongside completed strength sessions.
- Plan runs and lifts in a weekly calendar; distinguish planned work from completed work.
- Eventually suggest individual workouts and adaptable training weeks. A future race plan can take a race date, distance, current training and preferences into account. Suggestions must be reviewable and editable and must not silently change a plan or workout history.
- Eventually support simple optional meal notes or protein tracking. Missing food entries should not be treated as failures.
- Access securely from iPhone and Mac without requiring a Mac to remain on. A responsive web app can be saved to the iPhone home screen; no App Store release is required.

## Technical direction

### Backend

Start with a modular Go application, serving both web pages and backend endpoints, backed initially by SQLite. Use SQL schema files and sqlc-generated queries with a clear separation between HTTP handlers, application logic and database queries. Avoid separate services until a concrete need appears.

Initial data model:

- Exercises, strength sessions, session exercises and ordered sets, including explicit weight units and optional effort.
- Planned sessions, separate from completed sessions, with dates, type and status.
- Imported activities with a stable Garmin identifier, timestamps, distance, duration and other available fields.
- Sync attempts and their status, so failures and the last successful import are visible.

Use validation, transactions and constraints. Store timestamps with an explicit time zone policy and display dates and units according to user preferences. Confirm precise activity fields and historical availability against the actual Garmin account before promising them.

Use the official Garmin Connect Personal API for this personal app. Exchange the personal API key server-side for an access token. Import using stable IDs and idempotent upserts; handle rate limits, retries and sync failures. Keep keys in a secret store, not source control or browser code. See [Garmin's Personal API FAQ](https://developer.garmin.com/gc-developer-program/personal/personal-faq/).

### Frontend

Begin with Go-rendered HTML and a small amount of progressive-enhancement JavaScript, without a separate frontend build pipeline. Revisit this if interaction complexity warrants it. Design for iPhone first and adapt the layout to desktop.

Primary sections:

1. **Week:** planned and completed sessions, with clear empty states.
2. **Train:** quickly enter exercises and sets; show previous results and confirm saves.
3. **History:** runs and lifts, including Garmin sync status.
4. **Settings:** units, time zone and integrations.

Use accessible labels, large touch targets and appropriate numeric keyboards. Clearly indicate unsaved changes or failed requests. Do not promise offline editing until synchronization and conflict handling have been designed and tested.

### Infrastructure and privacy

Hosting is undecided; a conventional Go service with SQLite is the initial local architecture. The hosting provider and paid plan remain undecided; verify current prices and backup capabilities before provisioning. Serve over HTTPS and restrict the app to its owner using an established identity provider. Keep the database private, store credentials in the host's secret manager, and avoid sensitive data in logs. Protect cookie-authenticated changes against CSRF. Protect the origin if using an access proxy; do not assume a proxy alone prevents direct access.

Use automated backups and test restoration, run schema migrations deliberately, add CI checks, monitor application and synchronization failures, and configure budget alerts where supported. Treat staging data and secrets separately from production. No real health data should be stored in an unauthenticated deployment.

For AI, keep the API key server-side and make sending training data an explicit user-controlled feature. Send only the data needed for a request, explain what is shared and use suggestions as editable drafts. Food and AI features follow the core training workflow.

## Milestones

1. **Foundation and first vertical slice:** choose database and authentication approach; establish migrations and local development; build a responsive strength-session form that saves, edits and lists real sets; show completed sessions in a week view. Validate the flow on an iPhone-sized screen and after a restart. Authenticate before exposing real data online.
2. **Garmin connection:** establish key handling and manual sync; import and deduplicate runs; display history and sync errors. Verify actual fields, historical coverage and time zone behavior with the account.
3. **Weekly planning:** create, move, edit and complete planned sessions. Keep plans distinct from completed logs and imported runs.
4. **Private hosted release:** select provider and budget; configure authentication, HTTPS, durable database, backups, monitoring and a deployment workflow; test access from both devices and restore a backup.
5. **Coaching and optional food notes:** add user-triggered suggestions grounded in actual training history, then lightweight meal or protein notes. Race planning follows once training history and preferences are sufficient.

Hosting and authentication can be built alongside the first slices; milestone 4 is the point at which all of them must be verified together. We may deploy a protected staging instance earlier.

## Decisions to resolve

- Hosting provider, recurring budget and identity provider.
- Preferred lifting units, run units, and time zone defaults.
- Strength logging details: bodyweight exercises, supersets, warm-up sets and templates.
- The extent of Garmin history and metrics available from the personal account.
- Preferred training schedule and constraints, including how to treat missed workouts and race preparation.
- AI sharing preferences and whether optional food tracking should start with notes, protein, or both.
