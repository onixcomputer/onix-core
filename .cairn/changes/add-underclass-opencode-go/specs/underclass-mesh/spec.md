## MODIFIED Requirements

### Requirement: Authenticated loopback gateway

r[onix.underclass.mesh.gateway] A machine that runs the local Underclass pool MAY serve it to Mesh-LLM only through a gateway bound to an IPv4 loopback address. The gateway MUST read the Underclass proxy key from a systemd credential, never from the Nix store, argv or logs. It MUST advertise only catalog entries owned by the Underclass Codex or OpenCode Go backends. For a Codex model it MUST translate the chat completion into a streamed Responses request and translate text, tool calls, usage and finish reasons back into chat-completion streams or objects; fields with the same meaning in both APIs MUST reach Underclass unchanged, and only output-token caps, which the Codex subscription backend rejects, and Mesh-LLM's local chat-template reasoning switches MAY be dropped. For an OpenCode Go model (`opencode-go/<id>`) it MUST forward the chat completion to Underclass's chat-completions API with only Mesh-LLM's chat-template reasoning switches removed, and MUST relay the answer unchanged, writing each streamed event in its own HTTP chunk because Mesh-LLM does not decode the chunk framing of an endpoint's response body. Underclass errors MUST be relayed unchanged.

#### Scenario: Unauthenticated discovery

- GIVEN the gateway holds the current proxy key
- WHEN Mesh-LLM probes `GET /v1/models` without credentials
- THEN the Codex-backed and OpenCode Go-backed Underclass models MUST be returned
- AND Copilot-backed entries MUST NOT be advertised
- AND a stale proxy key MUST surface Underclass's authentication failure

#### Scenario: Translated inference

- GIVEN an enrolled Codex account
- WHEN a client sends streaming, non-streaming or tool-calling chat completions for a Codex model
- THEN Underclass MUST receive a streamed Responses request carrying the translated conversation
- AND the client MUST receive the answer, indexed tool calls, usage and finish reason in chat-completions form

#### Scenario: OpenCode Go passthrough

- GIVEN an enrolled OpenCode Go key
- WHEN a client sends a chat completion for an `opencode-go/` model with output caps, reasoning effort, sampling controls and Mesh-LLM's chat-template switches
- THEN Underclass MUST receive the same chat completion without the chat-template switches
- AND a streamed answer MUST reach the client unchanged, one whole event per chunk
- AND a refusal MUST reach the client with its status and `Retry-After`

#### Scenario: Conversation affinity

- GIVEN a client that sends no `prompt_cache_key`, `promptCacheKey` or `session-id`
- WHEN it sends successive turns of one conversation
- THEN every turn MUST carry the same derived affinity key so Underclass keeps the conversation on one pooled account
- AND a client-supplied key MUST be forwarded unchanged

#### Scenario: Unsupported parameter

- GIVEN a request with a sampling control the Codex backend rejects
- WHEN it passes through the gateway
- THEN the backend's rejection MUST reach the client instead of the control being silently removed

### Requirement: Private mesh route

r[onix.underclass.mesh.route] Britton-desktop's Mesh-LLM sidecar MUST register the gateway as its named `underclass` endpoint while keeping its primary endpoint and research plugin. Every named `openai-endpoint` entry MUST identify itself with its configured plugin name so Mesh-LLM loads it. Remote mesh peers MUST discover the Underclass Codex and OpenCode Go models and receive real answers through mesh transport.

#### Scenario: Remote peer uses the pool

- GIVEN the desktop sidecar, gateway and Underclass service are healthy
- WHEN a remote peer lists models and sends chat-completions and Responses requests to its own loopback Mesh-LLM API
- THEN the Underclass Codex and OpenCode Go models MUST be listed
- AND streaming, non-streaming and tool-calling requests for a model with remaining quota MUST return real answers from the desktop pool
