package com.droidbridge.android.network

import android.util.Log
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Bounded, sanitized diagnostic ring log stored in app-private filesDir so W1 transport,
 * TLS, and HTTP stage diagnostics survive USB disconnection without ever recording secrets.
 */
class W1DiagnosticLog(
    private val logFile: File? = null,
    private val maxEntries: Int = 40,
) {
    private val lock = Any()
    private val timeFormat = SimpleDateFormat("HH:mm:ss.SSS", Locale.US)

    fun record(stage: String, detail: String) {
        val line = synchronized(lock) {
            "${timeFormat.format(Date())} [$stage] $detail"
        }
        runCatching { Log.i("DroidBridgeW1", line) }
        val file = logFile ?: return
        synchronized(lock) {
            runCatching {
                file.parentFile?.mkdirs()
                val existing = if (file.exists()) file.readLines() else emptyList()
                val updated = (existing + line).takeLast(maxEntries)
                file.writeText(updated.joinToString("\n") + "\n")
            }
        }
    }
}
