# DroidBridge — Liquid Glass Production Design System (Concept 02)

**Design Authority:** Concept 02 — Liquid Glass (Approved for Android & macOS).

---

## 1. Dark Theme Tokens (Default)

| Token | HEX | Usage |
| --- | --- | --- |
| Background | `#101115` | Primary midnight-black canvas |
| Surface | `#1C1E23` | Glass card base & floating nav container |
| Elevated Surface | `#292D33` | Icon badges, dialogs, chip containers |
| Glass Surface | `#353B43` | Highlighted glass surfaces |
| Primary Accent | `#D0DDBA` | Primary sage actions, active pills |
| Strong Accent | `#B8CD97` | Active borders, gradients |
| On Primary | `#101115` | Text/icons on sage capsules |
| Primary Text | `#F5F5F7` | Headings, titles, primary labels |
| Secondary Text | `#B9BDC7` | Subtitles, metadata |
| Tertiary Text | `#858C98` | Timestamps, footers |
| Border / Divider | `#393E46` | Specular card borders & list dividers |
| Folder Accent | `#D8B66E` | Folder icons & warm highlights |
| Success | `#91C988` | Connected state, completed dot |
| Error | `#EF8989` | Failed dot, destructive actions |

---

## 2. Core Component Rules

- **Glass Surfaces:** Neutral graphite gradients with top-edge specular border (`1.dp`) and `16–26.dp` corner radii. Avoid continuous backdrop blur over scrolling lists.
- **Home:** Brand mark header, compact connected Mac card, `Send Files` hero card with circular sage Send button, `Text Bridge` shortcut, equal-height 2-column `File Access` tiles (`Browse Mac`, `Share Phone Folders`), compact `Recent Activity`, and floating bottom navigation.
- **History:** Compact date-grouped timeline (`Today`, `Yesterday`, localized dates) inside grouped glass cards, `CallMade`/`CallReceived` direction icons, `8.dp` status indicator dots (Green/Grey/Red/Amber) with accessibility semantics, individual timestamps, thumbnails, and overflow `Clear History`.
- **Settings:** Compact read-only Device Identity row with Edit modal, 3-option segmented Appearance selector (`Light`, `Dark`, `System`), compact `Receiving Destination` & `Notifications` & `Background Availability` rows, equal-height `Storage Access` & `Trusted Devices` tiles, and separate `About` modal + version footer.
- **Phone Storage Access:** Clear `Selected Folders` vs optional `Full Shared Storage` selector (no PRO badges or paid tiers).
