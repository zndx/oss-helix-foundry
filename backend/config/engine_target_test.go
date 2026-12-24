package config

import (
	"os"
	"path/filepath"
	"testing"
)

func TestLatticeTargetPrefersConfig(t *testing.T) {
	t.Setenv("FOUNDRY_ENGINE_TARGET_FILE", filepath.Join(t.TempDir(), "missing"))
	if got := LatticeTarget("127.0.0.1:51051"); got != "127.0.0.1:51051" {
		t.Fatalf("LatticeTarget(configured) = %q", got)
	}
}

func TestLatticeTargetReadsTheSetupFile(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "engine-target")
	if err := os.WriteFile(path, []byte(" 127.0.0.1:51051 \n"), 0o644); err != nil {
		t.Fatal(err)
	}
	t.Setenv("FOUNDRY_ENGINE_TARGET_FILE", path)
	if got := LatticeTarget(""); got != "127.0.0.1:51051" {
		t.Fatalf("LatticeTarget(file) = %q", got)
	}
}

func TestLatticeTargetIgnoresAURL(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "engine-target")
	if err := os.WriteFile(path, []byte("http://127.0.0.1:51051\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	t.Setenv("FOUNDRY_ENGINE_TARGET_FILE", path)
	if got := LatticeTarget(" "); got != "" {
		t.Fatalf("LatticeTarget(url) = %q, want empty", got)
	}
}
