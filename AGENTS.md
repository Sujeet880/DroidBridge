# DroidBridge — Agent Working Rules

These rules are mandatory for all agents working in the DroidBridge monorepo.

1. macOS agent owns the `macOS/` directory.
2. Android agent owns the `Android/` directory.
3. Neither agent may independently modify the other platform's source code.
4. Shared specifications and protocol changes require Master Control approval.
5. macOS development uses `dev/macos`.
6. Android development uses `dev/android`.
7. The `main` branch is the stable integration branch.
8. Do not directly push platform development changes to `main`.
9. Commit and push after meaningful development milestones.
10. Never force-push, delete branches or overwrite another agent's changes.
11. Check Git status before modifying, merging or switching branches.
12. Read the latest approved shared documentation before starting development.
13. Never commit credentials, private keys, signing keystores, personal files or machine-specific secrets.
14. Perform physical-device testing before marking features as verified.
15. Report blockers clearly instead of silently changing project requirements.
