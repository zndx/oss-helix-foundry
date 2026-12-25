package ai

import (
	"testing"

	"github.com/helixdb/helix-foundry/backend/config"
	"github.com/helixdb/helix-foundry/backend/ontologyagent"
)

func TestOnLatticeNamesThinking(t *testing.T) {
	if _, ok := OnLattice(nil); ok {
		t.Fatal("nil config is a workspace provider")
	}
	if _, ok := OnLattice(&config.Config{}); ok {
		t.Fatal("no engine target is a workspace provider")
	}
	got, ok := OnLattice(&config.Config{Foundry: config.Foundry{Engine: config.EngineConfig{Target: "127.0.0.1:51051"}}})
	if !ok || !got.Key.IsZero() {
		t.Fatalf("OnLattice() ok=%v key zero=%v", ok, got.Key.IsZero())
	}
	ask := got.Ask()
	if ask.Ask.Name != "thinking" || ask.Ask.Price != (ontologyagent.PriceFree{}) {
		t.Fatalf("ask model = %+v", ask.Ask)
	}
	if ask.Endpoint.Provider != (ontologyagent.OpenAICompatible{BaseURL: "grpc://127.0.0.1:51051", API: ontologyagent.CompatChatCompletions}) {
		t.Fatalf("endpoint = %+v", ask.Endpoint)
	}
}
