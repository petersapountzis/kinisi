# Activity sign-in

Set public values as user-defined build settings on the Kinisi app target for each configuration you ship. Changes require a rebuild. Missing settings leave Garmin and existing pasted credentials usable. Keep credentials, callback URLs with query strings and token responses out of source control, screenshots and logs.

## Fitbit via Google Health

Enable Google Health API in Google Cloud, configure the consent screen and test users, and request the [activity and fitness read scope](https://developers.google.com/health/reference/rest/v4/users.dataTypes.dataPoints/list) `https://www.googleapis.com/auth/googlehealth.activity_and_fitness.readonly`. Use a Google account connected to Fitbit. Complete required verification before public distribution.

Create an [iOS OAuth client](https://developers.google.com/identity/protocols/oauth2/native-app) matching the signed app bundle ID. Set `GOOGLE_CLIENT_ID` and `GOOGLE_REVERSED_CLIENT_ID` to its client ID and reversed client ID. For example, `demo.apps.googleusercontent.com` returns to `com.googleusercontent.apps.demo:/oauth2redirect`. Kinisi uses the system browser, state and S256 PKCE and exchanges codes directly with Google. No Google secret or broker is needed.

## Verification

Run from the repo root on macOS with Xcode installed.

```sh
go test ./...
swiftc ios/Kinisi/OAuth.swift ios/Tests/OAuthTests.swift -o /tmp/kinisi-oauth && /tmp/kinisi-oauth
bash scripts/build-mobile.sh
xcodebuild -project ios/Kinisi.xcodeproj -scheme Kinisi -destination 'generic/platform=iOS Simulator' ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build
```

Remaining checks on a signed iPhone with a Fitbit test account

- Try Fitbit in setup and Profile. Cancel, deny access, then grant access and compare imported workouts. Relaunch and verify the connection persists. Check Garmin personal keys on upgrade.
- Upgrade a profile with a retired provider. Verify its workouts remain visible and Profile offers Garmin and Fitbit without requiring a disconnect.
- Sync within 90 seconds of expiry and again after expiry. Verify Google refresh across relaunches. Revoke access and confirm Profile allows sign-in again.
- Go offline during refresh, confirm history remains available, then retry online. Losing a rotated refresh response can require signing in again.
- Disconnect during refresh. Confirm relaunch leaves the profile disconnected and a different provider can connect. Local disconnect keeps history and does not revoke upstream consent. An import already running in Go may finish.
