"""Open Inference Protocol tensors for one completion.

This is the only place a prompt becomes a ModelInferRequest, and the only
place a ModelInferResponse becomes text. Engine/Complete lowers through
these functions. A direct OIP call builds the same request. The bytes match,
which is the check that the signals convenience face is the OIP face.
"""

from __future__ import annotations

import json
from dataclasses import dataclass

from foundry_engine.generated.inference import open_inference_grpc_pb2 as opb

_TEXT = (
    "prompt",
    "system_prompt",
    "json_schema",
    "tools_json",
    "messages_json",
)


@dataclass(frozen=True)
class Completion:
    """What a caller asks a model for. The capability is the OIP model name."""

    capability: str
    prompt: str = ""
    system_prompt: str = ""
    max_tokens: int = 0
    temperature: float = 0.0
    json_schema: str = ""
    tools_json: str = ""
    messages_json: str = ""
    request_id: str = ""


@dataclass(frozen=True)
class Frame:
    """One ModelInferResponse, read as the stream vocabulary in oip_stream.md."""

    text_delta: str = ""
    completion: str = ""
    reasoning_delta: str = ""
    reasoning: str = ""
    progress: str = ""
    finish_reason: str = ""
    model: str = ""
    capability: str = ""
    prompt_tokens: int = 0
    completion_tokens: int = 0
    tool_calls_json: str = ""


def infer_request(call: Completion) -> opb.ModelInferRequest:
    """The ModelInferRequest both a direct caller and Complete send."""
    request = opb.ModelInferRequest(model_name=call.capability or "", id=call.request_id)
    texts = {
        "prompt": call.prompt,
        "system_prompt": call.system_prompt,
        "json_schema": call.json_schema,
        "tools_json": call.tools_json,
        "messages_json": call.messages_json,
    }
    for name in _TEXT:
        value = texts[name]
        if not value:
            continue
        tensor = request.inputs.add()
        tensor.name = name
        tensor.datatype = "BYTES"
        tensor.shape.append(1)
        tensor.contents.bytes_contents.append(value.encode("utf-8"))
    if call.max_tokens:
        request.parameters["max_tokens"].int64_param = int(call.max_tokens)
    if call.temperature:
        request.parameters["temperature"].double_param = float(call.temperature)
    return request


def completion_of_complete(request) -> Completion:
    """Lower a zndx.engine.v1.CompleteRequest onto Completion.

    The argument is the generated CompleteRequest. It is not annotated as
    that type so this module does not import the engine proto: OIP stays the
    dependency, and Complete is a caller.
    """
    return Completion(
        capability=request.capability or "",
        prompt=request.prompt or "",
        system_prompt=request.system_prompt or "",
        max_tokens=int(request.max_tokens or 0),
        temperature=float(request.temperature or 0.0),
        json_schema=request.json_schema or "",
        tools_json=getattr(request, "tools_json", "") or "",
        messages_json=getattr(request, "messages_json", "") or "",
    )


def _bytes_of(tensor) -> str:
    if tensor.contents.bytes_contents:
        return tensor.contents.bytes_contents[0].decode("utf-8")
    return ""


def _param_str(params, name: str) -> str:
    if name not in params:
        return ""
    return params[name].string_param


def _param_int(params, name: str) -> int:
    if name not in params:
        return 0
    return int(params[name].int64_param)


def frame_of(response: opb.ModelInferResponse) -> Frame:
    texts = {tensor.name: _bytes_of(tensor) for tensor in response.outputs}
    params = response.parameters
    reasoning = texts.get("reasoning_content") or texts.get("reasoning") or ""
    return Frame(
        text_delta=texts.get("text_delta", ""),
        completion=texts.get("completion", ""),
        reasoning_delta=texts.get("reasoning_delta", ""),
        reasoning=reasoning,
        progress=texts.get("progress", ""),
        finish_reason=_param_str(params, "finish_reason"),
        model=_param_str(params, "model") or response.model_name,
        capability=_param_str(params, "capability") or response.model_name,
        prompt_tokens=_param_int(params, "prompt_tokens"),
        completion_tokens=_param_int(params, "tokens_used") or _param_int(params, "completion_tokens"),
        tool_calls_json=_param_str(params, "tool_calls"),
    )


def progress_frame(request: opb.ModelInferRequest, target: str) -> opb.ModelInferResponse:
    """The forwarder's first frame: where the call is going. Not a token."""
    response = opb.ModelInferResponse(model_name=request.model_name, id=request.id)
    tensor = response.outputs.add()
    tensor.name = "progress"
    tensor.datatype = "BYTES"
    tensor.shape.append(1)
    tensor.contents.bytes_contents.append(
        json.dumps({"phase": "routing", "detail": target}, sort_keys=True).encode()
    )
    return response
