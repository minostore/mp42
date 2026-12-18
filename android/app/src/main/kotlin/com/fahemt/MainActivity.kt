package com.fahemt

import android.content.Intent
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.media.projection.MediaProjectionManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import java.io.File
import java.nio.ByteBuffer
import android.view.WindowManager
import android.app.Activity
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.os.Build
import android.app.Application
import com.google.firebase.FirebaseApp
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    companion object {
        /** مسار الـ APK الجاهز للتثبيت (يُمرَّر من إشعار اكتمال التنزيل). */
        const val EXTRA_INSTALL_PATH = "install_apk_path"
        private const val UPDATE_CHANNEL = "fahmt/update_download"
    }

    private val channelName = "masar_app/screen_protection"
    private val firebaseChannelName = "masar_app/firebase"
    private val audioProtectionChannelName = "masar_app/audio_protection"

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        // حماية الشاشة: لا لقطات ولا تسجيل شاشة من أي تطبيق آخر. الاستثناء الوحيد: تسجيل جلسات فهمت نفسه
        // (يُرفع الحجب مؤقتًا أثناء التسجيل الذي يبدأه المستخدم داخل التطبيق ثم يعود فور انتهائه).
        applyProtection()
        blockAudioCapture()
        ScreenRecordService.onStopped = { runOnUiThread { applyProtection() } }
        // فتح شاشة التثبيت مباشرة لو جاء من إشعار «اكتمل تنزيل التحديث» والتطبيق كان مقفولًا
        handleInstallIntent(intent)
    }

    override fun onResume() {
        super.onResume()
        applyProtection()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleInstallIntent(intent)
    }

    /** لو الإشعار جاب مسار APK جاهز، نفتح مثبّت أندرويد (أو شاشة السماح بالتثبيت) فورًا. */
    private fun handleInstallIntent(intent: Intent?) {
        val path = intent?.getStringExtra(EXTRA_INSTALL_PATH)
        if (path.isNullOrEmpty()) return
        intent.removeExtra(EXTRA_INSTALL_PATH)
        window.decorView.post { openInstaller(path) }
    }

    /** يفتح مثبّت الحزمة؛ يرجّع needPermission لو المستخدم لم يسمح بالتثبيت من مصادر غير معروفة. */
    private fun openInstaller(path: String): String {
        val f = File(path)
        if (!f.exists()) return "missing"
        if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
            val i = Intent(android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, android.net.Uri.parse("package:" + packageName))
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(i)
            return "needPermission"
        }
        val uri = androidx.core.content.FileProvider.getUriForFile(this, "$packageName.updates", f)
        val i = Intent(Intent.ACTION_VIEW)
        i.setDataAndType(uri, "application/vnd.android.package-archive")
        i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        startActivity(i)
        return "started"
    }

    // ===== نافذة مصغرة (Picture-in-Picture) =====
    @Volatile private var pipAllowed = false
    private var pipChannel: MethodChannel? = null

    private fun enterPip(): Boolean {
        if (Build.VERSION.SDK_INT < 26) return false
        return try {
            val params = android.app.PictureInPictureParams.Builder()
                .setAspectRatio(android.util.Rational(9, 16))
                .build()
            enterPictureInPictureMode(params)
        } catch (_: Throwable) { false }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (pipAllowed) enterPip()
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: android.content.res.Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        pipChannel?.invokeMethod("pipChanged", isInPictureInPictureMode)
    }

    /** يضع FLAG_SECURE إلا أثناء تسجيل فهمت نفسه. */
    private fun applyProtection() {
        if (ScreenRecordService.instance?.recording == true || recordingStarting) disableScreenProtection()
        else enableScreenProtection()
    }

    @Volatile private var recordingStarting = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ensurePlugins(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            firebaseChannelName
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "ensureInitialized" -> {
                    try {
                        result.success(ensureNativeFirebase())
                    } catch (e: Exception) {
                        result.error("FIREBASE_NATIVE_INIT", e.message, null)
                    }
                }
                "diagnostics" -> result.success(pluginReport)
                else -> result.notImplemented()
            }
        }

        pipChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "fahmt/pip").also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "allow" -> { pipAllowed = call.argument<Boolean>("on") == true; result.success(true) }
                    "enter" -> result.success(enterPip())
                    else -> result.notImplemented()
                }
            }
        }

        // تثبيت تحديث APK تم تنزيله داخل التطبيق (بدون مكتبات خارجية)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "fahmt/installer").setMethodCallHandler { call, result ->
            when (call.method) {
                "install" -> {
                    try {
                        val path = call.argument<String>("path") ?: ""
                        val f = File(path)
                        if (!f.exists()) { result.success("missing"); return@setMethodCallHandler }
                        if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
                            val i = Intent(android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, android.net.Uri.parse("package:" + packageName))
                            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(i)
                            result.success("needPermission")
                            return@setMethodCallHandler
                        }
                        val uri = androidx.core.content.FileProvider.getUriForFile(this, "$packageName.updates", f)
                        val i = Intent(Intent.ACTION_VIEW)
                        i.setDataAndType(uri, "application/vnd.android.package-archive")
                        i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(i)
                        result.success("started")
                    } catch (e: Throwable) {
                        result.error("INSTALL_FAILED", e.message, null)
                    }
                }
                "canInstall" -> result.success(Build.VERSION.SDK_INT < 26 || packageManager.canRequestPackageInstalls())
                else -> result.notImplemented()
            }
        }

        // تنزيل التحديث في الخلفية: إيقاف/استكمال من نفس البايت + إشعار تقدم دائم
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATE_CHANNEL).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "start" -> {
                        val url = call.argument<String>("url") ?: ""
                        if (url.isEmpty()) { result.error("NO_URL", "رابط التنزيل فارغ", null); return@setMethodCallHandler }
                        val i = UpdateDownloadService.startIntent(
                            this,
                            url,
                            call.argument<Int>("versionCode") ?: 0,
                            call.argument<String>("versionName") ?: "",
                            (call.argument<Number>("total") ?: 0).toLong()
                        )
                        if (Build.VERSION.SDK_INT >= 26) startForegroundService(i) else startService(i)
                        result.success(UpdateDownloadService.snapshot(this))
                    }
                    "resume" -> {
                        val i = Intent(this, UpdateDownloadService::class.java).apply { action = UpdateDownloadService.ACTION_RESUME }
                        if (Build.VERSION.SDK_INT >= 26) startForegroundService(i) else startService(i)
                        result.success(UpdateDownloadService.snapshot(this))
                    }
                    "pause" -> {
                        startService(Intent(this, UpdateDownloadService::class.java).apply { action = UpdateDownloadService.ACTION_PAUSE })
                        result.success(UpdateDownloadService.snapshot(this))
                    }
                    "cancel" -> {
                        startService(Intent(this, UpdateDownloadService::class.java).apply { action = UpdateDownloadService.ACTION_CANCEL })
                        result.success(UpdateDownloadService.snapshot(this))
                    }
                    "status" -> result.success(UpdateDownloadService.snapshot(this))
                    "install" -> result.success(openInstaller(call.argument<String>("path") ?: ""))
                    "canInstall" -> result.success(Build.VERSION.SDK_INT < 26 || packageManager.canRequestPackageInstalls())
                    else -> result.notImplemented()
                }
            } catch (e: Throwable) {
                result.error("UPDATE_FAILED", e.message, null)
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, audioProtectionChannelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "disableMicrophoneCapture", "blockAudioCapture" -> result.success(blockAudioCapture())
                else -> result.notImplemented()
            }
        }

        // تسجيل شاشة الجلسة على الجهاز ثم دمج الصوت ورفع الملف (من Dart)
        val recChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "fahmt/screen_record")
        ScreenRecordService.onSystemStopped = { runOnUiThread { recChannel.invokeMethod("systemStopped", null) } }
        recChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> startScreenRecord(call.argument<String>("path") ?: "", result)
                "stop" -> {
                    val svc = ScreenRecordService.instance
                    val ok = svc?.stopRecording() ?: false
                    applyProtection() // عودة الحجب فور انتهاء التسجيل
                    result.success(ok)
                }
                "isRecording" -> result.success(ScreenRecordService.instance?.recording == true)
                "mux" -> {
                    val v = call.argument<String>("video") ?: ""
                    val a = call.argument<String>("audio")
                    val o = call.argument<String>("out") ?: ""
                    Thread {
                        val ok = try { muxAudioVideo(v, a, o) } catch (e: Exception) { false }
                        Handler(Looper.getMainLooper()).post { result.success(ok) }
                    }.start()
                }
                "muxSegments" -> {
                    val segs = (call.argument<List<Map<String, Any>>>("segments") ?: emptyList()).map { (it["path"] as String) to ((it["offsetMs"] as Number).toLong()) }
                    val a = call.argument<String>("audio")
                    val o = call.argument<String>("out") ?: ""
                    Thread {
                        val ok = try { muxSegmentsWithFallback(segs, a, o) } catch (e: Exception) { false }
                        Handler(Looper.getMainLooper()).post { result.success(ok) }
                    }.start()
                }
                "lastError" -> result.success(ScreenRecordService.lastError)
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            channelName
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "enable" -> {
                    applyProtection()
                    result.success(true)
                }

                "disable" -> {
                    disableScreenProtection()
                    result.success(true)
                }

                else -> result.notImplemented()
            }
        }
    }


    @Volatile
    private var pluginReport: String = "not-run"

    /**
     * Guarantees that the FlutterFire plugins are attached to this engine.
     * The automatic registration can silently fail (it only logs), which makes
     * every plugin channel fail with "channel-error". Registration is
     * idempotent (already-registered plugins are skipped), so it is safe to
     * repeat here. Reflection is used so this can never break compilation, and
     * the outcome is reported to Dart to make any remaining failure visible.
     */
    @Suppress("UNCHECKED_CAST")
    private fun ensurePlugins(engine: FlutterEngine) {
        val notes = StringBuilder()

        try {
            Class.forName("io.flutter.plugins.GeneratedPluginRegistrant")
                .getMethod("registerWith", FlutterEngine::class.java)
                .invoke(null, engine)
            notes.append("registrant=ok; ")
        } catch (t: Throwable) {
            val cause = t.cause ?: t
            notes.append("registrant=${cause.javaClass.simpleName}:${cause.message}; ")
        }

        try {
            val cls = Class.forName("io.flutter.plugins.firebase.core.FlutterFirebaseCorePlugin")
                as Class<out io.flutter.embedding.engine.plugins.FlutterPlugin>
            notes.append(
                if (engine.plugins.has(cls)) "firebase_core=registered; "
                else "firebase_core=missing; "
            )
            repairFirebaseCore(engine, cls, notes)
        } catch (t: Throwable) {
            notes.append("firebase_core=${describe(t)}; ")
        }

        pluginReport = notes.toString()
    }

    private fun describe(t: Throwable): String {
        val c = t.cause ?: t
        return "${c.javaClass.simpleName}:${c.message}@${c.stackTrace.firstOrNull()}"
    }

    /**
     * A plugin is stored in the engine's registry BEFORE its onAttachedToEngine
     * runs, so "registered" does not prove that its Pigeon channel handlers were
     * installed (an exception during attach is only logged). Re-attach the
     * plugin, capture any exception, and install the Pigeon handlers directly.
     */
    @Suppress("UNCHECKED_CAST")
    private fun repairFirebaseCore(
        engine: FlutterEngine,
        cls: Class<out io.flutter.embedding.engine.plugins.FlutterPlugin>,
        notes: StringBuilder,
    ) {
        try {
            engine.plugins.remove(cls)
            notes.append("core-detached; ")
        } catch (t: Throwable) {
            notes.append("core-detach=${describe(t)}; ")
        }
        try {
            engine.plugins.add(cls.getDeclaredConstructor().newInstance())
            notes.append("core-attached; ")
        } catch (t: Throwable) {
            notes.append("core-attach=${describe(t)}; ")
        }

        val plugin = engine.plugins.get(cls)
        for (api in listOf("FirebaseCoreHostApi", "FirebaseAppHostApi")) {
            try {
                val apiCls = Class.forName(
                    "io.flutter.plugins.firebase.core.GeneratedAndroidFirebaseCore\$$api"
                )
                val setUp = apiCls.declaredMethods.first {
                    it.name == "setUp" && it.parameterTypes.size == 2
                }
                setUp.invoke(null, engine.dartExecutor.binaryMessenger, plugin)
                notes.append("$api.setUp=ok; ")
            } catch (t: Throwable) {
                notes.append("$api.setUp=${describe(t)}; ")
            }
        }
    }

    /**
     * Ensure the Android Firebase default app exists.
     * google-services.json + FirebaseInitProvider normally initialize it before
     * the Flutter engine; the explicit check also makes startup deterministic.
     */
    private fun ensureNativeFirebase(): Boolean {
        return FirebaseApp.getApps(this).any {
            it.name == FirebaseApp.DEFAULT_APP_NAME
        }
    }

    /**
     * Blocks recording of the app's own audio by other apps / system screen
     * recorders (Android 10+). Combined with allowAudioPlaybackCapture="false"
     * in the manifest. It cannot stop a physical microphone recording speakers.
     */
    private fun blockAudioCapture(): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                am.setAllowedCapturePolicy(AudioAttributes.ALLOW_CAPTURE_BY_NONE)
            }
            true
        } catch (_: Throwable) { false }
    }

    private fun enableScreenProtection() {
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE
        )
    }

    private fun disableScreenProtection() {
        window.clearFlags(
            WindowManager.LayoutParams.FLAG_SECURE
        )
    }

    // ===== تسجيل الشاشة =====
    private var pendingRecordResult: MethodChannel.Result? = null
    private var pendingRecordPath: String = ""
    private val recordRequestCode = 7711

    private fun startScreenRecord(path: String, result: MethodChannel.Result) {
        if (path.isEmpty()) { result.success(false); return }
        if (ScreenRecordService.instance?.recording == true) { result.success(true); return }
        pendingRecordResult = result
        pendingRecordPath = path
        recordingStarting = true
        disableScreenProtection() // بدونه يُسجَّل فيديو أسود؛ يعود الحجب فور انتهاء تسجيل فهمت
        try {
            File(path).parentFile?.mkdirs()
            val mgr = getSystemService(MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
            // Android 14+: نفرض «الشاشة بالكامل» (بدون خيار «تطبيق واحد» الذي كان يُنتج ملفًا فارغًا)
            val intent = if (Build.VERSION.SDK_INT >= 34)
                mgr.createScreenCaptureIntent(android.media.projection.MediaProjectionConfig.createConfigForDefaultDisplay())
            else mgr.createScreenCaptureIntent()
            @Suppress("DEPRECATION")
            startActivityForResult(intent, recordRequestCode)
        } catch (e: Exception) {
            pendingRecordResult = null
            recordingStarting = false
            applyProtection()
            result.success(false)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != recordRequestCode) {
            @Suppress("DEPRECATION")
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val res = pendingRecordResult
        pendingRecordResult = null
        if (res == null) { recordingStarting = false; applyProtection(); return }
        if (resultCode != RESULT_OK || data == null) { recordingStarting = false; applyProtection(); res.success(false); return }
        try {
            val i = Intent(this, ScreenRecordService::class.java)
                .putExtra(ScreenRecordService.EXTRA_RESULT_CODE, resultCode)
                .putExtra(ScreenRecordService.EXTRA_DATA, data)
                .putExtra(ScreenRecordService.EXTRA_PATH, pendingRecordPath)
            if (Build.VERSION.SDK_INT >= 26) startForegroundService(i) else startService(i)
        } catch (e: Exception) { recordingStarting = false; applyProtection(); res.success(false); return }
        // ننتظر حتى 4 ثوانٍ ليبدأ التسجيل فعليًا
        val h = Handler(Looper.getMainLooper())
        var tries = 0
        val check = object : Runnable {
            override fun run() {
                tries++
                if (ScreenRecordService.instance?.recording == true) { recordingStarting = false; res.success(true) }
                else if (ScreenRecordService.lastError != null || tries > 20) { recordingStarting = false; applyProtection(); res.success(false) }
                else h.postDelayed(this, 200)
            }
        }
        h.postDelayed(check, 200)
    }

    /** يدمج مسار الصوت (aac) مع فيديو الشاشة في mp4 واحد. لو فشل الصوت يُنتج الفيديو وحده. */
    private fun muxAudioVideo(videoPath: String, audioPath: String?, outPath: String): Boolean {
        val outFile = File(outPath)
        if (outFile.exists()) outFile.delete()
        val withAudio = audioPath != null && File(audioPath).let { it.exists() && it.length() > 2048 }
        if (withAudio) {
            try { if (doMux(videoPath, audioPath, outPath)) return true } catch (_: Exception) {}
            if (outFile.exists()) outFile.delete()
        }
        return try { doMux(videoPath, null, outPath) } catch (_: Exception) { false }
    }

    private fun doMux(videoPath: String, audioPath: String?, outPath: String): Boolean {
        val muxer = MediaMuxer(outPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        val vEx = MediaExtractor()
        var aEx: MediaExtractor? = null
        try {
            vEx.setDataSource(videoPath)
            var vIdx = -1
            for (i in 0 until vEx.trackCount) { if (vEx.getTrackFormat(i).getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true) { vIdx = i; break } }
            if (vIdx < 0) return false
            vEx.selectTrack(vIdx)
            val vOut = muxer.addTrack(vEx.getTrackFormat(vIdx))

            var aOut = -1
            if (audioPath != null) {
                val ex = MediaExtractor()
                ex.setDataSource(audioPath)
                var aIdx = -1
                for (i in 0 until ex.trackCount) { if (ex.getTrackFormat(i).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true) { aIdx = i; break } }
                if (aIdx >= 0) { ex.selectTrack(aIdx); aOut = muxer.addTrack(ex.getTrackFormat(aIdx)); aEx = ex } else ex.release()
            }
            muxer.start()
            val buf = ByteBuffer.allocate(1024 * 1024)
            val info = MediaCodec.BufferInfo()
            fun copy(ex: MediaExtractor, track: Int) {
                while (true) {
                    buf.clear()
                    val size = ex.readSampleData(buf, 0)
                    if (size < 0) break
                    info.offset = 0
                    info.size = size
                    info.presentationTimeUs = ex.sampleTime
                    info.flags = if ((ex.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC) != 0) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0
                    muxer.writeSampleData(track, buf, info)
                    ex.advance()
                }
            }
            copy(vEx, vOut)
            if (aEx != null && aOut >= 0) copy(aEx!!, aOut)
            muxer.stop()
            return File(outPath).length() > 1024
        } finally {
            try { vEx.release() } catch (_: Exception) {}
            try { aEx?.release() } catch (_: Exception) {}
            try { muxer.release() } catch (_: Exception) {}
        }
    }

    private fun muxSegmentsWithFallback(segs: List<Pair<String, Long>>, audioPath: String?, outPath: String): Boolean {
        val outFile = File(outPath)
        if (outFile.exists()) outFile.delete()
        val good = segs.filter { File(it.first).let { f -> f.exists() && f.length() > 1024 } }
        if (good.isEmpty()) return false
        val withAudio = audioPath != null && File(audioPath).let { it.exists() && it.length() > 2048 }
        if (withAudio) {
            try { if (doMuxSegments(good, audioPath, outPath)) return true } catch (_: Exception) {}
            if (outFile.exists()) outFile.delete()
        }
        return try { doMuxSegments(good, null, outPath) } catch (_: Exception) { false }
    }

    /** يدمج أجزاء الفيديو (كل جزء يبدأ في وقته النسبي offsetMs) + مسار الصوت المتصل في mp4 واحد. */
    private fun doMuxSegments(segs: List<Pair<String, Long>>, audioPath: String?, outPath: String): Boolean {
        val muxer = MediaMuxer(outPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        var aEx: MediaExtractor? = null
        try {
            val first = MediaExtractor()
            first.setDataSource(segs[0].first)
            var fIdx = -1
            for (i in 0 until first.trackCount) { if (first.getTrackFormat(i).getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true) { fIdx = i; break } }
            if (fIdx < 0) { first.release(); return false }
            val vOut = muxer.addTrack(first.getTrackFormat(fIdx))
            first.release()

            var aOut = -1
            if (audioPath != null) {
                val ex = MediaExtractor()
                ex.setDataSource(audioPath)
                var aIdx = -1
                for (i in 0 until ex.trackCount) { if (ex.getTrackFormat(i).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true) { aIdx = i; break } }
                if (aIdx >= 0) { ex.selectTrack(aIdx); aOut = muxer.addTrack(ex.getTrackFormat(aIdx)); aEx = ex } else ex.release()
            }
            muxer.start()
            val buf = ByteBuffer.allocate(1024 * 1024)
            val info = MediaCodec.BufferInfo()
            var lastPts = -1L
            for ((path, offsetMs) in segs) {
                val ex = MediaExtractor()
                try {
                    ex.setDataSource(path)
                    var idx = -1
                    for (i in 0 until ex.trackCount) { if (ex.getTrackFormat(i).getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true) { idx = i; break } }
                    if (idx < 0) continue
                    ex.selectTrack(idx)
                    val base = offsetMs * 1000L
                    while (true) {
                        buf.clear()
                        val size = ex.readSampleData(buf, 0)
                        if (size < 0) break
                        var pts = ex.sampleTime + base
                        if (pts <= lastPts) pts = lastPts + 1000
                        info.offset = 0
                        info.size = size
                        info.presentationTimeUs = pts
                        info.flags = if ((ex.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC) != 0) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0
                        muxer.writeSampleData(vOut, buf, info)
                        lastPts = pts
                        ex.advance()
                    }
                } catch (_: Exception) {
                } finally { try { ex.release() } catch (_: Exception) {} }
            }
            val ae = aEx
            if (ae != null && aOut >= 0) {
                while (true) {
                    buf.clear()
                    val size = ae.readSampleData(buf, 0)
                    if (size < 0) break
                    info.offset = 0
                    info.size = size
                    info.presentationTimeUs = ae.sampleTime
                    info.flags = 0
                    muxer.writeSampleData(aOut, buf, info)
                    ae.advance()
                }
            }
            muxer.stop()
            return File(outPath).length() > 1024
        } finally {
            try { aEx?.release() } catch (_: Exception) {}
            try { muxer.release() } catch (_: Exception) {}
        }
    }
}
