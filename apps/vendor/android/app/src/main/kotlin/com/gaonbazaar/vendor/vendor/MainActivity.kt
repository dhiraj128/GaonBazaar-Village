package com.gaonbazaar.vendor.vendor

import android.Manifest
import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val VOICE_CHANNEL = "com.gaonbazaar.vendor/voice"
        private const val APP_INFO_CHANNEL = "com.gaonbazaar.vendor/app_info"
        private const val NOTIFICATIONS_CHANNEL = "com.gaonbazaar.vendor/notifications"
        private const val REQ_RECORD_AUDIO = 4102
        private const val REQ_SPEECH_INTENT = 4103
    }

    private var voiceChannel: MethodChannel? = null
    private var speechRecognizer: SpeechRecognizer? = null
    private var pendingVoiceResult: MethodChannel.Result? = null
    private var pendingLangTag: String = "hi-IN"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, APP_INFO_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getAppVersion" -> {
                    try {
                        val pkgInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            packageManager.getPackageInfo(packageName, PackageManager.PackageInfoFlags.of(0))
                        } else {
                            @Suppress("DEPRECATION")
                            packageManager.getPackageInfo(packageName, 0)
                        }
                        val vCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            pkgInfo.longVersionCode
                        } else {
                            @Suppress("DEPRECATION")
                            pkgInfo.versionCode.toLong()
                        }
                        result.success(
                            mapOf(
                                "versionName" to (pkgInfo.versionName ?: "1.0.6"),
                                "versionCode" to vCode.toInt()
                            )
                        )
                    } catch (_: Exception) {
                        result.success(mapOf("versionName" to "1.0.6", "versionCode" to 9006))
                    }
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, NOTIFICATIONS_CHANNEL).setMethodCallHandler { call, result ->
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
                                4902
                            )
                        }
                        result.success(granted)
                    } else {
                        result.success(true)
                    }
                }
                "showNotification" -> {
                    val id = call.argument<String>("id") ?: System.currentTimeMillis().toString()
                    val title = call.argument<String>("title") ?: "Gaon Dukaan"
                    val body = call.argument<String>("body") ?: ""
                    val channelId = call.argument<String>("channelId") ?: "gb_vendor_orders"
                    val channelName = call.argument<String>("channelName") ?: "Store Orders"
                    val sound = call.argument<Boolean>("sound") != false
                    val vibrate = call.argument<Boolean>("vibrate") != false
                    result.success(showStoreNotification(id, title, body, channelId, channelName, sound, vibrate))
                }
                else -> result.notImplemented()
            }
        }
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, VOICE_CHANNEL)
        voiceChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "startListening" -> {
                    val langTag = call.argument<String>("languageTag") ?: "hi-IN"
                    pendingLangTag = langTag
                    val granted = ContextCompat.checkSelfPermission(
                        this,
                        Manifest.permission.RECORD_AUDIO
                    ) == PackageManager.PERMISSION_GRANTED
                    if (!granted) {
                        completePendingError("PERMISSION_REQUIRED", "Microphone permission required")
                        pendingVoiceResult = result
                        ActivityCompat.requestPermissions(
                            this,
                            arrayOf(Manifest.permission.RECORD_AUDIO),
                            REQ_RECORD_AUDIO
                        )
                    } else {
                        pendingVoiceResult = result
                        startNativeSpeech(langTag)
                    }
                }
                "stopListening" -> {
                    speechRecognizer?.stopListening()
                    result.success(true)
                }
                "cancelListening" -> {
                    try {
                        speechRecognizer?.cancel()
                    } catch (_: Exception) {
                    }
                    completePendingSuccess(mapOf("cancelled" to true, "text" to ""))
                    result.success(true)
                }
                "isAvailable" -> {
                    result.success(SpeechRecognizer.isRecognitionAvailable(this))
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun startNativeSpeech(langTag: String) {
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, langTag)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, langTag)
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3)
        }

        if (!SpeechRecognizer.isRecognitionAvailable(this)) {
            if (intent.resolveActivity(packageManager) != null) {
                try {
                    startActivityForResult(intent, REQ_SPEECH_INTENT)
                    return
                } catch (_: Exception) {
                }
            }
            completePendingSuccess(mapOf("unavailable" to true, "text" to ""))
            return
        }

        try {
            speechRecognizer?.destroy()
            val recognizer = SpeechRecognizer.createSpeechRecognizer(this)
            speechRecognizer = recognizer
            var speechStarted = false
            var peakRmsDb = -10.0f
            recognizer.setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) {}
                override fun onBeginningOfSpeech() {
                    speechStarted = true
                }
                override fun onRmsChanged(rmsdB: Float) {
                    if (rmsdB > peakRmsDb) peakRmsDb = rmsdB
                }
                override fun onBufferReceived(buffer: ByteArray?) {}
                override fun onEndOfSpeech() {}
                override fun onError(error: Int) {
                    val code = when (error) {
                        SpeechRecognizer.ERROR_AUDIO -> "ERROR_AUDIO"
                        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "PERMISSION_DENIED"
                        SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT -> "ERROR_NETWORK"
                        SpeechRecognizer.ERROR_NO_MATCH -> "NO_MATCH"
                        SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> "BUSY"
                        SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "TIMEOUT"
                        else -> "ERROR_$error"
                    }
                    completePendingSuccess(mapOf("error" to code, "text" to ""))
                }

                override fun onResults(results: Bundle?) {
                    val matches = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                    val top = matches?.firstOrNull()?.trim() ?: ""
                    val scores = results?.getFloatArray(SpeechRecognizer.CONFIDENCE_SCORES)
                    val topConfidence = if (scores != null && scores.isNotEmpty()) scores[0].toDouble() else 1.0
                    val hasVoiceActivity = speechStarted || peakRmsDb > 1.5f
                    if (top.isEmpty() || (!hasVoiceActivity && topConfidence in 0.0..0.25 && top.length < 2)) {
                        completePendingSuccess(mapOf("error" to "NO_MATCH", "text" to ""))
                        return
                    }
                    completePendingSuccess(
                        mapOf(
                            "text" to top,
                            "alternatives" to (matches ?: emptyList<String>()),
                            "confidence" to topConfidence,
                            "speechDetected" to hasVoiceActivity
                        )
                    )
                }

                override fun onPartialResults(partialResults: Bundle?) {
                    val partial = partialResults
                        ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                        ?.firstOrNull()
                        ?.trim()
                    if (!partial.isNullOrEmpty()) {
                        runOnUiThread {
                            voiceChannel?.invokeMethod("onPartialResult", partial)
                        }
                    }
                }

                override fun onEvent(eventType: Int, params: Bundle?) {}
            })
            recognizer.startListening(intent)
        } catch (e: Exception) {
            completePendingSuccess(mapOf("unavailable" to true, "error" to (e.message ?: "init_failed"), "text" to ""))
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_RECORD_AUDIO) {
            if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
                startNativeSpeech(pendingLangTag)
            } else {
                completePendingSuccess(mapOf("permissionDenied" to true, "text" to ""))
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_SPEECH_INTENT) {
            if (resultCode == Activity.RESULT_OK && data != null) {
                val matches = data.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)
                val top = matches?.firstOrNull()?.trim() ?: ""
                completePendingSuccess(mapOf("text" to top, "alternatives" to (matches ?: emptyList<String>())))
            } else {
                completePendingSuccess(mapOf("cancelled" to true, "text" to ""))
            }
        }
    }

    private fun completePendingSuccess(payload: Map<String, Any>) {
        val cb = pendingVoiceResult ?: return
        pendingVoiceResult = null
        runOnUiThread { cb.success(payload) }
    }

    private fun completePendingError(code: String, msg: String) {
        val cb = pendingVoiceResult ?: return
        pendingVoiceResult = null
        runOnUiThread { cb.error(code, msg, null) }
    }

    private fun showStoreNotification(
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
            val effectiveChannelId = if (sound && vibrate) channelId else "${channelId}_s${if (sound) 1 else 0}_v${if (vibrate) 1 else 0}"
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val channel = NotificationChannel(
                    effectiveChannelId,
                    channelName,
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "New orders and store alerts"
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
            }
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
        } catch (_: Exception) {
            false
        }
    }

    override fun onDestroy() {
        try {
            speechRecognizer?.destroy()
        } catch (_: Exception) {
        }
        speechRecognizer = null
        super.onDestroy()
    }
}
