package com.gaonbazaar.vendor.vendor

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val VOICE_CHANNEL = "com.gaonbazaar.vendor/voice"
        private const val REQ_RECORD_AUDIO = 4102
        private const val REQ_SPEECH_INTENT = 4103
    }

    private var voiceChannel: MethodChannel? = null
    private var speechRecognizer: SpeechRecognizer? = null
    private var pendingVoiceResult: MethodChannel.Result? = null
    private var pendingLangTag: String = "hi-IN"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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
            recognizer.setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) {}
                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(rmsdB: Float) {}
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
                    completePendingSuccess(mapOf("text" to top, "alternatives" to (matches ?: emptyList<String>())))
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

    override fun onDestroy() {
        try {
            speechRecognizer?.destroy()
        } catch (_: Exception) {
        }
        speechRecognizer = null
        super.onDestroy()
    }
}
