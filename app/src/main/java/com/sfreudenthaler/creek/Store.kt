package com.sfreudenthaler.creek

import android.content.Context
import android.util.Base64
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

// CONTRACT (owner: data agent). Keep public signatures; add private helpers freely.

/** Persistent settings in SharedPreferences. */
class Store(context: Context) {
    private val prefs = context.getSharedPreferences("creek", Context.MODE_PRIVATE)

    /** The saved account, or null when signed out. The password is encrypted at rest with an Android Keystore AES-GCM key. */
    var account: Account?
        get() {
            val server = prefs.getString("server", null) ?: return null
            val user = prefs.getString("username", null) ?: return null
            val pass = prefs.getString("password", null)?.let(::decrypt) ?: return null
            return Account(server, user, pass)
        }
        set(value) {
            val e = prefs.edit()
            if (value == null) {
                e.remove("server").remove("username").remove("password")
            } else {
                e.putString("server", value.server).putString("username", value.username)
                    .putString("password", encrypt(value.password))
            }
            e.apply()
        }

    var insecureTls: Boolean
        get() = prefs.getBoolean("insecure_tls", false)
        set(value) = prefs.edit().putBoolean("insecure_tls", value).apply()

    /** Retry a 5xx "Couldn't load channels" by itself. Off by default; the toggle is on that error screen. */
    var autoRetry: Boolean
        get() = prefs.getBoolean("auto_retry", false)
        set(value) = prefs.edit().putBoolean("auto_retry", value).apply()

    /** "auto" | "m3u8" | "ts". Defaults to "auto". */
    var streamFormat: String
        get() = prefs.getString("stream_format", null) ?: "auto"
        set(value) = prefs.edit().putString("stream_format", value).apply()

    /** -12..12, default 0. */
    var epgOffsetHours: Int
        get() = prefs.getInt("epg_offset_hours", 0)
        set(value) = prefs.edit().putInt("epg_offset_hours", value.coerceIn(-12, 12)).apply()

    private var favState by mutableStateOf(
        prefs.getStringSet("favorites", null).orEmpty().mapNotNull { it.toIntOrNull() }.toSet()
    )
    private var recentState by mutableStateOf(
        prefs.getString("recents", null).orEmpty().split(',').mapNotNull { it.toIntOrNull() }
    )

    /** Channel ids. Compose-observable, backed by mutableStateOf. */
    val favorites: Set<Int> get() = favState
    fun toggleFavorite(id: Int) {
        favState = if (id in favState) favState - id else favState + id
        prefs.edit().putStringSet("favorites", favState.mapTo(HashSet()) { it.toString() }).apply()
    }

    /** Channel ids, most recent first, max 20. Compose-observable. */
    val recents: List<Int> get() = recentState
    fun addRecent(id: Int) {
        recentState = (listOf(id) + recentState.filter { it != id }).take(20)
        // One comma-separated string, because a StringSet loses order.
        prefs.edit().putString("recents", recentState.joinToString(",")).apply()
    }

    // Stored as base64(iv || ciphertext). The Keystore picks a random 12-byte IV per encryption.
    private fun encrypt(plain: String): String {
        val c = Cipher.getInstance(AES_GCM)
        c.init(Cipher.ENCRYPT_MODE, key())
        return Base64.encodeToString(c.iv + c.doFinal(plain.toByteArray()), Base64.NO_WRAP)
    }

    /** Null when the key is gone (app data restored, Keystore wiped) or the blob is corrupt: the user signs in again. */
    private fun decrypt(blob: String): String? = try {
        val b = Base64.decode(blob, Base64.DEFAULT) // android.util: java.util.Base64 needs API 26; same alphabet, so old saves decode
        val c = Cipher.getInstance(AES_GCM)
        c.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, b, 0, IV_LEN))
        String(c.doFinal(b, IV_LEN, b.size - IV_LEN))
    } catch (e: Exception) {
        null
    }

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance(KEYSTORE).apply { load(null) }
        (ks.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE)
        gen.init(
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
        )
        return gen.generateKey()
    }

    private companion object {
        const val KEYSTORE = "AndroidKeyStore"
        const val ALIAS = "creek"
        const val AES_GCM = "AES/GCM/NoPadding"
        const val IV_LEN = 12
    }
}
