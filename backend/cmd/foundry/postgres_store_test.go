package main

import (
	"strings"
	"testing"
)

func TestLoadAcceptsPostgresDSN(t *testing.T) {
	t.Setenv("HELIX_DB_DSN", "postgres://127.0.0.1:5477/helix_foundry?sslmode=disable")
	_, err := load("foundry.yaml")
	if err == nil {
		t.Fatal("expected a later validation error")
	}
	if strings.Contains(err.Error(), "MySQL only") || strings.Contains(err.Error(), "Postgres URL") {
		t.Fatalf("postgres dsn was still refused: %v", err)
	}
}
