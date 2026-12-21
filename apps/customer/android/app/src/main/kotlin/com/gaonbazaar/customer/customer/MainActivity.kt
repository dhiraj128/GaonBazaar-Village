package com.gaonbazaar.customer.customer

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.speech.tts.TextToSpeech
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.Locale

class MainActivity : FlutterActivity() {
    private val upiAppsChannel = "com.gaonbazaar.customer/upi_apps"
    private val ttsChannel = "com.gaonbazaar.customer/tts"
    private val mapsConfigChannel = "com.gaonbazaar.customer/maps_config"
    private val boloLiveChannel = "com.gaonbazaar.customer/bolo_live"
    private val boloMicEventChannel = "com.gaonbazaar.customer/bolo_mic"
    private val notificationsChannel = "com.gaonbazaar.customer/notifications"
    private var tts: TextToSpeech? = null
    private var ttsReady = false

    private val recognizer by lazy { AssistantRecognizer(this) }
    private val liveAudioEngine by lazy { BoloLiveAudioEngine(this) }
    private var utterance = 0L
    private var pendingSpeech: MethodChannel.Result? = null
    private var whenReady: (() -> Unit)? = null
    private var mp3Player: MediaPlayer? = null
    private var mp3Result: MethodChannel.Result? = null
    private var mp3TempFile: File? = null
    private var lastMp3PrepareMs: Long = 0L

    private fun stopMp3Playback(completed: Boolean = false) {
        val player = mp3Player
        mp3Player = null
        if (player != null) {
            try {
                if (player.isPlaying) player.stop()
            } catch (_: Exception) {}
            try {
                player.release()
            } catch (_: Exception) {}
        }
        val tmp = mp3TempFile
        mp3TempFile = null
        try {
            tmp?.delete()
        } catch (_: Exception) {}
        val pending = mp3Result
        mp3Result = null
        pending?.success(completed)
    }

