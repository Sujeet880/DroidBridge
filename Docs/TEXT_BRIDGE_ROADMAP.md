# DroidBridge — Text Bridge Roadmap

- **Protocol Baseline:** [TEXT_BRIDGE_PROTOCOL.md](TEXT_BRIDGE_PROTOCOL.md) (v1.0 — Approved)
- **Transport Baseline:** [PROTOCOL.md](PROTOCOL.md) (v1.0 — Approved)
- **Fixtures:** [../Shared/TEXT_BRIDGE_FIXTURES.json](../Shared/TEXT_BRIDGE_FIXTURES.json)

---

## Milestones & Acceptance Gates

### TB-1 — Shared Contract & Capability Negotiation
- Publish `Docs/TEXT_BRIDGE_PROTOCOL.md`, `Shared/TEXT_BRIDGE_FIXTURES.json`, `Docs/TEXT_BRIDGE_ROADMAP.md`, and `Docs/CHANGELOG.md`.
- Advertise additive capability `"text_bridge_v1"` in `GET /v1/info`; preserve legacy peer compatibility.

### TB-2 — Android Text Bridge & Share Intake (`dev/android`)
- Pinned HTTPS client for `POST /v1/text/messages`, `GET /v1/text/inbox` (~2s foreground polling), and `POST /v1/text/messages/{messageId}/ack`.
- Compact Text Bridge screen with trusted-device selector, multiline editor, always-visible `Paste`, `Clear`, `Send Text`, sending/delivered/failed states, received list with `Copy`, expandable previews, delete, `Clear All`, and Home shortcut.
- Extend Android Share Menu (`ACTION_SEND`, `text/plain`, `EXTRA_TEXT`) to prefill Text Bridge without bypassing explicit destination selection and Send.
- Memory-only received history (max 20 entries), immediate clear on pairing revocation, no clipboard monitoring, no content logging.

### TB-3 — macOS Server & Cross-Platform Acceptance (`dev/macos` + physical)
- macOS HTTPS endpoints for `/v1/text/messages`, `/v1/text/inbox`, `/v1/text/messages/{messageId}/ack` with 64 KiB UTF-8 limit, 50-message per-pair queue, 10-minute expiry, 201/200/409 semantics, and pair isolation.
- Physical bidirectional verification across English, Hindi/Unicode, emojis, multiline/whitespace preservation, duplicate/conflict handling, and revocation.
