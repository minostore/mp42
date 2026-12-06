package com.fahemt

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import java.io.File

/**
 * تنزيل تحديث التطبيق (APK) في الخلفية كخدمة أمامية:
 * - إيقاف مؤقت / استكمال من نفس البايت (HTTP Range) مع حفظ العدد على القرص.
 * - يستمر بعد إغلاق التطبيق (أو swipe من قائمة التطبيقات) لأنها خدمة أمامية.
 * - شريط تقدم دائم في الإشعارات، وأزرار إيقاف/استكمال من الإشعار نفسه.
 * - عند اكتمال التنزيل: إشعار «اضغط للتثبيت» يفتح شاشة تثبيت أندرويد حتى لو التطبيق مقفول.
 * - عند انقطاع الشبكة: ينتظر عودتها ويكمل من آخر بايت بدل البدء من الأول.
 */
class UpdateDownloadService : Service() {

    companion object {
        const val ACTION_START = "com.fahemt.update.START"
        const val ACTION_PAUSE = "com.fahemt.update.PAUSE"
        const val ACTION_RESUME = "com.fahemt.update.RESUME"
        const val ACTION_CANCEL = "com.fahemt.update.CANCEL"

        const val EXTRA_URL = "url"
        const val EXTRA_VERSION_CODE = "versionCode"
        const val EXTRA_VERSION_NAME = "versionName"
        const val EXTRA_TOTAL = "total"

        const val CHANNEL_ID = "fahmt_updates"
        const val NOTIF_PROGRESS = 4820
        const val NOTIF_DONE = 4821
        const val PREFS = "fahmt_update_dl"

        const val STATUS_IDLE = "idle"
        const val STATUS_DOWNLOADING = "downloading"
        const val STATUS_PAUSED = "paused"
        const val STATUS_COMPLETED = "completed"
        const val STATUS_FAILED = "failed"

        /** يُستدعى عند كل تغيّر حالة ليحدّث واجهة Flutter فورًا. */
        @Volatile
        var onChange: (() -> Unit)? = null

        fun prefs(ctx: Context) = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

        fun apkFile(ctx: Context) = File(File(ctx.filesDir, "update"), "fahemt-update.apk")

        fun snapshot(ctx: Context): Map<String, Any?> {
            val p = prefs(ctx)
            val path = p.getString("path", null)
            return mapOf(
                "status" to (p.getString("status", STATUS_IDLE) ?: STATUS_IDLE),
                "bytes" to p.getLong("bytes", 0L),
                "total" to p.getLong("total", 0L),
                "path" to path,
                "versionCode" to p.getInt("versionCode", 0),
                "versionName" to (p.getString("versionName", "") ?: ""),
                "error" to p.getString("error", null)
            )
        }

        fun startIntent(ctx: Context, url: String, versionCode: Int, versionName: String, total: Long): Intent =
            Intent(ctx, UpdateDownloadService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_URL, url)
                putExtra(EXTRA_VERSION_CODE, versionCode)
                putExtra(EXTRA_VERSION_NAME, versionName)
                putExtra(EXTRA_TOTAL, total)
            }

