# DroidBridge — Android UI/UX Implementation Guidelines

Permanent design reference for all Android screens (`W1`, `W2`, `W3`, `W4`, Phase 3, Phase 4, and release). Implements the Master Control Production UI/UX and Visual Design Specification v1.0.

## 1. Design Philosophy

**Simple on the outside. Powerful on the inside.**
- Warm charcoal dark backgrounds, muted sage-green primary accent, soft ivory typography, subtle olive-toned surfaces, restrained muted gold accents, and native system typography (Roboto).
- No Material blue/purple accents, pure black/white large surfaces, neon colors, decorative illustrations, or heavy shadows.
- Dynamic wallpaper-driven colors are disabled.

## 2. Color Tokens (`ui/theme/Color.kt`)

### Dark Theme (Flagship Default)

| Token | HEX |
| --- | --- |
| Background | `#191B18` |
| Surface | `#282B24` |
| Navigation Surface | `#131512` |
| Elevated Surface | `#30342B` |
| Primary Accent | `#C2CB9C` |
| On Primary | `#191B18` |
| Primary Text | `#EEEBDD` |
| Secondary Text | `#B0B2A6` |
| Tertiary Text | `#858A7E` |
| Border / Divider | `#393D34` |
| Selected Surface | `#363D2E` |
| Disabled Surface | `#292C26` |
| Disabled Text | `#777B71` |
| Progress Track | `#34392F` |
| Muted Gold | `#C8A675` |
| Success | `#8DBB87` |
| Warning | `#D4B078` |
| Error | `#D98680` |

### Light Theme

| Token | HEX |
| --- | --- |
| Background | `#F4F3EB` |
| Surface | `#E9EBE1` |
| Navigation Surface | `#E2E5DA` |
| Primary Accent | `#505E38` |
| On Primary | `#F7F7EF` |
| Primary Text | `#24271F` |
| Secondary Text | `#606557` |
| Border | `#CDD1C3` |

## 3. Theme Behavior

- New installations default to **Dark** (`ThemeMode.DARK`).
- **Light** and **System default** remain selectable and persist across restarts.
- Status-bar and navigation-bar icon tints always match the active in-app theme (`MainActivity.kt`).

## 4. Typography, Spacing & Shapes

- **Typography (`Type.kt`):** Native `FontFamily.SansSerif`, medium/semibold headings, regular body, tabular numerals (`tnum`) for transfer sizes/progress.
- **Spacing (`Spacing.kt`):** `4.dp` (compact), `8.dp` (related), `12.dp` (component), `16.dp` (standard), `24.dp` (section), `32.dp` (major).
- **Shapes (`Shape.kt`):** `12–16.dp` component corners, `16–20.dp` cards.
- **Accessibility:** Minimum `48.dp` touch targets, system font scaling support, proper edge-to-edge system insets, and states never communicated by color alone.

## 5. Navigation & Information Minimalism

- **Primary Tabs:** `Home`, `Devices`, `History`, `Settings` (4 tabs only).
- **Contextual Flows:** QR pairing (`QrPairingScreen`) and future Send/Browse flows open contextually, never as cluttered extra bottom tabs.
- **No Developer Jargon in Normal UI:** Never show IPs, ports, UUIDs, SPKI pins, TLS versions, raw exceptions, milestone labels, or simulated controls on ordinary screens.
- **Production vs. Demo Isolation:** Normal debug and release builds always run in real-device mode (`WifiDeviceRepository`, empty history/transfers). Mock repositories are used only in unit/automated tests.

## 6. UI Acceptance Checklist

- [ ] Uses `DroidBridgeTheme.colors` / `MaterialTheme` tokens exclusively (no hardcoded blue/purple/hex).
- [ ] Dark mode default verified; Light & System modes switch cleanly with matching system-bar icons.
- [ ] Minimum `48.dp` touch targets and readable text at increased font scaling.
- [ ] No overlapping/clipped text, no technical internals or secrets exposed in UI/logs.
- [ ] Security-sensitive flows (QR pairing, pinning, unpairing) surface clear, actionable user messages.
