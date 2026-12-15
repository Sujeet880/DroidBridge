package com.droidbridge.android.data.remotefs

/**
 * Enforces the Master Control production gate for Phase 3 remote mutations
 * (`upload`, `mkdir`, `rename`, `delete`).
 *
 * Remains disabled in production until PR #2 is merged into `main` and physical
 * cross-platform R4 interoperability is verified.
 */
object RemoteFsSecurityGate {
    const val REMOTE_MUTATIONS_ENABLED = false

    @Volatile
    internal var testOverride: Boolean? = null

    fun isRemoteMutationsEnabled(): Boolean = testOverride ?: REMOTE_MUTATIONS_ENABLED
}
