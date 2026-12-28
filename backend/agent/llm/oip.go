package llm

import (
	"context"
	"encoding/json"
	"io"
	"iter"
	"fmt"
	"strings"
	"time"

	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/credentials/insecure"
	"google.golang.org/grpc/status"

	inference "github.com/helixdb/helix-foundry/backend/agent/llm/oipwire/inference"
)

// NewOIP calls a model over the Open Inference Protocol. The target is a
// gRPC address. A direct OIP server and the local signals engine's OIP face
// are the same service, so this client dials either. The capability is the
// OIP model name (on the lattice, "thinking" or "instruct").
func NewOIP(target, capability string, timeout time.Duration) Model {
	if capability == "" {
		capability = "thinking"
	}
	return &oipModel{target: target, capability: capability, timeout: timeout}
}

type oipModel struct {
	target     string
	capability string
	timeout    time.Duration
	// conn is set by tests. Production dials target on the first call.
	conn grpc.ClientConnInterface
}

func (m *oipModel) Stream(ctx context.Context, r Request) iter.Seq2[Chunk, error] {
	return func(yield func(Chunk, error) bool) {
		callCtx := ctx
		if m.timeout > 0 {
			var cancel context.CancelFunc
			callCtx, cancel = context.WithTimeout(ctx, m.timeout)
			defer cancel()
		}
		client, err := m.client()
		if err != nil {
			yield(nil, &Error{Kind: ErrUnavailable, Err: err})
			return
		}
		stream, err := client.ModelStreamInfer(callCtx)
		if err != nil {
			yield(nil, oipErr(err))
			return
		}
		if err := stream.Send(oipRequest(m.capability, r)); err != nil {
			yield(nil, oipErr(err))
			return
		}
		if err := stream.CloseSend(); err != nil {
			yield(nil, oipErr(err))
			return
		}
		for {
			resp, err := stream.Recv()
			if err == io.EOF {
				return
			}
			if err != nil {
				yield(nil, oipErr(err))
				return
			}
			if !oipYield(resp, yield) {
				return
			}
		}
	}
}

func (m *oipModel) client() (inference.GRPCInferenceServiceClient, error) {
	if m.conn != nil {
		return inference.NewGRPCInferenceServiceClient(m.conn), nil
	}
	conn, err := grpc.NewClient(m.target, grpc.WithTransportCredentials(insecure.NewCredentials()))
	if err != nil {
		return nil, err
	}
	m.conn = conn
	return inference.NewGRPCInferenceServiceClient(conn), nil
}

func oipRequest(capability string, r Request) *inference.ModelInferRequest {
	prompt, system := "", ""
	if r.System != "" {
		system = r.System
	}
	var b strings.Builder
	for _, msg := range r.Messages {
		for _, block := range msg.Content {
			if text, ok := block.(Text); ok {
				if b.Len() > 0 {
					b.WriteByte('\n')
				}
				b.WriteString(text.Text)
			}
		}
	}
	prompt = b.String()
	req := &inference.ModelInferRequest{ModelName: capability}
	addBytes := func(name, value string) {
		if value == "" {
			return
		}
		req.Inputs = append(req.Inputs, &inference.ModelInferRequest_InferInputTensor{
			Name:     name,
			Datatype: "BYTES",
			Shape:    []int64{1},
			Contents: &inference.InferTensorContents{BytesContents: [][]byte{[]byte(value)}},
		})
	}
	addBytes("prompt", prompt)
	addBytes("system_prompt", system)
	if r.MaxOutput > 0 {
		req.Parameters = map[string]*inference.InferParameter{
			"max_tokens": {ParameterChoice: &inference.InferParameter_Int64Param{Int64Param: int64(r.MaxOutput)}},
		}
	}
	if raw, err := oipTools(r.Tools); err == nil && raw != "" {
		addBytes("tools_json", raw)
	}
	if raw, err := oipMessages(r); err == nil && raw != "" {
		addBytes("messages_json", raw)
	}
	return req
}

// oipTools is an OpenAI tools[] array. The lattice face passes that array to
// vLLM. Marshaling Tool's Go fields would send Name/InputSchema, which the
// parser does not call.
func oipTools(tools []Tool) (string, error) {
	if len(tools) == 0 {
		return "", nil
	}
	out := make([]map[string]any, 0, len(tools))
	for _, tool := range tools {
		schema, err := schemaOf(tool)
		if err != nil {
			return "", err
		}
		out = append(out, map[string]any{
			"type": "function",
			"function": map[string]any{
				"name":        tool.Name,
				"description": tool.Description,
				"parameters":  schema,
			},
		})
	}
	raw, err := json.Marshal(out)
	if err != nil {
		return "", err
	}
	return string(raw), nil
}

