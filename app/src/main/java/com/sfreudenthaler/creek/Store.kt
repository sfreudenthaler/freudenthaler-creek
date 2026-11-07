package com.sfreudenthaler.creek

import android.content.Context

// CONTRACT (owner: data agent). Keep public signatures; add private helpers freely.

/** Persistent settings in SharedPreferences. */
class Store(context: Context) {
    /** The saved account, or null when signed out. The password is encrypted at rest with an Android Keystore AES-GCM key. */
    var account: Account?
        get() = TODO()
        set(value) = TODO()

    var insecureTls: Boolean
        get() = TODO()
        set(value) = TODO()

    /** "auto" | "m3u8" | "ts". Defaults to "auto". */
    var streamFormat: String
        get() = TODO()
        set(value) = TODO()

    /** -12..12, default 0. */
    var epgOffsetHours: Int
        get() = TODO()
        set(value) = TODO()

    /** Channel ids. Compose-observable, backed by mutableStateOf. */
    val favorites: Set<Int> get() = TODO()
    fun toggleFavorite(id: Int): Unit = TODO()

    /** Channel ids, most recent first, max 20. Compose-observable. */
    val recents: List<Int> get() = TODO()
    fun addRecent(id: Int): Unit = TODO()
}
