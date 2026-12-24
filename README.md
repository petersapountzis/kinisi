# Kinisi

A personal training app for strength and running, intended for iPhone and Mac. This repository currently contains an early local-only interface; it does not yet persist data or connect to Garmin.

## Run locally

Requires Go 1.23 or newer:

```sh
go run ./cmd/kinisi
```

Open http://127.0.0.1:8080.

## Direction

- Import runs through Garmin's official Personal API after verifying the available fields and terms.
- Log strength sessions, sets, reps, weights, and view previous sessions.
- Plan runs and lifting together in a weekly view.
- Later: optional food notes and AI-assisted suggestions that can be reviewed and edited.
- Deploy as a private, hosted web app with authenticated access and durable backups. Do not expose this preview publicly: it has no authentication or data storage.

Do not commit Garmin credentials, OpenAI API keys, or personal health data. Hosting and data architecture are not yet selected.
