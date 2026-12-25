package ontologyagent

import (
	"context"
	"errors"

	"github.com/helixdb/helix-foundry/backend/ontologygen"
)

// LatticeDrafter is the draft's model when Foundry's only model hop is its
// local engine. The engine calls Gaius's thinking capability itself, so the
// turn carries no provider key and does not name a hosted model.
type LatticeDrafter struct{}

// Draft reports the thinking capability on every role. providers is the
// engine's GetInfo list; the engine serves the turn either way.
func (LatticeDrafter) Draft(context.Context, string, []string) (Draft, error) {
	spec := ModelSpec{Name: "thinking", Price: PriceFree{}}
	return Draft{
		Models: TurnModels{
			Endpoint: Endpoint{
				Provider:        OpenAICompatible{BaseURL: "grpc://127.0.0.1:51051", API: CompatChatCompletions},
				CallTimeoutSecs: 600,
			},
			Draft: spec, Extract: spec, Verify: spec,
		},
		Failure: func(_ context.Context, f ModelFailure) error {
			return &ontologygen.Failure{
				Message: "the thinking model could not finish the draft (" + string(f) + "); Helix will retry",
				Err:     errors.New(string(f)),
			}
		},
	}, nil
}
