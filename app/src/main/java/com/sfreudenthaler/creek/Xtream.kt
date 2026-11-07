package com.sfreudenthaler.creek

import okhttp3.OkHttpClient

// CONTRACT (owner: data agent). Keep public signatures; add private helpers freely.

data class Account(val server: String, val username: String, val password: String)

data class AccountInfo(
    val status: String,
    /** Epoch ms; null means it never expires. */
    val expiresAt: Long?,
    val maxConnections: Int,
    val activeConnections: Int,
    /** For example ["m3u8", "ts"]. Empty means the panel didn't say. */
    val formats: List<String>,
)

data class Category(val id: String, val name: String)

data class Channel(
    /** stream_id */
    val id: Int,
    val name: String,
    val num: Int,
    val icon: String?,
    /** epg_channel_id; null when blank. */
    val epgId: String?,
    val categoryId: String?,
)

/** Error whose message is safe to show the user. It must never contain credentials. */
class XtreamException(message: String, cause: Throwable? = null) : Exception(message, cause)

object Http {
    const val USER_AGENT = "FreudenthalerCreek/0.1"

    /**
     * The shared client. Sets the UA header and sane timeouts, and follows redirects including https to http.
     * When [insecureTls] is set it trusts any certificate and hostname.
     */
    fun client(insecureTls: Boolean): OkHttpClient = TODO()
}

/** Normalizes a user-typed server URL: trim, default to https://, drop a trailing "/" and "player_api.php". */
fun normalizeServer(input: String): String = TODO()

/** API client. [account].server is already normalized. Suspend functions do their own IO on Dispatchers.IO. */
class Xtream(val account: Account, private val http: OkHttpClient) {
    /** Throws XtreamException: invalid credentials, expired, "Account <status>", network or TLS. */
    suspend fun login(): AccountInfo = TODO()
    suspend fun categories(): List<Category> = TODO()
    suspend fun channels(): List<Channel> = TODO()
    /** [ext] is "m3u8" or "ts". */
    fun streamUrl(channel: Channel, ext: String): String = TODO()
    fun xmltvUrl(): String = TODO()
}

// Pure parsers, unit-tested.
internal fun parseAccountInfo(body: String, nowMs: Long): AccountInfo = TODO()
internal fun parseCategories(body: String): List<Category> = TODO()
internal fun parseChannels(body: String): List<Channel> = TODO()
