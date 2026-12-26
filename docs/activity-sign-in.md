# Activity sign-in

Set public values as user-defined build settings on the Kinisi app target for each configuration you ship. Changes require a rebuild. Missing settings leave Garmin and existing pasted credentials usable. Keep credentials, callback URLs with query strings and token responses out of source control, screenshots and logs.

## Fitbit via Google Health

Enable Google Health API in Google Cloud, configure the consent screen and test users, and request the [activity and fitness read scope](https://developers.google.com/health/reference/rest/v4/users.dataTypes.dataPoints/list) `https://www.googleapis.com/auth/googlehealth.activity_and_fitness.readonly`. Use a Google account connected to Fitbit. Complete required verification before public distribution.

Create an [iOS OAuth client](https://developers.google.com/identity/protocols/oauth2/native-app) matching the signed app bundle ID. Set `GOOGLE_CLIENT_ID` and `GOOGLE_REVERSED_CLIENT_ID` to its client ID and reversed client ID. For example, `demo.apps.googleusercontent.com` returns to `com.googleusercontent.apps.demo:/oauth2redirect`. Kinisi uses the system browser, state and S256 PKCE and exchanges codes directly with Google. No Google secret or broker is needed.

## WHOOP service

Register a [WHOOP app](https://developer.whoop.com/docs/developing/getting-started/) with workout read access. Register the exact redirect `https://auth.example.org/callback` using your own host. Kinisi requests `read:workout offline` for [workouts and refresh](https://developer.whoop.com/docs/developing/oauth/).

1. On the server set `WHOOP_ORIGIN` to the HTTPS origin (hostname only, no port, path or trailing slash), `WHOOP_CLIENT_ID` to the public ID and `WHOOP_CLIENT_SECRET` from server secret storage. Never include the secret in Xcode or the app.
2. Build with `go build -o whoop-auth ./cmd/whoop-auth`. Run that binary as a separate service. Reverse proxy only GET `/callback` and POST `/token` over HTTPS to `127.0.0.1:8091`. Disable caching, request/response logging and tracing of sensitive data. Rate limit both routes. Use one instance since pending tickets live in memory.
3. Set only `WHOOP_CLIENT_ID` and `WHOOP_ORIGIN` in Xcode. The broker redirects to `kinisi-whoop:/oauth2redirect` with state and a one-use ticket valid for two minutes. The app validates both the destination and state. The broker checks the phone’s verifier against the SHA-256 challenge in state before exchanging the ticket’s code. Restarting the service interrupts pending sign-ins. The service sees tokens during exchange and refresh. It stores no tokens or workout history.

## Verification

Run from the repo root on macOS with Xcode installed.

```sh
go test ./...
swiftc ios/Kinisi/OAuth.swift ios/Tests/OAuthTests.swift -o /tmp/kinisi-oauth && /tmp/kinisi-oauth
bash scripts/build-mobile.sh
xcodebuild -project ios/Kinisi.xcodeproj -scheme Kinisi -destination 'generic/platform=iOS Simulator' ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build
```

Remaining checks on a signed iPhone with test accounts and a deployed broker

- Try each provider in setup and Profile. Cancel, deny access, then grant access and compare imported workouts. Relaunch and verify the connection persists. Check Garmin personal keys on upgrade.
- Sync within 90 seconds of expiry and again after expiry. Verify WHOOP rotation and Google refresh across relaunches. Revoke access and confirm Profile allows sign-in again.
- Go offline during refresh, confirm history remains available, then retry online. Losing a rotated refresh response can require signing in again.
- Disconnect during refresh. Confirm relaunch leaves the profile disconnected and a different provider can connect. Local disconnect keeps history and does not revoke upstream consent. An import already running in Go may finish.