    private fun playMp3Bytes(bytes: ByteArray, result: MethodChannel.Result) {
        if (bytes.isEmpty()) {
            result.success(false)
            return
        }
        stopSpeech()
        stopMp3Playback(false)
        try {
            val tmp = File.createTempFile("bolo_tts_", ".mp3", cacheDir)
            tmp.writeBytes(bytes)
            mp3TempFile = tmp
            mp3Result = result
            val player = MediaPlayer()
            mp3Player = player
            player.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build()
            )
            player.setDataSource(tmp.absolutePath)
            val tPrepStart = SystemClock.elapsedRealtime()
            player.setOnPreparedListener {
                lastMp3PrepareMs = (SystemClock.elapsedRealtime() - tPrepStart).coerceAtLeast(0L)
                Log.i("BoloTTS", "mp3_play start bytes=${bytes.size} durationMs=${it.duration} prepareMs=$lastMp3PrepareMs")
                it.start()
            }
            player.setOnCompletionListener {
                runOnUiThread {
                    Log.i("BoloTTS", "mp3_play complete bytes=${bytes.size}")
                    stopMp3Playback(true)
                }
            }
            player.setOnErrorListener { _, what, extra ->
                Log.w("BoloTTS", "mp3_play error what=$what extra=$extra")
                runOnUiThread { stopMp3Playback(false) }
                true
            }
            player.prepareAsync()
        } catch (e: Exception) {
            Log.w("BoloTTS", "mp3_play failed: ${e.message}")
            stopMp3Playback(false)
        }
    }

    private fun stopSpeech() {
        utterance++
        whenReady = null
        tts?.stop()
        pendingSpeech?.success(false)
        pendingSpeech = null
    }

    private fun finishSpeech(id: String?, ok: Boolean) = runOnUiThread {
        if (id == utterance.toString()) {
            pendingSpeech?.success(ok)
            pendingSpeech = null
        }
    }

    private fun ensureTtsInitialized(onReady: (() -> Unit)? = null) {
        if (ttsReady) {
            onReady?.invoke()
            return
        }
        if (onReady != null) whenReady = onReady
        if (tts != null) return
        tts = TextToSpeech(this) { status ->
            runOnUiThread {
                ttsReady = status == TextToSpeech.SUCCESS
                if (ttsReady) {
                    tts?.setOnUtteranceProgressListener(object : android.speech.tts.UtteranceProgressListener() {
                        override fun onStart(id: String?) {}
                        override fun onDone(id: String?) = finishSpeech(id, true)
                        override fun onError(id: String?) = finishSpeech(id, false)
                    })
                    whenReady?.invoke()
                } else {
                    finishSpeech(utterance.toString(), false)
                    tts?.shutdown()
                    tts = null
                }
                whenReady = null
            }
        }
    }

    private fun applyTtsVoice(engine: TextToSpeech, locale: Locale, voiceGender: String): Boolean {
        val wantMale = voiceGender.lowercase() == "male"
        try {
            val voices = engine.voices
            if (voices != null && voices.isNotEmpty()) {
                // Strictly require Indian English (en-IN) or Hindi (hi-IN); never fall back to en-GB/en-US.
                val indianVoices = voices.filter { v ->
                    val country = v.locale.country.uppercase(Locale.ROOT)
                    val lang = v.locale.language.lowercase(Locale.ROOT)
                    country == "IN" && (lang == "en" || lang == "hi")
                }
                val exactLangIndian = indianVoices.filter {
                    it.locale.language.equals(locale.language, ignoreCase = true)
                }
                val candidates = when {
                    exactLangIndian.isNotEmpty() -> exactLangIndian
                    indianVoices.isNotEmpty() -> indianVoices
                    else -> emptyList()
                }
                if (candidates.isEmpty()) {
                    Log.w(
                        "BoloTTS",
                        "No en-IN or hi-IN voice installed (engine=${engine.defaultEngine}, totalVoices=${voices.size})"
                    )
                    return false
                }
                val sorted = candidates.sortedWith(
                    compareByDescending<android.speech.tts.Voice> { !it.isNetworkConnectionRequired }
                        .thenByDescending { it.quality }
                )
                val femaleTokens = listOf("female", "woman", "hia", "hie", "enc", "ene", "isf", "smf", "sfg", "iob", "iod")
                val maleTokens = listOf("male", "man", "hib", "hid", "end", "enf", "ism", "smm", "ioc", "ioe")
                val chosen = sorted.firstOrNull { v ->
                    val n = v.name.lowercase(Locale.ROOT)
                    val feat = v.features.joinToString(" ").lowercase(Locale.ROOT)
                    val hay = "$n $feat"
                    if (wantMale) maleTokens.any { hay.contains(it) } else femaleTokens.any { hay.contains(it) }
                } ?: sorted.firstOrNull()
                if (chosen != null) {
                    engine.voice = chosen
                    val hay = "${chosen.name} ${chosen.features.joinToString(" ")}".lowercase(Locale.ROOT)
                    val matchedRequested = if (wantMale) {
                        maleTokens.any { hay.contains(it) }
                    } else {
                        femaleTokens.any { hay.contains(it) }
                    }
                    // Warm natural rate; subtle pitch shift only when device exposes a single gender voice.
                    engine.setPitch(if (matchedRequested) 1.0f else (if (wantMale) 0.90f else 1.06f))
                    engine.setSpeechRate(0.96f)
                    Log.i(
                        "BoloTTS",
                        "device_tts engine=${engine.defaultEngine} requested=${locale.language}-${locale.country} " +
                            "gender=${if (wantMale) "male" else "female"} selectedVoice=${chosen.name} " +
                            "selectedLocale=${chosen.locale.language}-${chosen.locale.country} inCount=${indianVoices.size}"
                    )
                    return true
                }
            }
        } catch (e: Exception) {
            Log.w("BoloTTS", "applyTtsVoice error: ${e.message}")
        }
        return false
    }

    private fun speak(
        text: String,
        hindi: Boolean,
        queue: Boolean,
        voiceGender: String,
        result: MethodChannel.Result
    ) {
        if (!queue) {
            stopMp3Playback(false)
            stopSpeech()
        } else {
            utterance++
            pendingSpeech?.success(true)
        }
        pendingSpeech = result
        val id = utterance.toString()
        val play = {
            val engine = tts
            val requestedLocale = Locale(if (hindi) "hi" else "en", "IN")
            val altIndianLocale = Locale(if (hindi) "en" else "hi", "IN")
            var activeLocale = requestedLocale
            var langStatus = engine?.setLanguage(requestedLocale) ?: TextToSpeech.LANG_NOT_SUPPORTED
            if (langStatus < 0) {
                activeLocale = altIndianLocale
                langStatus = engine?.setLanguage(altIndianLocale) ?: TextToSpeech.LANG_NOT_SUPPORTED
            }
            val voiceApplied = if (engine != null && langStatus >= 0) {
                applyTtsVoice(engine, activeLocale, voiceGender)
            } else {
                false
            }
            if (!voiceApplied) {
                Log.w(
                    "BoloTTS",
                    "Refusing non-IN device TTS voice fallback (requested=${requestedLocale.language}-${requestedLocale.country} langStatus=$langStatus)"
                )
                finishSpeech(id, false)
            } else {
                val mode = if (queue) TextToSpeech.QUEUE_ADD else TextToSpeech.QUEUE_FLUSH
                if (engine == null ||
                    engine.speak(text, mode, null, id) == TextToSpeech.ERROR) {
                    finishSpeech(id, false)
                }
            }
        }
        ensureTtsInitialized(play)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ensureTtsInitialized()

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, boloMicEventChannel)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    liveAudioEngine.attachEventSink(events)
                }
                override fun onCancel(arguments: Any?) {
                    liveAudioEngine.attachEventSink(null)
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, boloLiveChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startLiveAudio" -> {
                        try {
                            result.success(liveAudioEngine.startSession())
                        } catch (se: SecurityException) {
                            result.error("permission", se.message, null)
                        } catch (e: Exception) {
                            result.error("audio_error", e.message, null)
                        }
                    }
                    "playPcm24k" -> {
                        val bytes = call.argument<ByteArray>("pcm")
                        if (bytes != null) liveAudioEngine.playPcm24k(bytes)
                        result.success(true)
                    }
                    "playWavPreview" -> {
                        val bytes = call.argument<ByteArray>("wav")
                        if (bytes != null) liveAudioEngine.playWavBytes(bytes)
                        result.success(true)
                    }
                    "playMp3Bytes" -> {
                        val bytes = call.argument<ByteArray>("mp3")
                        if (bytes != null && bytes.isNotEmpty()) {
                            playMp3Bytes(bytes, result)
                        } else {
                            result.success(false)
                        }
                    }
                    "stopMp3" -> {
                        stopMp3Playback(false)
                        result.success(true)
                    }
                    "getLastMp3PrepareMs" -> {
                        result.success(lastMp3PrepareMs.toInt())
                    }
                    "clearPlayback" -> {
                        stopMp3Playback(false)
                        liveAudioEngine.clearPlayback()
                        result.success(true)
                    }
                    "stopLiveAudio" -> {
                        stopMp3Playback(false)
                        liveAudioEngine.stopSession()
                        result.success(true)
                    }
                    "hasMicPermission" -> {
                        val granted = ContextCompat.checkSelfPermission(
                            this,
                            Manifest.permission.RECORD_AUDIO
                        ) == PackageManager.PERMISSION_GRANTED
                        result.success(granted)
                    }
                    "requestMicPermission" -> {
                        val granted = ContextCompat.checkSelfPermission(
                            this,
                            Manifest.permission.RECORD_AUDIO
                        ) == PackageManager.PERMISSION_GRANTED
                        if (!granted) {
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(Manifest.permission.RECORD_AUDIO),
                                4902
                            )
                        }
                        result.success(granted)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, mapsConfigChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasManifestApiKey" -> result.success(hasValidManifestMapsKey())
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ttsChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "speak" -> speak(
                        call.argument<String>("text").orEmpty(),
                        call.argument<Boolean>("isHindi") == true,
                        call.argument<Boolean>("queue") == true,
                        call.argument<String>("voiceGender") ?: "female",
                        result
                    )
                    "stop" -> { stopSpeech(); result.success(true) }
                    "assistantListen" -> recognizer.listen(call.argument<String>("locale") ?: "hi-IN", call.argument<String>("echo"), {
                        pendingSpeech?.success(null)
                        pendingSpeech = null
                        stopSpeech()
                    }, result)
                    "assistantCancel" -> { recognizer.cancel(); result.success(null) }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, upiAppsChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isAppInstalled" -> {
                        val packageName = call.argument<String>("packageName")
                        if (packageName.isNullOrBlank()) {
                            result.success(false)
                        } else {
                            result.success(isPackageInstalled(packageName))
                        }
                    }
                    "hasAnyUpiApp" -> {
                        result.success(hasAnyUpiHandler())
                    }
                    "getInstalledUpiAppsWithIcons" -> {
                        result.success(getInstalledUpiAppsWithIcons())
                    }
                    "getAppIcon" -> {
                        val packageName = call.argument<String>("packageName")
                        if (packageName.isNullOrBlank()) {
                            result.success(null)
                        } else {
                            result.success(loadAppIconPng(packageName))
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, notificationsChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestPermission" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            val granted = ContextCompat.checkSelfPermission(
                                this,
                                Manifest.permission.POST_NOTIFICATIONS
                            ) == PackageManager.PERMISSION_GRANTED
                            if (!granted) {
                                ActivityCompat.requestPermissions(
                                    this,
                                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                    4901
                                )
                            }
                            result.success(granted)
                        } else {
                            result.success(true)
                        }
                    }
                    "showNotification" -> {
                        val id = call.argument<String>("id") ?: System.currentTimeMillis().toString()
                        val title = call.argument<String>("title") ?: "Apna GaonBazaar"
                        val body = call.argument<String>("body") ?: ""
                        val channelId = call.argument<String>("channelId") ?: "gb_customer_orders"
                        val channelName = call.argument<String>("channelName") ?: "Order Updates"
                        val sound = call.argument<Boolean>("sound") != false
                        val vibrate = call.argument<Boolean>("vibrate") != false
                        result.success(showOrderNotification(id, title, body, channelId, channelName, sound, vibrate))
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun showOrderNotification(
        id: String,
        title: String,
        body: String,
        channelId: String,
        channelName: String,
        sound: Boolean,
        vibrate: Boolean
    ): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            return false
        }
        return try {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val soundUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val effectiveChannelId = if (sound && vibrate) channelId else "${channelId}_s${if (sound) 1 else 0}_v${if (vibrate) 1 else 0}"
                val channel = NotificationChannel(
                    effectiveChannelId,
                    channelName,
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "Real-time order and delivery alerts"
                    enableVibration(vibrate)
                    if (vibrate) vibrationPattern = longArrayOf(0, 220, 120, 220)
                    if (sound) {
                        setSound(
                            soundUri,
                            AudioAttributes.Builder()
                                .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                                .build()
                        )
                    } else {
                        setSound(null, null)
                    }
                    lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
                }
                manager.createNotificationChannel(channel)
                val launchIntent = Intent(this, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                }
                val pi = PendingIntent.getActivity(
                    this,
                    id.hashCode(),
                    launchIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
                val smallIcon = if (applicationInfo.icon != 0) applicationInfo.icon else android.R.drawable.stat_notify_more
                val builder = NotificationCompat.Builder(this, effectiveChannelId)
                    .setSmallIcon(smallIcon)
                    .setContentTitle(title)
                    .setContentText(body)
                    .setStyle(NotificationCompat.BigTextStyle().bigText(body))
                    .setPriority(NotificationCompat.PRIORITY_HIGH)
                    .setCategory(NotificationCompat.CATEGORY_STATUS)
                    .setAutoCancel(true)
                    .setContentIntent(pi)
                    .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                if (sound) builder.setSound(soundUri)
                if (vibrate) builder.setVibrate(longArrayOf(0, 220, 120, 220))
                NotificationManagerCompat.from(this).notify(id.hashCode(), builder.build())
                true
            } else {
                val launchIntent = Intent(this, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                }
                val pi = PendingIntent.getActivity(
                    this,
                    id.hashCode(),
                    launchIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
                val smallIcon = if (applicationInfo.icon != 0) applicationInfo.icon else android.R.drawable.stat_notify_more
                val builder = NotificationCompat.Builder(this, channelId)
                    .setSmallIcon(smallIcon)
                    .setContentTitle(title)
                    .setContentText(body)
                    .setStyle(NotificationCompat.BigTextStyle().bigText(body))
                    .setPriority(NotificationCompat.PRIORITY_HIGH)
                    .setAutoCancel(true)
                    .setContentIntent(pi)
                if (sound) builder.setSound(soundUri)
                if (vibrate) builder.setVibrate(longArrayOf(0, 220, 120, 220))
                NotificationManagerCompat.from(this).notify(id.hashCode(), builder.build())
                true
            }
        } catch (_: Exception) {
            false
        }
    }

    @Suppress("DEPRECATION")
    private fun getInstalledUpiAppsWithIcons(): List<Map<String, Any?>> {
        val list = mutableListOf<Map<String, Any?>>()
        try {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse("upi://pay"))
            val activities = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                packageManager.queryIntentActivities(intent, PackageManager.ResolveInfoFlags.of(0))
            } else {
                packageManager.queryIntentActivities(intent, 0)
            }
            val seenPackages = HashSet<String>()
            for (info in activities) {
                val pkg = info.activityInfo?.packageName ?: continue
                if (!seenPackages.add(pkg)) continue
                val label = info.loadLabel(packageManager)?.toString()?.trim().orEmpty()
                val iconBytes = loadAppIconPng(pkg)
                list.add(
                    mapOf(
                        "packageName" to pkg,
                        "appName" to (if (label.isNotEmpty()) label else pkg),
                        "iconBytes" to iconBytes
                    )
                )
            }
        } catch (_: Exception) {
        }
        return list
    }

    @Suppress("DEPRECATION")
    private fun loadAppIconPng(packageName: String): ByteArray? {
        return try {
            val drawable = packageManager.getApplicationIcon(packageName)
            drawableToPngBytes(drawable)
        } catch (_: Exception) {
            null
        }
    }

    private fun drawableToPngBytes(drawable: Drawable): ByteArray? {
        return try {
            val sizePx = 96
            val bitmap = if (drawable is BitmapDrawable && drawable.bitmap != null) {
                Bitmap.createScaledBitmap(drawable.bitmap, sizePx, sizePx, true)
            } else {
                val bmp = Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.ARGB_8888)
                val canvas = Canvas(bmp)
                drawable.setBounds(0, 0, canvas.width, canvas.height)
                drawable.draw(canvas)
                bmp
            }
            val stream = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.PNG, 92, stream)
            stream.toByteArray()
        } catch (_: Exception) {
            null
        }
    }

    @Suppress("DEPRECATION")
    private fun isPackageInstalled(packageName: String): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                packageManager.getPackageInfo(packageName, PackageManager.PackageInfoFlags.of(0))
            } else {
                packageManager.getPackageInfo(packageName, 0)
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    @Suppress("DEPRECATION")
    private fun hasValidManifestMapsKey(): Boolean {
        return try {
            val appInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                packageManager.getApplicationInfo(
                    packageName,
                    PackageManager.ApplicationInfoFlags.of(PackageManager.GET_META_DATA.toLong())
                )
            } else {
                packageManager.getApplicationInfo(packageName, PackageManager.GET_META_DATA)
            }
            val raw = appInfo.metaData?.getString("com.google.android.geo.API_KEY")?.trim().orEmpty()
            val blocked = setOf(
                "AIzaSyGaonBazaarVillageMapsKeyMinapurMuzaffarpur",
                "AIzaSyBqHZrBX7WMEw2vt5COVwfK7a4lZpGapMc"
            )
            raw.startsWith("AIza") && raw.length >= 20 && raw !in blocked
        } catch (_: Exception) {
            false
        }
    }

    @Suppress("DEPRECATION")
    private fun hasAnyUpiHandler(): Boolean {
        return try {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse("upi://pay"))
            val activities = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                packageManager.queryIntentActivities(intent, PackageManager.ResolveInfoFlags.of(0))
            } else {
                packageManager.queryIntentActivities(intent, 0)
            }
            activities.isNotEmpty()
        } catch (_: Exception) {
            false
        }
    }

    override fun onDestroy() {
        try {
            stopMp3Playback(false)
            liveAudioEngine.stopSession()
            recognizer.cancel()
            stopSpeech()
            tts?.shutdown()
            tts = null
            ttsReady = false
        } catch (_: Exception) {
        }
        super.onDestroy()
    }
}
