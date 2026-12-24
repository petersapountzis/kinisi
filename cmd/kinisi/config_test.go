package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestConfigReadsGarminKeyWithoutOverridingEnvironment(t *testing.T) {
	path := filepath.Join(t.TempDir(), ".env")
	if err := os.WriteFile(path, []byte("GARMIN_KEY=local-secret\nKINISI_ADDR=127.0.0.1:9999\n"), 0600); err != nil {
		t.Fatal(err)
	}
	t.Setenv("KINISI_GARMIN_KEY", "")
	t.Setenv("KINISI_ADDR", "127.0.0.1:9998")
	c, err := readConfig(path)
	if err != nil {
		t.Fatal(err)
	}
	if c.garminKey != "local-secret" || c.addr != "127.0.0.1:9998" {
		t.Fatal("configuration precedence is incorrect")
	}
}
func TestMissingConfigIsAllowed(t *testing.T) {
	if _, err := readConfig(filepath.Join(t.TempDir(), "missing")); err != nil {
		t.Fatal(err)
	}
}
