package com.sfreudenthaler.creek

import android.util.JsonReader
import android.util.JsonToken
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.ResponseBody
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.io.EOFException
import java.io.IOException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.security.SecureRandom
import java.security.cert.X509Certificate
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLHandshakeException
import javax.net.ssl.SSLPeerUnverifiedException
import javax.net.ssl.X509TrustManager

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

/**
 * Error whose message is safe to show the user. It must never contain credentials.
 * [retryable]: the server said it's temporarily failing (5xx), so the same request may work later.
 */
class XtreamException(message: String, cause: Throwable? = null, val retryable: Boolean = false) : Exception(message, cause)

object Http {
    const val USER_AGENT = "BonairTV/0.1"

    /**
     * The shared client. Sets the UA header and sane timeouts, and follows redirects including https to http.
     * When [insecureTls] is set it trusts any certificate and hostname.
     */
    fun client(insecureTls: Boolean): OkHttpClient {
        // No logging interceptor, ever: URLs carry credentials.
        val b = OkHttpClient.Builder()
            .addInterceptor { it.proceed(it.request().newBuilder().header("User-Agent", USER_AGENT).build()) }
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            .followRedirects(true)
            .followSslRedirects(true)
        if (insecureTls) {
            // User opted in ("Allow invalid certificates", off by default).
            val trustAll = object : X509TrustManager {
                override fun checkClientTrusted(chain: Array<X509Certificate>, authType: String) {}
                override fun checkServerTrusted(chain: Array<X509Certificate>, authType: String) {}
                override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
            }
            val ssl = SSLContext.getInstance("TLS").apply { init(null, arrayOf(trustAll), SecureRandom()) }
            b.sslSocketFactory(ssl.socketFactory, trustAll).hostnameVerifier { _, _ -> true }
        }
        return b.build()
    }
}

/** Normalizes a user-typed server URL: trim, default to https://, drop a trailing "/" and "player_api.php". */
fun normalizeServer(input: String): String {
    var s = input.trim()
    if ("://" !in s) s = "https://$s"
    val i = s.indexOf("/player_api.php", ignoreCase = true)
    if (i >= 0) s = s.substring(0, i)
    return s.trimEnd('/')
}

/** API client. [account].server is already normalized. Suspend functions do their own IO on Dispatchers.IO. */
class Xtream(val account: Account, private val http: OkHttpClient) {
    /** Throws XtreamException: invalid credentials, expired, "Account <status>", network or TLS. */
    suspend fun login(): AccountInfo = api(null) { parseAccountInfo(it, System.currentTimeMillis()) }
    suspend fun categories(): List<Category> = api("get_live_categories", parse = ::parseCategories)
    suspend fun channels(): List<Channel> = api("get_live_streams", parse = ::parseChannels)

    suspend fun vodCategories(kind: VodKind): List<Category> = api(kind.categories, parse = ::parseCategories)
    suspend fun movieDetails(id: Int): Details = api("get_vod_info", mapOf("vod_id" to "$id"), ::parseMovieDetails)
    suspend fun seriesDetails(id: Int): Details = api("get_series_info", mapOf("series_id" to "$id"), ::parseSeriesDetails)

    /**
     * Streams the titles of [categoryId] (null = all of them) to [each] on Dispatchers.IO, and hangs up after [limit].
     * A whole library can be 100k+ titles, tens of MB of JSON, so it never sits in memory as one string.
     */
    suspend fun titles(kind: VodKind, categoryId: String?, limit: Int = Int.MAX_VALUE, each: (Title) -> Unit): Unit = withContext(Dispatchers.IO) {
        // Panels build big lists slowly, like xmltv.php.
        val slow = http.newBuilder().readTimeout(120, TimeUnit.SECONDS).build()
        fetch(slow, apiUrl(kind.titles, if (categoryId == null) emptyMap() else mapOf("category_id" to categoryId))) { body ->
            val r = JsonReader(body.charStream()).apply { isLenient = true }
            // Same leniency as jsonArray(): {}, false, HTML or a blank body is an empty list.
            val first = try { r.peek() } catch (e: EOFException) { null }
            if (first != JsonToken.BEGIN_ARRAY) return@fetch
            r.beginArray()
            var n = 0
            while (n < limit && r.hasNext()) {
                ensureActive()
                if (r.peek() != JsonToken.BEGIN_OBJECT) { r.skipValue(); continue }
                parseTitle(kind, r.flatObject())?.let { each(it); n++ }
            }
        }
    }

    /** [id] is a movie's id or an episode's id. */
    fun vodUrl(kind: VodKind, id: Int, ext: String): String = base().newBuilder()
        .addPathSegment(kind.path)
        .addPathSegment(account.username)
        .addPathSegment(account.password)
        .addPathSegment("$id.$ext")
        .build().toString()

    /** [ext] is "m3u8" or "ts". */
    fun streamUrl(channel: Channel, ext: String): String = base().newBuilder()
        .addPathSegment("live")
        .addPathSegment(account.username)
        .addPathSegment(account.password)
        .addPathSegment("${channel.id}.$ext")
        .build().toString()

    fun xmltvUrl(): String = base().newBuilder()
        .addPathSegment("xmltv.php")
        .addQueryParameter("username", account.username)
        .addQueryParameter("password", account.password)
        .build().toString()

    private fun base(): HttpUrl = account.server.toHttpUrlOrNull() ?: throw XtreamException("Invalid server URL")

    // Parsing runs on IO too: channel lists can be 10k+ entries.
    private suspend fun <T> api(action: String?, params: Map<String, String> = emptyMap(), parse: (String) -> T): T =
        withContext(Dispatchers.IO) { parse(fetch(http, apiUrl(action, params)) { it.string() }) }