// oipMessages keeps tool calls paired with their results. Flattening those
// blocks into the prompt string drops the pairing, and the model calls the
// tool again.
func oipMessages(r Request) (string, error) {
	var out []map[string]any
	if r.System != "" {
		out = append(out, map[string]any{"role": "system", "content": r.System})
	}
	for _, msg := range r.Messages {
		var texts []string
		var calls []map[string]any
		for _, block := range msg.Content {
			switch b := block.(type) {
			case Text:
				texts = append(texts, b.Text)
			case ToolUse:
				calls = append(calls, map[string]any{
					"id":   b.ID,
					"type": "function",
					"function": map[string]any{
						"name":      b.Name,
						"arguments": string(b.Input),
					},
				})
			case ToolResult:
				content := b.Content
				if b.IsError {
					content = "Error: " + content
				}
				out = append(out, map[string]any{
					"role":         "tool",
					"tool_call_id": b.ToolUseID,
					"content":      content,
				})
			case Reasoning:
			default:
				return "", fmt.Errorf("llm: unknown block")
			}
		}
		text := strings.Join(texts, "\n\n")
		switch {
		case msg.Role == Assistant && (text != "" || len(calls) > 0):
			item := map[string]any{"role": "assistant"}
			if text != "" {
				item["content"] = text
			}
			if len(calls) > 0 {
				item["tool_calls"] = calls
			}
			out = append(out, item)
		case msg.Role == User && text != "":
			out = append(out, map[string]any{"role": "user", "content": text})
		}
	}
	if len(out) == 0 {
		return "", nil
	}
	raw, err := json.Marshal(out)
	if err != nil {
		return "", err
	}
	return string(raw), nil
}

type oipTool struct {
	ID        string          `json:"id"`
	Name      string          `json:"name"`
	Arguments json.RawMessage `json:"arguments"`
}

func oipYield(resp *inference.ModelInferResponse, yield func(Chunk, error) bool) bool {
	texts := map[string]string{}
	for _, out := range resp.GetOutputs() {
		if contents := out.GetContents().GetBytesContents(); len(contents) > 0 {
			texts[out.GetName()] = string(contents[0])
		}
	}
	if delta := texts["text_delta"]; delta != "" && !yield(TextDelta{Text: delta}, nil) {
		return false
	}
	if text := texts["completion"]; text != "" && !yield(Text{Text: text}, nil) {
		return false
	}
	if raw := paramString(resp, "tool_calls"); raw != "" {
		var calls []oipTool
		if json.Unmarshal([]byte(raw), &calls) == nil {
			for _, call := range calls {
				args := call.Arguments
				if len(args) == 0 {
					args = []byte("{}")
				}
				if !yield(ToolUse{ID: call.ID, Name: call.Name, Input: args}, nil) {
					return false
				}
			}
		}
	}
	reason := paramString(resp, "finish_reason")
	if reason == "" && texts["completion"] == "" && texts["text_delta"] == "" {
		return true
	}
	if in, out := paramInt(resp, "prompt_tokens"), paramInt(resp, "tokens_used"); in != 0 || out != 0 {
		if !yield(Usage{In: in, Out: out}, nil) {
			return false
		}
	}
	if reason == "" {
		return true
	}
	stop := StopEnd
	switch reason {
	case "length":
		stop = StopMaxTokens
	case "cancelled", "superseded":
		stop = StopRefusal
	}
	return yield(Stop{Reason: stop}, nil)
}

func paramString(resp *inference.ModelInferResponse, name string) string {
	return resp.GetParameters()[name].GetStringParam()
}

func paramInt(resp *inference.ModelInferResponse, name string) int64 {
	return resp.GetParameters()[name].GetInt64Param()
}

func oipErr(err error) error {
	if st, ok := status.FromError(err); ok {
		switch st.Code() {
		case codes.Unauthenticated, codes.PermissionDenied:
			return &Error{Kind: ErrAuth, Err: err}
		case codes.InvalidArgument, codes.FailedPrecondition:
			return &Error{Kind: ErrInvalid, Err: err}
		case codes.ResourceExhausted:
			return &Error{Kind: ErrRateLimited, Err: err}
		default:
			return &Error{Kind: ErrUnavailable, Err: err}
		}
	}
	return &Error{Kind: ErrUnavailable, Err: err}
}
