package com.sfreudenthaler.creek

import androidx.media3.common.C
import org.junit.Assert.assertEquals
import org.junit.Test

class RetryTest {
    // An overloaded panel turns away most stream requests with a 503, not all: try again quickly, 20 times.
    @Test
    fun busyServerRetriesQuicklyThenGivesUp() {
        for (n in 1..20) assertEquals(500L, loadRetryDelayMs(503, n, normal = 5_000))
        assertEquals(C.TIME_UNSET, loadRetryDelayMs(503, 21, normal = 5_000))
    }

    @Test
    fun otherErrorsKeepSixNormalRetries() {
        for (code in listOf(500, 404, null)) {
            for (n in 1..6) assertEquals(1_000L, loadRetryDelayMs(code, n, normal = 1_000))
            assertEquals(C.TIME_UNSET, loadRetryDelayMs(code, 7, normal = 1_000))
        }
        assertEquals(C.TIME_UNSET, loadRetryDelayMs(null, 1, normal = C.TIME_UNSET)) // e.g. a parse error: never retried
    }
}
