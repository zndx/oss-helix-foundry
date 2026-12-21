package main

import (
	"strings"
	"testing"
)

func TestRefusePostgresDSN(t *testing.T) {
	err := refusePostgresDSN("postgres://127.0.0.1:5455/helix_foundry?sslmode=disable")
	if err == nil || !strings.Contains(err.Error(), "opens MySQL only") {
		t.Fatalf("postgres: %v", err)
	}
	if err := refusePostgresDSN("postgresql://localhost/helix_foundry"); err == nil {
		t.Fatal("postgresql scheme was accepted")
	}
	if err := refusePostgresDSN("helix@tcp(mysql:3306)/helix?parseTime=true"); err != nil {
		t.Fatal(err)
	}
	if err := refusePostgresDSN("  "); err != nil {
		t.Fatal(err)
	}
}

func TestLoadRejectsPostgresDSN(t *testing.T) {
	t.Setenv("HELIX_DB_DSN", "postgres://127.0.0.1:5455/helix_foundry?sslmode=disable")
	_, err := load("foundry.yaml")
	if err == nil || !strings.Contains(err.Error(), "opens MySQL only") {
		t.Fatalf("err = %v", err)
	}
}
