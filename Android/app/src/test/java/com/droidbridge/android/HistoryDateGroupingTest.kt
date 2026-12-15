package com.droidbridge.android

import com.droidbridge.android.model.HistoryDateGrouping
import com.droidbridge.android.model.TransferDirection
import com.droidbridge.android.model.TransferRecord
import com.droidbridge.android.model.TransferStatus
import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.LocalDateTime
import java.time.ZoneOffset
import java.util.Locale

class HistoryDateGroupingTest {

    private fun recordWith(
        timestampLabel: String,
        timestampEpochMs: Long? = null,
    ) = TransferRecord(
        id = "rec-1",
        fileName = "photo.jpg",
        sizeBytes = 1024L,
        deviceId = "mac-1",
        deviceName = "MacBook Air",
        direction = TransferDirection.SENT,
        status = TransferStatus.COMPLETED,
        timestampLabel = timestampLabel,
        timestampEpochMs = timestampEpochMs,
        isSimulated = false,
    )

    @Test
    fun groupsEpochTimestampsIntoTodayYesterdayAndCalendarDate() {
        val zone = ZoneOffset.UTC
        val now = LocalDateTime.of(2026, 12, 16, 14, 30).toInstant(zone).toEpochMilli()
        val todayRec = recordWith("unused", LocalDateTime.of(2026, 12, 16, 1, 57).toInstant(zone).toEpochMilli())
        val yesterdayRec = recordWith("unused", LocalDateTime.of(2026, 12, 15, 22, 12).toInstant(zone).toEpochMilli())
        val olderRec = recordWith("unused", LocalDateTime.of(2026, 12, 14, 9, 5).toInstant(zone).toEpochMilli())

        val todayFmt = HistoryDateGrouping.format(todayRec, now, zone, Locale.US)
        val yesterdayFmt = HistoryDateGrouping.format(yesterdayRec, now, zone, Locale.US)
        val olderFmt = HistoryDateGrouping.format(olderRec, now, zone, Locale.US)

        assertEquals("Today", todayFmt.dateGroupLabel)
        assertEquals("Yesterday", yesterdayFmt.dateGroupLabel)
        assertEquals("Dec 14, 2026", olderFmt.dateGroupLabel)
        assertEquals("1:57 AM", todayFmt.timeLabel.replace('\u202F', ' '))
    }

    @Test
    fun parsesLegacyShortDateTimeLabelsWithoutCommaOrWithComma() {
        val zone = ZoneOffset.UTC
        val now = LocalDateTime.of(2026, 12, 16, 14, 30).toInstant(zone).toEpochMilli()

        val commaFmt = HistoryDateGrouping.format(recordWith("12/16/26, 1:57 AM"), now, zone, Locale.US)
        val spaceFmt = HistoryDateGrouping.format(recordWith("12/15/26 10:12 PM"), now, zone, Locale.US)

        assertEquals("Today", commaFmt.dateGroupLabel)
        assertEquals("1:57 AM", commaFmt.timeLabel.replace('\u202F', ' '))
        assertEquals("Yesterday", spaceFmt.dateGroupLabel)
        assertEquals("10:12 PM", spaceFmt.timeLabel.replace('\u202F', ' '))
    }
}
