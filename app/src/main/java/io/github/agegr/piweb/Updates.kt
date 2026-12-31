package io.github.agegr.piweb

import android.app.Application
import android.content.Context
import android.os.SystemClock
import android.util.Log
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

/** Whether there is a newer app, which nothing else on the phone would tell. GitHub learns nothing of the user. */
object Updates {
    private const val LATEST = "https://github.com/agegr/pi-web-android/releases/latest"
    const val APK = "$LATEST/download/pi-web-android.apk"
    private const val DAY_MS = 24 * 3_600_000L
    private const val HOUR_MS = 3_600_000L

    private lateinit var app: Application
    private val prefs get() = app.getSharedPreferences("updates", Context.MODE_PRIVATE)
    private var tried = 0L

    fun init(application: Application) { app = application }

    /** The version there is to update to. */
    fun newer(): String? = prefs.getString("latest", null)?.takeIf { newer(it, version) }

    val version: String get() = app.packageManager.getPackageInfo(app.packageName, 0).versionName.orEmpty()

    /** Once a day; without an answer again after an hour. `done` comes off the main thread, when there is one. */
    fun check(done: () -> Unit) {
        val now = SystemClock.elapsedRealtime()
        if (System.currentTimeMillis() - prefs.getLong("asked", 0) in 0 until DAY_MS || tried != 0L && now - tried < HOUR_MS) return
        tried = now
        pool.execute {
            try {
                // It leads to the page of the latest release, whose address ends in the tag.
                val connection = URL(LATEST).openConnection() as HttpURLConnection
                connection.requestMethod = "HEAD"
                connection.instanceFollowRedirects = false
                connection.connectTimeout = 10_000
                connection.readTimeout = 10_000
                connection.setRequestProperty("User-Agent", "pi-web-android")
                val tag = connection.getHeaderField("Location")?.substringAfter("/releases/tag/", "").orEmpty()
                connection.disconnect()
                if (!Regex("v\\d+(\\.\\d+)+").matches(tag)) throw IOException("no version")
                prefs.edit().putString("latest", tag).putLong("asked", System.currentTimeMillis()).apply()
                done()
            } catch (error: IOException) { Log.i(TAG, "no news of updates: ${error.message}") }
        }
    }

    fun newer(latest: String, than: String): Boolean {
        fun parts(version: String) = Regex("\\d+").findAll(version.substringBefore('-')).map { it.value.toInt() }.toList()
        val (a, b) = parts(latest) to parts(than)
        for (index in 0 until maxOf(a.size, b.size)) (a.getOrElse(index) { 0 } - b.getOrElse(index) { 0 }).let { if (it != 0) return it > 0 }
        return false
    }
}