        private fun control(ctx: Context, action: String): Intent =
            Intent(ctx, UpdateDownloadService::class.java).apply { this.action = action }
    }

    @Volatile private var worker: Thread? = null
    @Volatile private var paused = false
    @Volatile private var cancelled = false
    @Volatile private var downloader: RangeDownloader? = null
    @Volatile private var lastBytes = 0L
    @Volatile private var lastTotal = 0L
    private var lastPersist = 0L
    private var lastNotif = 0L
    private var lastError: String? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        createChannel()
        val p = prefs(this)
        lastBytes = p.getLong("bytes", 0L)
        lastTotal = p.getLong("total", 0L)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_PAUSE -> {
                pauseDownload()
                return START_STICKY
            }
            ACTION_CANCEL -> {
                cancelDownload()
                return START_NOT_STICKY
            }
            ACTION_RESUME -> {
                paused = false
                cancelled = false
                lastError = null
            }
            ACTION_START -> {
                val p = prefs(this).edit()
                p.putString("url", intent.getStringExtra(EXTRA_URL) ?: "")
                p.putInt("versionCode", intent.getIntExtra(EXTRA_VERSION_CODE, 0))
                p.putString("versionName", intent.getStringExtra(EXTRA_VERSION_NAME) ?: "")
                val total = intent.getLongExtra(EXTRA_TOTAL, 0L)
                if (total > 0) p.putLong("total", total)
                p.putString("path", apkFile(this).absolutePath)
                p.putString("error", null)
                p.apply()
                lastTotal = if (total > 0) total else lastTotal
            }
            else -> {
                // إعادة تشغيل من النظام بعد قتل العملية: نكمل فقط لو كان في تنزيل جارٍ
                val st = prefs(this).getString("status", STATUS_IDLE)
                if (st != STATUS_DOWNLOADING && st != STATUS_PAUSED) {
                    stopSelf()
                    return START_NOT_STICKY
                }
            }
        }
        startAsForeground()
        if (worker?.isAlive != true) {
            paused = false
            cancelled = false
            startWorker()
        }
        return START_STICKY
    }

    // ===== التشغيل =====

    private fun startWorker() {
        val t = Thread {
            var attempt = 0
            try {
                while (!cancelled && !paused) {
                    val p = prefs(this)
                    val url = p.getString("url", null)
                    if (url.isNullOrEmpty()) {
                        setStatus(STATUS_FAILED, "رابط التنزيل غير متوفر")
                        break
                    }
                    setStatus(STATUS_DOWNLOADING, null)
                    val dl = RangeDownloader(url, apkFile(this), p.getLong("total", 0L), object : RangeDownloader.Listener {
                        override fun onProgress(downloaded: Long, totalBytes: Long) {
                            lastBytes = downloaded
                            if (totalBytes > 0) lastTotal = totalBytes
                            persist(downloaded, totalBytes, false)
                            notifyProgress(downloaded, totalBytes)
                        }

                        override fun isPaused(): Boolean = paused || cancelled
                    })
                    downloader = dl
                    val result = try {
                        dl.run()
                    } catch (e: Throwable) {
                        lastError = e.message ?: e.javaClass.simpleName
                        null
                    }
                    downloader = null

                    if (cancelled) break
                    if (paused) {
                        setStatus(STATUS_PAUSED, null)
                        break
                    }
                    if (result != null && result.complete) {
                        lastError = null
                        persist(result.bytes, result.total, true)
                        onCompleted()
                        return@Thread
                    }
                    // انقطاع شبكة أو تنزيل غير مكتمل: ننتظر الشبكة ثم نكمل من نفس البايت
                    attempt++
                    if (attempt > 20) {
                        setStatus(STATUS_FAILED, lastError ?: "تعذر إكمال التنزيل")
                        break
                    }
                    val saved = dl.existingBytes()
                    persist(saved, lastTotal, false)
                    notifyProgress(saved, lastTotal)
                    waitForNetwork()
                }
            } catch (t: Throwable) {
                setStatus(STATUS_FAILED, t.message ?: t.javaClass.simpleName)
            } finally {
                if (prefs(this).getString("status", "") == STATUS_PAUSED) stopForegroundCompat(keepNotification = true)
                onChange?.invoke()
            }
        }
        t.isDaemon = false
        worker = t
        t.start()
    }

    /** ينتظر عودة الشبكة (حتى ~60 ثانية) ثم يرجع ليكمل من آخر بايت. */
    private fun waitForNetwork() {
        var waited = 0
        while (!paused && !cancelled && waited < 60_000) {
            if (hasNetwork()) return
            try {
                Thread.sleep(2000)
            } catch (e: InterruptedException) {
                return
            }
            waited += 2000
        }
    }

    private fun hasNetwork(): Boolean = try {
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        if (Build.VERSION.SDK_INT >= 23) {
            val caps = cm.getNetworkCapabilities(cm.activeNetwork)
            caps != null && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        } else true
    } catch (_: Throwable) {
        true
    }

    private fun pauseDownload() {
        paused = true
        downloader?.abort()
        val bytes = downloader?.existingBytes() ?: lastBytes
        val f = apkFile(this)
        val saved = if (f.exists()) f.length() else bytes
        lastBytes = saved
        persist(saved, lastTotal, true)
        setStatus(STATUS_PAUSED, null)
        lastNotif = 0L
        notifyProgress(saved, lastTotal)
    }

    private fun cancelDownload() {
        cancelled = true
        paused = true
        downloader?.abort()
        try {
            apkFile(this).delete()
        } catch (_: Throwable) {
        }
        prefs(this).edit()
            .putString("status", STATUS_IDLE)
            .putLong("bytes", 0L)
            .putString("path", null)
            .putString("error", null)
            .apply()
        lastBytes = 0
        onChange?.invoke()
        stopForegroundCompat(keepNotification = false)
        stopSelf()
    }

    private fun onCompleted() {
        setStatus(STATUS_COMPLETED, null)
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.cancel(NOTIF_PROGRESS)
        val path = apkFile(this).absolutePath
        nm.notify(NOTIF_DONE, buildDoneNotification(path))
        stopForegroundCompat(keepNotification = false)
        stopSelf()
        onChange?.invoke()
    }

    private fun persist(bytes: Long, total: Long, force: Boolean) {
        val now = System.currentTimeMillis()
        if (!force && now - lastPersist < 800) return
        lastPersist = now
        val e = prefs(this).edit()
        e.putLong("bytes", bytes)
        if (total > 0) e.putLong("total", total)
        e.putString("path", apkFile(this).absolutePath)
        e.apply()
    }

    private fun setStatus(status: String, error: String?) {
        prefs(this).edit()
            .putString("status", status)
            .putString("error", error)
            .apply()
        onChange?.invoke()
    }

    // ===== الخدمة الأمامية والإشعارات =====

    private fun startAsForeground() {
        val n = buildProgressNotification(lastBytes, lastTotal)
        try {
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(NOTIF_PROGRESS, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            } else {
                startForeground(NOTIF_PROGRESS, n)
            }
        } catch (t: Throwable) {
            // على أندرويد 12+ قد يُرفض البدء من الخلفية؛ نترك الخدمة تعمل بلا إشعار بدل الانهيار
            try {
                startForeground(NOTIF_PROGRESS, n)
            } catch (_: Throwable) {
            }
        }
    }

    private fun stopForegroundCompat(keepNotification: Boolean) {
        try {
            if (Build.VERSION.SDK_INT >= 24) {
                stopForeground(if (keepNotification) Service.STOP_FOREGROUND_DETACH else Service.STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(keepNotification)
            }
        } catch (_: Throwable) {
        }
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < 26) return
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(CHANNEL_ID) != null) return
        val ch = NotificationChannel(CHANNEL_ID, "تنزيل تحديثات فهمت", NotificationManager.IMPORTANCE_LOW)
        ch.description = "شريط تقدم تنزيل تحديث التطبيق"
        ch.setShowBadge(false)
        nm.createNotificationChannel(ch)
    }

    private fun notifyProgress(bytes: Long, total: Long) {
        val now = System.currentTimeMillis()
        if (now - lastNotif < 500) return
        lastNotif = now
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        try {
            nm.notify(NOTIF_PROGRESS, buildProgressNotification(bytes, total))
        } catch (_: Throwable) {
        }
    }

    private fun buildProgressNotification(bytes: Long, total: Long): Notification {
        val pct = if (total > 0) ((bytes * 100) / total).toInt().coerceIn(0, 100) else 0
        val text = if (total > 0) {
            "تم تنزيل ${mb(bytes)} من ${mb(total)} ميجا • $pct٪"
        } else {
            "تم تنزيل ${mb(bytes)} ميجا"
        }
        val b = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("جارٍ تنزيل تحديث فهمت")
            .setContentText(text)
            .setProgress(100, pct, total <= 0)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(openAppIntent())

        val isPaused = prefs(this).getString("status", "") == STATUS_PAUSED
        if (isPaused) {
            b.addAction(0, "استكمال", serviceIntent(ACTION_RESUME, 1))
            b.setContentText(text + " — متوقف مؤقتًا")
        } else {
            b.addAction(0, "إيقاف مؤقت", serviceIntent(ACTION_PAUSE, 2))
        }
        b.addAction(0, "إلغاء", serviceIntent(ACTION_CANCEL, 3))
        return b.build()
    }

    private fun buildDoneNotification(path: String): Notification {
        val open = Intent(this, MainActivity::class.java).apply {
            action = "com.fahemt.update.INSTALL"
            putExtra(MainActivity.EXTRA_INSTALL_PATH, path)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0)
        val pi = PendingIntent.getActivity(this, 41, open, flags)
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("اكتمل تنزيل التحديث")
            .setContentText("اضغط لتثبيت نسخة فهمت الجديدة")
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setContentIntent(pi)
            .build()
    }

    private fun openAppIntent(): PendingIntent {
        val i = Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0)
        return PendingIntent.getActivity(this, 42, i, flags)
    }

    private fun serviceIntent(action: String, code: Int): PendingIntent {
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0)
        return PendingIntent.getService(this, code, control(this, action), flags)
    }

    private fun mb(bytes: Long): String {
        val v = bytes / (1024.0 * 1024.0)
        return String.format(java.util.Locale.US, "%.1f", v)
    }

    override fun onDestroy() {
        downloader?.abort()
        super.onDestroy()
    }
}