    private fun apiUrl(action: String?, params: Map<String, String> = emptyMap()): HttpUrl = base().newBuilder()
        .addPathSegment("player_api.php")
        .addQueryParameter("username", account.username)
        .addQueryParameter("password", account.password)
        .apply {
            if (action != null) addQueryParameter("action", action)
            params.forEach { (k, v) -> addQueryParameter(k, v) }
        }
        .build()
}

/**
 * GETs [url] and hands the body to [read]. HTTP and IO failures become XtreamException with a safe message (no URL).
 * A 5xx is tried up to [tries] times, [pauseMs] apart: an overloaded panel's nginx turns away most requests, not all
 * (seen 2026-11-30: ~1 in 4 got through, however they were spaced). [read] only ever runs once, on a 2xx.
 */
internal fun <T> fetch(http: OkHttpClient, url: HttpUrl, tries: Int = 8, pauseMs: Long = 500, read: (ResponseBody) -> T): T {
    repeat(tries - 1) {
        try {
            return fetchOnce(http, url, read)
        } catch (e: XtreamException) {
            if (!e.retryable) throw e
        }
        Thread.sleep(pauseMs) // callers are already on Dispatchers.IO
    }
    return fetchOnce(http, url, read)
}

private fun <T> fetchOnce(http: OkHttpClient, url: HttpUrl, read: (ResponseBody) -> T): T = try {
    http.newCall(Request.Builder().url(url).build()).execute().use { r ->
        when (r.code) {
            in 200..299 -> read(r.body)
            401, 403 -> throw XtreamException("Invalid username or password")
            else -> throw XtreamException("Server error ${r.code}", retryable = r.code in 500..599)
        }
    }
} catch (e: IOException) {
    val msg = when (e) {
        is SSLHandshakeException, is SSLPeerUnverifiedException ->
            "Secure connection failed: the server's certificate isn't trusted. Turn on 'Allow invalid certificates' if you trust this server."
        is UnknownHostException -> "Server not found"
        is SocketTimeoutException -> "Server timed out"
        else -> "Network error (${e.javaClass.simpleName})"
    }
    throw XtreamException(msg, e)
}

// Pure parsers, unit-tested.
internal fun parseAccountInfo(body: String, nowMs: Long): AccountInfo {
    val user = try {
        JSONObject(body).optJSONObject("user_info")
    } catch (e: JSONException) {
        null // blank, HTML, [] ...
    }
    if (user == null || user.int("auth", 0) != 1) throw XtreamException("Invalid username or password")
    val status = user.str("status").orEmpty()
    if (!status.equals("Active", ignoreCase = true)) throw XtreamException("Account ${status.ifEmpty { "inactive" }}")
    // Unix seconds; 0 treated as "never" too, since no real account expired in 1970.
    val expiresAt = user.str("exp_date")?.toLongOrNull()?.takeIf { it > 0 }?.times(1000)
    if (expiresAt != null && expiresAt < nowMs) throw XtreamException("Account expired")
    val formats = user.optJSONArray("allowed_output_formats")
    return AccountInfo(
        status = status,
        expiresAt = expiresAt,
        maxConnections = user.int("max_connections", 1),
        activeConnections = user.int("active_cons", 0),
        formats = if (formats == null) emptyList() else List(formats.length()) { formats.optString(it) }.filter { it.isNotBlank() },
    )
}

internal fun parseCategories(body: String): List<Category> = jsonArray(body).let { a ->
    (0 until a.length()).mapNotNull { i ->
        val o = a.optJSONObject(i) ?: return@mapNotNull null
        val id = o.str("category_id") ?: return@mapNotNull null
        Category(id, o.str("category_name") ?: id)
    }
}

internal fun parseChannels(body: String): List<Channel> {
    val a = jsonArray(body)
    val out = ArrayList<Channel>(a.length())
    for (i in 0 until a.length()) {
        val o = a.optJSONObject(i) ?: continue
        val id = o.str("stream_id")?.toIntOrNull() ?: continue
        out += Channel(
            id = id,
            name = o.str("name").orEmpty(),
            num = o.int("num", 0),
            icon = o.str("stream_icon"),
            epgId = o.str("epg_channel_id"),
            categoryId = o.str("category_id"),
        )
    }
    return out
}

/** Panels send [] , {}, false or HTML on error/empty; anything that isn't an array is an empty list. */
private fun jsonArray(body: String): JSONArray = try {
    JSONArray(body)
} catch (e: JSONException) {
    JSONArray()
}

/** String or number as a trimmed string; null for missing, JSON null, "" or "null". */
internal fun JSONObject.str(key: String): String? {
    val v = opt(key)
    if (v == null || v == JSONObject.NULL) return null
    val s = v.toString().trim()
    return if (s.isEmpty() || s == "null") null else s
}

/**
 * Int from a number or numeric string, else [fallback]. Out of range (`1e20` from a panel) falls back too, where
 * optInt gives Int.MAX_VALUE on Android and wrapped digits on the JVM tests' org.json. Mirrors Apple's `int`,
 * except that Apple's Int is 64-bit, so values between 2^31 and 2^63 fall back only here.
 */
internal fun JSONObject.int(key: String, fallback: Int): Int {
    val s = str(key) ?: return fallback
    return s.toIntOrNull() ?: s.toDoubleOrNull()?.takeIf { it >= Int.MIN_VALUE && it <= Int.MAX_VALUE }?.toInt() ?: fallback
}

/** Reads an object's strings and numbers, skipping nested values. */
private fun JsonReader.flatObject(): JSONObject {
    val o = JSONObject()
    beginObject()
    while (hasNext()) {
        val k = nextName()
        if (peek() == JsonToken.STRING || peek() == JsonToken.NUMBER) o.put(k, nextString()) else skipValue()
    }
    endObject()
    return o
}
