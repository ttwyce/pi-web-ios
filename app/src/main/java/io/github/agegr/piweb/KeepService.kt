package io.github.agegr.piweb

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.drawable.Icon
import android.os.Build
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log

/**
 * Keeps the process from being frozen while the app is in the background, for
 * a user who chose that: a notification instead of a VPN, whose one slot other
 * apps need. It runs from leaving the app until coming back.
 */
class KeepService : Service() {
    override fun onBind(intent: Intent) = null

    override fun onStartCommand(intent: Intent?, flags: Int, id: Int): Int {
        if (intent?.action == STOP) end()
        if (intent?.action == RETRY && running) {
            // Android may let the phone sleep again at once, and connecting takes a while.
            awake?.acquire(45_000)
            onRetry?.invoke()
        }
        // Back in the app before this had started.
        if (!running) {
            stopSelf()
            return START_NOT_STICKY
        }
        getSystemService(NotificationManager::class.java).createNotificationChannel(NotificationChannel(CHANNEL, getString(R.string.keep), NotificationManager.IMPORTANCE_LOW).apply { setShowBadge(false) })
        try {
            if (Build.VERSION.SDK_INT >= 34) startForeground(1, notification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE) else startForeground(1, notification())
            instance = this
        } catch (error: RuntimeException) {
            Log.w(TAG, "no foreground service", error)
            end()
        }
        return START_NOT_STICKY
    }

    private fun notification(): Notification {
        val open = Intent(this, MainActivity::class.java).setAction(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val stop = Intent(this, KeepService::class.java).setAction(STOP)
        return Notification.Builder(this, CHANNEL).setSmallIcon(R.drawable.ic_notification).setColor(getColor(R.color.accent))
            .setContentTitle(getString(if (connected) R.string.keep_connected else R.string.keep_lost, name))
            .setContentIntent(PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_IMMUTABLE))
            .addAction(Notification.Action.Builder(null as Icon?, getString(R.string.keep_stop), PendingIntent.getService(this, 0, stop, PendingIntent.FLAG_IMMUTABLE)).build())
            .setOngoing(true).setShowWhen(false).build()
    }

    /** From the notification, or with the app swiped away: nothing stays connected. */
    private fun end() {
        running = false
        forget(this)
        Tunnel.stop()
        stopSelf()
    }

    override fun onTaskRemoved(intent: Intent?) = end()

    override fun onDestroy() { if (instance === this) instance = null }

    companion object {
        private const val CHANNEL = "keep"
        private const val STOP = "stop"
        private const val RETRY = "retry"
        private const val MAX_WAIT_MIN = 30
        /** How often the computer was looked for in vain. */
        private var tries = 0
        private var awake: PowerManager.WakeLock? = null
        /** Look for the computer again. */
        var onRetry: (() -> Unit)? = null
        private var instance: KeepService? = null
        private var name = ""
        /** The main thread's, as all of this. */
        var running = false
            private set
        var connected = true
            set(value) {
                if (field == value) return
                field = value
                instance?.run { getSystemService(NotificationManager::class.java).notify(1, notification()) }
            }

        private fun alarm(context: Context) = PendingIntent.getService(context, 0, Intent(context, KeepService::class.java).setAction(RETRY), PendingIntent.FLAG_IMMUTABLE)

        /**
         * The computer sleeps, or Pi Web starts again: look for it after 1 minute, then 2, 4 and so on,
         * since each time costs battery. An alarm, as nothing else runs while the phone sleeps.
         */
        fun retryLater(context: Context) {
            connected = false
            val minutes = (1 shl tries.coerceAtMost(5)).coerceAtMost(MAX_WAIT_MIN)
            tries++
            Log.i(TAG, "looks again in $minutes min")
            context.getSystemService(AlarmManager::class.java).setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, SystemClock.elapsedRealtime() + minutes * 60_000L, alarm(context))
            awake?.run { if (isHeld) release() }
        }

        /** It is there again, or nobody waits for it. */
        fun forget(context: Context) {
            tries = 0
            context.getSystemService(AlarmManager::class.java).cancel(alarm(context))
        }

        fun start(context: Context, computer: Pairing): Boolean {
            if (awake == null) awake = context.getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "piweb:retry").apply { setReferenceCounted(false) }
            name = computer.name
            connected = true
            running = try {
                context.startService(Intent(context, KeepService::class.java)) != null
            } catch (error: IllegalStateException) {
                Log.w(TAG, "no service", error)
                false
            }
            return running
        }

        fun stop(context: Context) {
            running = false
            forget(context)
            context.stopService(Intent(context, KeepService::class.java))
        }
    }
}
