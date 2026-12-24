# Product

<!-- impeccable:product-schema 1 -->

## Platform

web

## Users

A single person using an iPhone at the gym, around runs, and to review training history. Access on Mac is not a current priority.

## Product Purpose

Bring running and strength training together so the user can log lifts, review Garmin runs, see the week, and eventually receive editable training suggestions.

## Operating Context

The user typically lifts three or four times and runs three times per week. General fitness and strength are priorities. The user has run half and full marathons and may train for another in the future.

## Capabilities and Constraints

- Prioritize a Home Screen-friendly iPhone experience; App Store distribution is not required.
- Show a weekly view and enable review of past months.
- Import Garmin runs and prioritize pace, distance, time, heart rate and elevation when available; allow additional user-entered context about a run. Default to miles and pounds.
- Link a lift logged in Kinisi to the corresponding Garmin activity where possible. Matching behavior and available Garmin fields need verification.
- Record exercises with sets, reps and weight, supporting shared defaults and individual set values.
- Food tracking is occasional and optional. Future workout and race suggestions must be reviewable and editable.
- A Go backend, REST API and SQLite are the current development direction. Hosting and authentication remain undecided.
- Keep costs low; OpenAI API usage, if added, is optional and separate from hosting.

## Brand Commitments

The product is called Kinisi. Avoid corny motivational copy. User is interested in a restrained Liquid Glass-inspired treatment; exact visual direction is still open.

## Evidence on Hand

The repository contains a local workout-logging prototype; Garmin sync, planning and AI are not implemented. Do not present sample activity as the user's real data.

## Product Principles

- Make logging easy during a workout.
- Keep runs and strength visible together.
- Show useful history and context without inventing data.
- Keep the user in control of matches, plans, and suggestions.
