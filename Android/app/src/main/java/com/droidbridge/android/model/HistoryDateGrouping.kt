package com.droidbridge.android.model

import java.text.DateFormat
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale
import java.util.TimeZone

data class FormattedHistoryTimestamp(
    val dateGroupLabel: String,
    val timeLabel: String,
)

object HistoryDateGrouping {

    private val numericDateTimeRegex = Regex("""^(\d{1,2})/(\d{1,2})/(\d{2,4})[,\s\u00A0\u202F]+(.+)$""")
    private val monthDayTimeRegex = Regex("""^([A-Za-z]{3,9}\s+\d{1,2})[,\s]+(.+)$""")

    fun format(
        record: TransferRecord,
        nowEpochMs: Long = System.currentTimeMillis(),
        zoneId: ZoneId = ZoneId.systemDefault(),
        locale: Locale = Locale.getDefault(),
    ): FormattedHistoryTimestamp {
        val today = Instant.ofEpochMilli(nowEpochMs).atZone(zoneId).toLocalDate()
        val epochMs = record.timestampEpochMs
        if (epochMs != null && epochMs > 0L) {
            val zoned = Instant.ofEpochMilli(epochMs).atZone(zoneId)
            return FormattedHistoryTimestamp(
                dateGroupLabel = formatDateGroup(zoned.toLocalDate(), today, locale),
                timeLabel = zoned.toLocalTime().format(
                    DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(locale),
                ),
            )
        }

        val raw = record.timestampLabel.trim()
        if (raw.startsWith("Today", ignoreCase = true)) {
            val time = raw.substringAfter(',', "").trim().ifEmpty { raw }
            return FormattedHistoryTimestamp("Today", time)
        }
        if (raw.startsWith("Yesterday", ignoreCase = true)) {
            val time = raw.substringAfter(',', "").trim().ifEmpty { raw }
            return FormattedHistoryTimestamp("Yesterday", time)
        }

        // Try locale short date-time parsers first
        val parsedInstant = parseShortDateTime(raw, locale, zoneId)
            ?: if (locale != Locale.US) parseShortDateTime(raw, Locale.US, zoneId) else null
        if (parsedInstant != null) {
            val zoned = parsedInstant.atZone(zoneId)
            return FormattedHistoryTimestamp(
                dateGroupLabel = formatDateGroup(zoned.toLocalDate(), today, locale),
                timeLabel = zoned.toLocalTime().format(
                    DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(locale),
                ),
            )
        }

        // Fallback regex for M/d/yy[, ]h:mm a (handles ICU thin/NBSP separators)
        numericDateTimeRegex.matchEntire(raw)?.let { m ->
            val month = m.groupValues[1].toIntOrNull()
            val day = m.groupValues[2].toIntOrNull()
            val rawYear = m.groupValues[3].toIntOrNull()
            val timePart = m.groupValues[4].trim()
            if (month != null && day != null && rawYear != null) {
                val fullYear = if (rawYear < 100) 2000 + rawYear else rawYear
                val localDate = runCatching { LocalDate.of(fullYear, month, day) }.getOrNull()
                if (localDate != null) {
                    return FormattedHistoryTimestamp(
                        dateGroupLabel = formatDateGroup(localDate, today, locale),
                        timeLabel = timePart,
                    )
                }
            }
        }

        monthDayTimeRegex.matchEntire(raw)?.let { m ->
            return FormattedHistoryTimestamp(
                dateGroupLabel = m.groupValues[1].trim(),
                timeLabel = m.groupValues[2].trim(),
            )
        }

        return FormattedHistoryTimestamp(
            dateGroupLabel = raw.substringBefore(',').trim().ifEmpty { "Recent" },
            timeLabel = raw.substringAfter(',', "").trim(),
        )
    }

    fun formatDateGroup(
        date: LocalDate,
        today: LocalDate,
        locale: Locale = Locale.getDefault(),
    ): String = when (date) {
        today -> "Today"
        today.minusDays(1) -> "Yesterday"
        else -> date.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale))
    }

    private fun parseShortDateTime(raw: String, locale: Locale, zoneId: ZoneId): Instant? {
        val normalized = raw.replace('\u202F', ' ').replace('\u00A0', ' ')
        return runCatching {
            val df = DateFormat.getDateTimeInstance(DateFormat.SHORT, DateFormat.SHORT, locale)
            df.timeZone = TimeZone.getTimeZone(zoneId)
            df.parse(normalized)?.toInstant()
        }.getOrNull()
    }
}
