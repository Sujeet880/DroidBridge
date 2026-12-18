# DroidBridge — Shared QA Defect Tracker

Canonical cross-platform defect log for consolidated integration QA (`v0.5.4` Android `b28691a` ↔ `1.4.0-phase4-test` macOS `334b8bc`).

## Severity Definitions

- **P0:** Security compromise, unauthorized access, or data loss.
- **P1:** Core functionality failure, crashes, or major connectivity failure.
- **P2:** Non-blocking functionality or usability defect.
- **P3:** Minor cosmetic defect.

---

## Defect Log

| ID | Severity | Platform | Affected Build | Summary & Reproduction | Expected vs Actual | Evidence | Owner | Fix Commit | Retest Status |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `DB-QA-001` | P1 | Android | `0.5.2` (`0298da7`) | Staying on `TextBridgeScreen` and switching apps / locking screen suppressed incoming Text Bridge notifications (`_isTextBridgeVisible` stayed `true`). | **Expected:** Notify whenever app is backgrounded.<br>**Actual:** Suppressed while `TextBridgeScreen` remained in back stack. | Fixed in `0.5.3` (`16498a9`) via `visible && isForegroundActive`; unit test + notification channels verified on `Infinix_X6871`. | Android | `16498a9` | **Pending Live Mac Push Retest** |
| `DB-QA-002` | P2 | Android | `0.5.3` (`16498a9`) | Remote `401`/`403` revocation in `markPeerUnauthorized` did not trigger `onPairRevoked` cleanup; background heartbeat `pendingFileOffers`/`pendingTextMessages` waited up to 5s poll cycle. | **Expected:** Immediate grant/relay/text/offer cleanup and immediate poll dispatch.<br>**Actual:** Cleanup only on local remove; up-to-5s poll wait. | Fixed in `0.5.4` (`b28691a`); `67/67` unit tests & `26/26` API 26/29/37 instrumentation passed. | Android | `b28691a` | **Pending Live Mac Retest** |
