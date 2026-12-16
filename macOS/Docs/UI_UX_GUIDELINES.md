# DroidBridge — macOS UI/UX Implementation Guidelines

Permanent design reference for the native macOS desktop application (`DroidBridgeApp`). Aligns the accepted USB Edition `1.0.2` Finder-like dual-pane workflow with the cross-platform **Concept 02 — Liquid Glass** Visual Design Specification.

## 1. Design Philosophy

- **Finder-Like Desktop Productivity:** Compact dual-pane (`Mac | Phone`) browser, collapsible Mac Locations sidebar, breadcrumb navigation, List/Grid modes, Spacebar Quick Look, and contextual USB/Wi-Fi transport switching.
- **Liquid Glass Restraint:** Subtle translucent materials (`liquidGlassSurface` with `.ultraThinMaterial` / `.regularMaterial` + `#353B43` glass tint + top-edge specular border) on headers, status cards, and sheets, falling back to solid `#292D33` / `#1C1E23` when Reduce Transparency is enabled. Scrolling file lists remain crisp and solid for 60fps legibility.
- **No Mobile Clutter:** Avoid oversized cards, fragmented multi-tab workspaces, neon/blue custom accents, or developer diagnostics (IPs, ports, UUIDs, raw errors) in normal UI.

## 2. Color Tokens (`DroidBridgeTheme.swift`)

### Dark Theme (Default)

| Token | HEX |
| --- | --- |
| Background | `#101115` |
| Surface | `#1C1E23` |
| Navigation Surface | `#1C1E23` |
| Elevated Surface | `#292D33` |
| Glass Surface | `#353B43` |
| Primary Accent | `#D0DDBA` |
| Strong Accent | `#B8CD97` |
| On Primary | `#101115` |
| Primary Text | `#F5F5F7` |
| Secondary Text | `#B9BDC7` |
| Tertiary Text | `#858C98` |
| Border / Divider | `#393E46` |
| Selected Surface | `#283024` |
| Disabled Surface | `#202329` |
| Disabled Text | `#6C727D` |
| Progress Track | `#2D323A` |
| Folder Accent | `#D8B66E` |
| Success | `#91C988` |
| Warning | `#D8B66E` |
| Error | `#EF8989` |

### Light Theme

- Background `#F4F3EB`, Surface `#E9EBE1`, Navigation `#E2E5DA`, Glass `#DFE3D6`, Primary Accent `#505E38`, Strong Accent `#43502F`, On Primary `#F7F7EF`, Primary Text `#24271F`, Secondary Text `#606557`, Border `#CDD1C3`.
- Supports **Dark (Default)**, **Light**, and **System** appearances plus `accessibilityReduceTransparency` and `accessibilityReduceMotion`.

## 3. Connection & Privacy Rules

- Expose accurate states (`Connected`, `Temporarily Unavailable`, `Disconnected`, `Authentication Rejected`, `Queued`, `Delivered`, `Failed`) without faking connectivity.
- Never expose private Text Bridge contents in system notifications or logs.
