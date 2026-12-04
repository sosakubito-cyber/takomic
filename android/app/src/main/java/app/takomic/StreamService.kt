package app.takomic

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

/**
 * Keeps Takomic running with the screen off or another app in front: a foreground service of type
 * microphone while the mic is on (Android 14+ requires it to be started while the app is visible,
 * which is when the user presses the takoyaki), or media playback for "Hear the PC" alone.
 * Holds a partial wake lock and a low-latency Wi-Fi lock so audio keeps flowing.
 */
class StreamService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var currentType = -1

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "Takomic:stream").apply {
            setReferenceCounted(false); acquire()
        }
        val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
        @Suppress("DEPRECATION")
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                   else WifiManager.WIFI_MODE_FULL_HIGH_PERF
        wifiLock = wm.createWifiLock(mode, "Takomic:stream").apply {
            setReferenceCounted(false); runCatching { acquire() }
        }
        Log.i(TakomicApp.TAG, "service created")
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            Streamer.stopAll()
            return START_NOT_STICKY
        }
        val st = Streamer.state.value
        if (!Streamer.active) {
            stopForegroundCompat()
            stopSelf()
            return START_NOT_STICKY
        }
        val type = if (st.isOn && Streamer.hasMicPermission()) ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                   else ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
        try {
            ServiceCompat.startForeground(this, NOTIFICATION_ID, buildNotification(), type)
            if (type != currentType) Log.i(TakomicApp.TAG, "foreground service type=${if (type == ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE) "microphone" else "mediaPlayback"}")
            currentType = type
        } catch (e: Exception) {
            // e.g. ForegroundServiceStartNotAllowedException when started from the background.
            Log.w(TakomicApp.TAG, "cannot run in the foreground: $e")
            Streamer.stopAll()
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wifiLock?.let { if (it.isHeld) it.release() }
        Log.i(TakomicApp.TAG, "service destroyed")
        super.onDestroy()
    }

    private fun stopForegroundCompat() = ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)

    private fun buildNotification(): Notification {
        ensureChannel(this)
        val st = Streamer.state.value
        val name = st.pairedHost?.hostName ?: "PC"
        val title = getString(if (st.isOn) R.string.notif_sending else R.string.notif_listening, name)
        val text = st.status.arg?.let { getString(st.status.res, it) } ?: getString(st.status.res)
        val open = PendingIntent.getActivity(this, 0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val stop = PendingIntent.getService(this, 1,
            Intent(this, StreamService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        return NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_takomic)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .addAction(0, getString(R.string.notif_stop), stop)
            .build()
    }

    companion object {
        private const val CHANNEL = "stream"
        private const val NOTIFICATION_ID = 1
        private const val ACTION_STOP = "app.takomic.STOP"
        private const val ACTION_REFRESH = "app.takomic.REFRESH"
        @Volatile private var running = false

        private fun ensureChannel(ctx: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val nm = ctx.getSystemService(NotificationManager::class.java)
            if (nm.getNotificationChannel(CHANNEL) == null) {
                nm.createNotificationChannel(NotificationChannel(CHANNEL, ctx.getString(R.string.notif_channel),
                    NotificationManager.IMPORTANCE_LOW).apply { description = ctx.getString(R.string.notif_channel_desc) })
            }
        }

        /** Starts, retypes or stops the service to match the switches. */
        fun sync(ctx: Context) {
            if (Streamer.active) {
                running = true
                try {
                    ContextCompat.startForegroundService(ctx, Intent(ctx, StreamService::class.java).setAction(ACTION_REFRESH))
                } catch (e: Exception) {
                    Log.w(TakomicApp.TAG, "cannot start the service: $e")
                }
            } else if (running) {
                running = false
                ctx.stopService(Intent(ctx, StreamService::class.java))
            }
        }

        /** Updates the notification text (status changes). */
        fun refresh(ctx: Context) {
            if (!running || !Streamer.active) return
            ensureChannel(ctx)
            val st = Streamer.state.value
            val nm = ctx.getSystemService(NotificationManager::class.java)
            val name = st.pairedHost?.hostName ?: "PC"
            val text = st.status.arg?.let { ctx.getString(st.status.res, it) } ?: ctx.getString(st.status.res)
            val title = ctx.getString(if (st.isOn) R.string.notif_sending else R.string.notif_listening, name)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val existing = nm.activeNotifications.firstOrNull { it.id == NOTIFICATION_ID } ?: return
                val n = Notification.Builder.recoverBuilder(ctx, existing.notification)
                    .setContentTitle(title).setContentText(text).build()
                nm.notify(NOTIFICATION_ID, n)
            }
        }
    }
}
