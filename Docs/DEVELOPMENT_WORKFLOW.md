# DroidBridge — Development Workflow

## Repository & Machine Roles

- **Monorepo:** `https://github.com/Sujeet880/DroidBridge.git`
- **MacBook Air (macOS Agent):** Develops `macOS/` on branch `dev/macos`.
- **MacBook Pro (Android Agent):** Develops `Android/` on branch `dev/android`.
- **Integration Branch:** `main` (managed via Master Control / reviewed merges only).

## Daily Sync Workflow

Before starting work:

```bash
git status
git fetch origin
```

### On MacBook Air (`dev/macos`)

```bash
git switch dev/macos
git pull origin dev/macos
```

### On MacBook Pro (`dev/android`)

```bash
git switch dev/android
git pull origin dev/android
```

## Rules Summary

1. Read `AGENTS.md` and `Docs/MASTER_SPEC.md` before starting any task.
2. Only modify files in your assigned platform directory (`macOS/` or `Android/`).
3. Do not push directly to `main`, force-push, or delete branches.
4. Commit and push after meaningful development milestones.
5. Do not implement networking until `Docs/PROTOCOL.md` is approved by Master Control.
