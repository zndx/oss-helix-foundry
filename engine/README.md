# Foundry lattice engine

Helix Foundry joins the signals lattice as its own peer. The process is
hand-rolled, the way Metabase's `mbengine` and the Ægir and Gaius engines are:
it registers four gRPC services on one port, and it does not import the
published `signals-engine` package.

| Claim | Value |
| --- | --- |
| project (`Status.project`) | `foundry` |
| capability | `ontology` (the product; healthy when the site or the API answers) |
| gRPC | `:51051` |
| native service | `foundry.engine.FoundryEngine` |
| product service | `zndx.foundry.v1.Foundry` (workspaces, Helix read and write, ask) |
| federation service | `zndx.engine.v1.Engine` |
| inference | `inference.GRPCInferenceService` (live, no resident model) |
| protocol | `components/signals-protocol`, pinned to `971c35e` (`zndx.foundry.v1`) |

`:51051` is the next lattice port after `signals-hardware` `:50951`. Foundry
hosts no inference model, so `Status.endpoints` never names `thinking` or
`instruct`. With `FOUNDRY_ENGINE_FORWARD` set, `Complete`, `ModelInfer` and
`ModelStreamInfer` forward to a peer that does. One client, `OipClient`,
speaks `inference.GRPCInferenceService`. A signals peer is chosen with
`Engine/Status` and then `ModelReady`. A server with no `Engine` face (direct
OIP) is chosen with `ModelReady` alone. `Complete` lowers onto the same
`ModelInferRequest` a direct caller builds.

```bash
FOUNDRY_ENGINE_FORWARD=gaius uv run --project engine --group dev python -m foundry_engine
```

`gaius` is `127.0.0.1:50051`. A comma-separated `host:port` list is the seed
list. The first stream frame is `progress` (`phase=routing`); the peer's
frames follow unchanged.

The process Announces itself on a timer, the way Metabase does. The target is
`FOUNDRY_ENGINE_DIRECTORY`, else `SIGNALS_ENGINE_TARGET`, else the Signals hub
at `127.0.0.1:50551`. `FOUNDRY_ENGINE_DIRECTORY=none` announces nowhere.
`engine_target` and `Status.surfaces` use `FOUNDRY_ADVERTISE_HOST` or
`SIGNALS_ADVERTISE_HOST`, else this machine's name. A loopback URL is not
advertised, and a loopback engine address is not announced. The surface's
`healthy` bit is the site probe.

Founder's turns call this process when foundry is started with
`foundry.engine.target` (`HELIX_FOUNDRY__ENGINE__TARGET=127.0.0.1:51051`).
The Go client is `llm.NewOIP`, the same OIP service. The capability is the
workspace's Questions model name, or `thinking` when none is configured. A
send is accepted without a workspace provider while that target is set.

The native face lists four components: the site, the API (REST, MCP, and HTTP
Ask), the ontology agent, and Founder. Founder has no process of its own; it
is healthy when the API answers. Probes are unauthenticated HTTP GETs. A
refusal still counts as up. Nothing in a probe or in `Status` is a credential.

## Run

From the repository root, with [uv](https://docs.astral.sh/uv/):

```bash
uv run --project engine --group dev python -m foundry_engine
```

```bash
grpcurl -plaintext 127.0.0.1:51051 zndx.engine.v1.Engine/Status
grpcurl -plaintext -d '{"kind":"SERVER_QUERY_KIND_SURFACES"}' \
  127.0.0.1:51051 zndx.engine.v1.Engine/ServerQuery
grpcurl -plaintext 127.0.0.1:51051 foundry.engine.FoundryEngine/ListComponents
grpcurl -plaintext 127.0.0.1:51051 zndx.foundry.v1.Foundry/GetWorkspace
grpcurl -plaintext -H 'x-signals-project: signals-hardware' -d '{}' \
  127.0.0.1:51051 zndx.foundry.v1.Foundry/JoinWorkspace
```

| Variable | Meaning |
| --- | --- |
| `FOUNDRY_ENGINE_BIND` | Bind address. Default `127.0.0.1`. |
| `FOUNDRY_ENGINE_PORT` | Default `51051`. |
| `FOUNDRY_PRIMARY_UI` | Advertised site. A loopback URL is omitted unless `FOUNDRY_ADVERTISE_HOST` rewrites it. |
| `FOUNDRY_SITE_URL` | Probe target for the site. Default `http://127.0.0.1:3000`. Set empty to mark it unconfigured. |
| `FOUNDRY_API_URL` | Probe target for the API. Default `http://127.0.0.1:8081`. |
| `FOUNDRY_ONTOLOGY_AGENT_URL` | Probe target for an external ontology agent. Default empty: this process serves `ontology_agent.v1.Agent`, and model steps go to the thinking peer. |
| `FOUNDRY_ENGINE_PEERS` | `name=host:port` pairs, comma-separated, returned by `ServerQuery` PEERS. |
| `FOUNDRY_ENGINE_DIRECTORY` | When set, Announce this engine to that `host:port` every 30 seconds. |
| `FOUNDRY_ADVERTISE_HOST` | Hostname other engines dial. Loopback is never published as a surface. |

`ServerQuery` answers REMOTES, PEERS (configured plus Announce), SURFACES, and
SOURCE_POSTURE. Other kinds return the project name and an empty payload.

Regenerate stubs after a protocol or native-proto change:

```bash
engine/compile_protos.sh
```

Tests:

```bash
uv run --project engine --group dev pytest
```
