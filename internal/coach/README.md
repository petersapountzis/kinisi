# Workout proposals v1

Use `ProposalSchema` (the embedded `proposal.schema.json`) as the schema with
Structured Outputs strict mode enabled. Every property is required, including
nullable properties. The schema covers the wire shape. Always pass the original
JSON to `ParseProposal(data, ctx)` for exact keys, action rules and local checks.
Ordinary Go unmarshalling alone loses missing fields and duplicate keys.

Supply the intended local calendar day in `Context.Date` (YYYY-MM-DD), the
sessions that match the request in `Candidates`, and allowed exercises in
`Catalog` (for example, a subset of `catalog.Catalog.Exercises`). Narrow the
candidates to an explicit user selection when available. If two planned
sessions still match on that date, request clarification. The decoder rejects
an update that guesses between them.

The iPhone client can review the returned proposal and detached plan preview.
Only the action selects behavior. Messages and warnings are display text and
must avoid diagnosis or treatment claims. Structural validation cannot verify
those claims or infer an exercise goal from prose.

| Action | Preview and eventual API mapping after explicit approval |
| --- | --- |
| update_plan | Match the sole planned candidate by positive plan_id and date. Copy it and replace the title, retaining kind, notes and status. The ID maps to PUT /api/plans/{id}. |
| create_plan | Require null plan_id. Use date and title with planned status, empty notes and strength kind for exercise sessions including mobility. POST /api/plans assigns the ID. |
| clarify, safety_stop, error | Require null plan_id, date and title and empty exercises. No preview or write. |

The planning integration applies additional restrictions in `Request.Review`.
It retains the original title, notes, units and surviving sets on reduction,
and uses a fixed title and unloaded targets for mobility. The phone resolves
the date and selects a candidate before sending. Only an explicit confirmation
can consume a single-use ticket, recheck the day and save through the local
plan API. The server has no access to the phone database.

V1 accepts up to 64 KiB, 1–20 exercises with IDs up to 200 bytes and 1–10
sets each. Specify either 1–1000 reps or 1–3600 seconds. Load is null when
unspecified, otherwise positive and at most 1000 kg. Title and message limits
are 100 and 500 bytes, with up to five warnings of 200 bytes each.

## Synthetic fixtures

In `testdata`, compare `before.json` (an exercise array) with `update.json`
for plan 42 on Tuesday 2027-01-05. Only leg-curl targets hamstrings in this
example. The squat stays unchanged. Use `create.json` for hip-circles on
the same Tuesday. The other valid responses are named for their actions.
`invalid-id.json` deliberately references an exercise outside this catalog.
