# DroidBridge

Native Android-to-macOS file-sharing ecosystem built with Swift/SwiftUI (macOS) and Kotlin/Jetpack Compose (Android), with zero additional mandatory cost.

## Repository Structure

```text
DroidBridge/
├── macOS/          # Native macOS application (Swift & SwiftUI)
├── Android/        # Native Android application (Kotlin & Jetpack Compose)
├── Shared/         # Shared specifications, schemas, and cross-platform assets
├── Docs/           # Master specifications, protocol governance, plans, and tracking
├── AGENTS.md       # Mandatory multi-agent development rules
├── README.md       # Project overview
└── .gitignore      # Combined macOS and Android ignore rules
```

## Documentation

- [Master Specification](Docs/MASTER_SPEC.md) — Approved product scope, phases, and constraints.
- [Protocol Governance](Docs/PROTOCOL.md) — Draft protocol requirements (requires Master Control approval before implementation).
- [Feature Tracker](Docs/FEATURE_TRACKER.md) — Phase-by-phase feature status across macOS and Android.
- [Test Plan](Docs/TEST_PLAN.md) — Verification and physical-device testing requirements.
- [Development Workflow](Docs/DEVELOPMENT_WORKFLOW.md) — Branching, sync, and multi-agent workflow.
- [Changelog](Docs/CHANGELOG.md) — Repository and specification history.
- [Agent Working Rules](AGENTS.md) — Mandatory rules for macOS and Android agents.

## Branching Model

- `main` — Stable integration branch.
- `dev/macos` — Active macOS development branch (MacBook Air).
- `dev/android` — Active Android development branch (MacBook Pro).
