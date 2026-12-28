package llm

import (
	"context"
	"encoding/json"
	"net"
	"testing"

	"google.golang.org/grpc"
	"google.golang.org/grpc/credentials/insecure"

	inference "github.com/helixdb/helix-foundry/backend/agent/llm/oipwire/inference"
)

type oipFake struct {
	inference.UnimplementedGRPCInferenceServiceServer
}

func (oipFake) ModelStreamInfer(stream grpc.BidiStreamingServer[inference.ModelInferRequest, inference.ModelInferResponse]) error {
	req, err := stream.Recv()
	if err != nil {
		return err
	}
	delta := &inference.ModelInferResponse{ModelName: req.GetModelName(), Id: req.GetId()}
	delta.Outputs = []*inference.ModelInferResponse_InferOutputTensor{{
		Name: "text_delta", Datatype: "BYTES", Shape: []int64{1},
		Contents: &inference.InferTensorContents{BytesContents: [][]byte{[]byte("pon")}},
	}}
	if err := stream.Send(delta); err != nil {
		return err
	}
	done := &inference.ModelInferResponse{ModelName: "Qwen", Id: req.GetId()}
	done.Outputs = []*inference.ModelInferResponse_InferOutputTensor{{
		Name: "completion", Datatype: "BYTES", Shape: []int64{1},
		Contents: &inference.InferTensorContents{BytesContents: [][]byte{[]byte("pong")}},
	}}
	done.Parameters = map[string]*inference.InferParameter{
		"finish_reason": {ParameterChoice: &inference.InferParameter_StringParam{StringParam: "stop"}},
		"model":         {ParameterChoice: &inference.InferParameter_StringParam{StringParam: "Qwen"}},
		"prompt_tokens": {ParameterChoice: &inference.InferParameter_Int64Param{Int64Param: 3}},
		"tokens_used":   {ParameterChoice: &inference.InferParameter_Int64Param{Int64Param: 1}},
		"tool_calls": {ParameterChoice: &inference.InferParameter_StringParam{
			StringParam: `[{"id":"c1","name":"ask","arguments":{"q":"overdue"}}]`,
		}},
	}
	return stream.Send(done)
}

func TestOIPStreamReadsTheSameFramesTheEngineForwards(t *testing.T) {
	lis, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	srv := grpc.NewServer()
	inference.RegisterGRPCInferenceServiceServer(srv, oipFake{})
	go srv.Serve(lis)
	t.Cleanup(srv.Stop)

	conn, err := grpc.NewClient(lis.Addr().String(), grpc.WithTransportCredentials(insecure.NewCredentials()))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = conn.Close() })

	model := &oipModel{capability: "thinking", conn: conn}
	var deltas, text string
	var tools []ToolUse
	var stop Stop
	var usage Usage
	for chunk, err := range model.Stream(context.Background(), Request{
		System: "Be brief.", MaxOutput: 32,
		Messages: []Message{{Role: User, Content: []Block{Text{Text: "Who is overdue?"}}}},
	}) {
		if err != nil {
			t.Fatal(err)
		}
		switch c := chunk.(type) {
		case TextDelta:
			deltas += c.Text
		case Text:
			text = c.Text
		case ToolUse:
			tools = append(tools, c)
		case Usage:
			usage = c
		case Stop:
			stop = c
		}
	}
	if deltas != "pon" || text != "pong" || stop.Reason != StopEnd || usage.In != 3 || usage.Out != 1 {
		t.Fatalf("delta %q text %q stop %q usage %+v", deltas, text, stop.Reason, usage)
	}
	if len(tools) != 1 || tools[0].Name != "ask" || tools[0].ID != "c1" || string(tools[0].Input) != `{"q":"overdue"}` {
		t.Fatalf("tools %+v", tools)
	}
	sent := oipRequest("thinking", Request{MaxOutput: 32, Messages: []Message{{Content: []Block{Text{Text: "hi"}}}}})
	if sent.GetModelName() != "thinking" || sent.GetParameters()["max_tokens"].GetInt64Param() != 32 {
		t.Fatalf("request %+v", sent)
	}
}

func TestOIPRequestCarriesToolsAndTheirResults(t *testing.T) {
	sent := oipRequest("thinking", Request{
		System: "Be brief.",
		Tools:  []Tool{{Name: "helix_list_projects", Description: "List projects", InputSchema: json.RawMessage(`{"type":"object"}`)}},
		Messages: []Message{
			{Role: User, Content: []Block{Text{Text: "what projects are in this workspace"}}},
			{Role: Assistant, Content: []Block{ToolUse{ID: "c1", Name: "helix_list_projects", Input: json.RawMessage(`{}`)}}},
			{Role: User, Content: []Block{ToolResult{ToolUseID: "c1", Content: `["gaius"]`}}},
		},
	})
	var tools []map[string]any
	var messages []map[string]any
	for _, in := range sent.GetInputs() {
		raw := string(in.GetContents().GetBytesContents()[0])
		switch in.GetName() {
		case "tools_json":
			if err := json.Unmarshal([]byte(raw), &tools); err != nil {
				t.Fatal(err)
			}
		case "messages_json":
			if err := json.Unmarshal([]byte(raw), &messages); err != nil {
				t.Fatal(err)
			}
		}
	}
	fn, _ := tools[0]["function"].(map[string]any)
	if fn["name"] != "helix_list_projects" {
		t.Fatalf("tools %#v", tools)
	}
	if len(messages) != 4 || messages[2]["role"] != "assistant" || messages[3]["role"] != "tool" {
		t.Fatalf("messages %#v", messages)
	}
	if messages[3]["tool_call_id"] != "c1" || messages[3]["content"] != `["gaius"]` {
		t.Fatalf("result %#v", messages[3])
	}
}
