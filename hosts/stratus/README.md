# MCP Hub

Envoy serves Streamable HTTP at `http://stratus:30694/mcp` on the Tailscale IPv4 address.
Only `yzx9-ws` is allowed. **Any process on that machine can use the granted write tools.**
Keep the tailnet policy restricted and bypass HTTP proxies for `stratus`.

`envoy.service` resolves both IPv4 addresses at startup using the workstation's stable Tailscale
node ID, not DNS. Restart the service if an address changes. If the workstation is re-enrolled,
verify its new ID on the workstation (`tailscale status --json | jq -r .Self.ID`) and update
`--arg peer` in `envoy_nixos/default.nix`. A missing or ambiguous peer prevents startup.
No configured backends means no listener or firewall opening.

## Dot Assistant

The default grant intentionally requests **seven scopes**: `dot.devices:read`,
`dot.device.status:read`, `dot.device.tasks:read`, `dot.device.settings:read`,
`dot.device.settings:write`, `dot.device.content:write` and `dot.device.tasks:write`.
This includes changing settings, sending content and editing or deleting scheduled tasks.
An optional `scope` string in the credential replaces the entire list. For example, to limit
access to device discovery and status, use this JSON with a [personal OAuth client](https://dot.mindreset.tech/docs/service/open/personal/create_oauth_client):

```json
{ "client_id": "…", "client_secret": "…", "scope": "dot.devices:read dot.device.status:read" }
```

Only the r6s system and recovery identities can decrypt the existing ciphertext. To **replace**
it from the workstation without decrypting it, supply the complete JSON on stdin from a
password manager or a protected file outside the checkout. Do not put secrets in shell history.
For interactive edits of existing values, use agenix with an authorized identity instead.

```sh
just edit-secret dot-oauth.age < /secure/path/to/replacement.json
git add secrets/dot-oauth.age
just deploy stratus
```

Dot uses `client_secret_basic` on a private token listener. The listener checks the returned
scope set against the actual request and rejects malformed grants before Envoy caches them.
The first token request may precede the listener and return 503. Allow a minute for the retry
before testing `tools/list` and `dot_list_devices`. Check `journalctl -u envoy` on r6s if
failures persist. After an ambiguous write, verify device state before trying again.

## Aggregation

Extend `servers` in `envoy_nixos/default.nix` outside the `hasDot` condition for another
Streamable HTTP server (HTTPS or loopback HTTP, including the endpoint path). For example, a
local adapter could listen at `http://127.0.0.1:9000/mcp`. A stdio-only server needs a separate
HTTP bridge. Use a distinct credential and restart trigger for each OAuth backend.

The same Envoy MCP router handles one or many servers. With multiple servers, tool names have
prefixes such as `dot__`. Only `MCP-Protocol-Version` is forwarded from client-controlled
headers. The router synthesizes session and transport headers. The request limit is 10 MiB
including encoded image data and the JSON envelope. Backend calls have a 120-second deadline.
The compatibility filters handle finite initialization and discovery responses, following up
to 32 pages (10 MiB) per backend. Tool calls are never replayed. Run
`nix build --no-link .#checks.x86_64-linux.mcp-hub` when upgrading Envoy.
