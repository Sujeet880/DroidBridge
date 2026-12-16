# DroidBridge — Android UI/UX Implementation Guidelines

Permanent design reference for all Android screens (`W1`, `W2`, `W3`, `W4`, Phase 3, Phase 4, and release). Implements the approved **Concept 02 — Liquid Glass** Production Visual Design Specification.

## 1. Design Philosophy

**Simple on the outside. Powerful on the inside.**
- Neutral midnight-black and graphite Liquid Glass surfaces (`#101115` background, `#1C1E23` surface, `#292D33` elevated surface, `#353B43` glass surface), sage-green primary accents (`#D0DDBA` / `#B8CD97`), crisp alabaster typography (`#F5F5F7`), subtle top-edge specular borders (`#393E46`), muted folder gold (`#D8B66E`), and native system typography.
- Cached gradient brushes and specular highlights in `LiquidGlassSurface` ensure smooth 60fps scrolling on API 26–37 without expensive continuous backdrop blur over scrolling lists.
- Equal-height multi-column tiles (`IntrinsicSize.Max` + `fillMaxHeight()` + `minLines = 2`), date-grouped compact glass activity timelines (`Today`, `Yesterday`, localized dates with per-row time, directional icons, subtle status dots with accessibility semantics, and thumbnails), read-only identity rows with focused edit dialogs, and 3-option segmented theme selectors ensure consistent layout across normal and increased font scaling.
- No Material blue/purple accents, neon colors, decorative clutter, or dynamic wallpaper-driven colors.

## 2. Color Tokens (`ui/theme/Color.kt`)

### Dark Theme (Flagship Default)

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
