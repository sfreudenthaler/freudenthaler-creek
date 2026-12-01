package com.sfreudenthaler.creek

import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class FetchTest {
    private var calls = 0

    /** A client that answers [codes] in order (the last one repeats) and counts calls, so no server is needed. */
    private fun get(vararg codes: Int): String {
        val http = OkHttpClient.Builder().addInterceptor { chain ->
            Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1)
                .code(codes[minOf(calls++, codes.lastIndex)]).message("").body("ok".toResponseBody()).build()
        }.build()
        return fetch(http, "http://panel.test/".toHttpUrl(), pauseMs = 0) { it.string() }
    }

    private fun error(vararg codes: Int) = assertThrows(XtreamException::class.java) { get(*codes) }

    @Test
    fun serverErrorIsRetriedUntilItClears() {
        assertEquals("ok", get(503, 503, 200))
        assertEquals(3, calls)
    }

    @Test
    fun serverErrorThatNeverClearsGivesUpRetryable() {
        val e = error(503)
        assertEquals("Server error 503", e.message)
        assertEquals(true, e.retryable)
        assertEquals(8, calls)
    }

    @Test
    fun clientErrorsAreNotRetried() {
        assertEquals(false, error(401).retryable)
        assertEquals(1, calls)
        calls = 0
        assertEquals(false, error(404).retryable)
        assertEquals(1, calls)
    }
}
