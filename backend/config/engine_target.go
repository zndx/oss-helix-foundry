package config

import (
	"os"
	"path/filepath"
	"strings"
)

// LatticeTarget is where Foundry sends model calls. A configured target
// wins. Otherwise the file written by `just setup` (FOUNDRY_ENGINE_TARGET_FILE,
// or engine-target beside the binary's directory) names the local lattice
// engine. The value is host:port. The client calls that process over OIP
// and names a capability, not a model id.
func LatticeTarget(configured string) string {
	if target := strings.TrimSpace(configured); target != "" {
		return target
	}
	return readEngineTarget(engineTargetPath())
}

func engineTargetPath() string {
	if path := strings.TrimSpace(os.Getenv("FOUNDRY_ENGINE_TARGET_FILE")); path != "" {
		return path
	}
	exe, err := os.Executable()
	if err != nil {
		return ""
	}
	return filepath.Clean(filepath.Join(filepath.Dir(exe), "..", "engine-target"))
}

func readEngineTarget(path string) string {
	if path == "" {
		return ""
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		return ""
	}
	target := strings.TrimSpace(string(raw))
	host, port, ok := strings.Cut(target, ":")
	if !ok || host == "" || port == "" || strings.ContainsAny(target, " \t/") {
		return ""
	}
	return target
}
