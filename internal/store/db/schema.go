// Package db owns the SQLite schema.
package db

import _ "embed"

//go:embed migrations/001_initial.sql
var InitialSchema string
