package ai

import (
	"time"

	"github.com/helixdb/helix-foundry/backend/config"
)

// latticeCallTimeout is one thinking completion's attempt. The engine stops
// when the model stops, and the ceiling is the model's window, not a spend.
const latticeCallTimeout = 10 * time.Minute

// OnLattice is the model when Foundry's only hop is its local engine.
// The engine calls the thinking capability itself, so the key is empty and
// a workspace with no provider still asks, drafts and reads.
func OnLattice(cfg *config.Config) (Resolved, bool) {
	if cfg == nil {
		return Resolved{}, false
	}
	target := config.LatticeTarget(cfg.Foundry.Engine.Target)
	if target == "" {
		return Resolved{}, false
	}
	model := Model{Name: "thinking", Price: PriceFree{}}
	return Resolved{
		Source:      SourceDefault,
		CallTimeout: latticeCallTimeout,
		Settings: Settings{
			Provider: Compatible{BaseURL: "grpc://" + target, API: CompatChatCompletions, MaxCallsInFlight: 4},
			Models:   Roles{Draft: model, Ask: model, Extract: model, Verify: model},
		},
	}, true
}
