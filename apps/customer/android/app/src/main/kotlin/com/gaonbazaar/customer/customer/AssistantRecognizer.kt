package com.gaonbazaar.customer.customer

import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import io.flutter.plugin.common.MethodChannel

/** Each listen owns a recognizer so callbacks from a cancelled turn cannot finish the next one. */
class AssistantRecognizer(private val context: Context) {
    private var engine: SpeechRecognizer? = null
    private var pending: MethodChannel.Result? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private var retryRunnable: Runnable? = null

    fun cancel() {
        retryRunnable?.let { mainHandler.removeCallbacks(it) }
        retryRunnable = null
        val old = engine
        engine = null
        old?.cancel()
        old?.destroy()
        pending?.success(null)
        pending = null
    }

    fun listen(
        locale: String,
        echo: String?,
        onInterrupt: () -> Unit,
        result: MethodChannel.Result,
        onDevice: Boolean = false,
        retriedBusy: Boolean = false,
    ) {
        cancel()
        pending = result
        try {
            val recognizer = if (onDevice && Build.VERSION.SDK_INT >= 31) {
                SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
            } else {
                SpeechRecognizer.createSpeechRecognizer(context)
            }
            engine = recognizer
            var language = ""
            var interrupted = false
            val echoWords = echo?.lowercase()?.split(Regex("[^\\p{L}\\p{M}\\p{N}]+"))?.toSet()
            fun customerSpeech(words: String?): Boolean {
                if (echoWords == null || interrupted) return true
                val distinct = words.orEmpty().lowercase().split(Regex("[^\\p{L}\\p{M}\\p{N}]+"))
                    .any { it.isNotBlank() && it !in echoWords }
                if (distinct && engine === recognizer) {
                    interrupted = true
                    onInterrupt()
                }
                return distinct
            }
            recognizer.setRecognitionListener(object : RecognitionListener {
                private fun finish(words: String?, error: Int? = null) {
                    if (engine !== recognizer) return
                    engine = null
                    pending = null
                    recognizer.destroy()
                    if (error != null) result.error("speech_$error", null, null)
                    else result.success(mapOf("text" to words, "language" to language))
                }
                override fun onResults(results: Bundle?) {
                    val words = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
                    finish(if (customerSpeech(words)) words else "")
                }
                override fun onError(error: Int) {
                    if (engine !== recognizer) return
                    if (error == SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS) {
                        finish(null, error)
                        return
                    }
                    if (!retriedBusy &&
                        (error == SpeechRecognizer.ERROR_RECOGNIZER_BUSY || error == SpeechRecognizer.ERROR_CLIENT)) {
                        engine = null
                        pending = null
                        recognizer.destroy()
                        val retry = Runnable {
                            retryRunnable = null
                            listen(locale, echo, onInterrupt, result, onDevice = onDevice, retriedBusy = true)
                        }
                        retryRunnable = retry
                        mainHandler.postDelayed(retry, 240L)
                        return
                    }
                    val networkFailed = error == SpeechRecognizer.ERROR_NETWORK ||
                        error == SpeechRecognizer.ERROR_NETWORK_TIMEOUT || error == SpeechRecognizer.ERROR_SERVER
                    if (!onDevice && networkFailed && Build.VERSION.SDK_INT >= 31 &&
                        SpeechRecognizer.isOnDeviceRecognitionAvailable(context)) {
                        engine = null
                        pending = null
                        recognizer.destroy()
                        listen(locale, echo, onInterrupt, result, onDevice = true, retriedBusy = retriedBusy)
                        return
                    }
                    if (error == SpeechRecognizer.ERROR_NO_MATCH || error == SpeechRecognizer.ERROR_SPEECH_TIMEOUT) finish("")
                    else finish(null, error)
                }
                override fun onLanguageDetection(results: Bundle) {
                    if (Build.VERSION.SDK_INT >= 34) language = results.getString(SpeechRecognizer.DETECTED_LANGUAGE).orEmpty()
                }
                override fun onReadyForSpeech(params: Bundle?) {}
                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(rmsdB: Float) {}
                override fun onBufferReceived(buffer: ByteArray?) {}
                override fun onEndOfSpeech() {}
                override fun onPartialResults(partialResults: Bundle?) {
                    customerSpeech(partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull())
                }
                override fun onEvent(eventType: Int, params: Bundle?) {}
            })
            val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale)
                putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, echo != null)
                putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_MINIMUM_LENGTH_MILLIS, 1200L)
                putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 3000L)
                putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_POSSIBLY_COMPLETE_SILENCE_LENGTH_MILLIS, 2000L)
                if (Build.VERSION.SDK_INT >= 34) {
                    val languages = arrayListOf("hi-IN", "en-IN")
                    putExtra(RecognizerIntent.EXTRA_ENABLE_LANGUAGE_DETECTION, true)
                    putStringArrayListExtra(RecognizerIntent.EXTRA_LANGUAGE_DETECTION_ALLOWED_LANGUAGES, languages)
                    putExtra(RecognizerIntent.EXTRA_ENABLE_LANGUAGE_SWITCH, RecognizerIntent.LANGUAGE_SWITCH_BALANCED)
                    putStringArrayListExtra(RecognizerIntent.EXTRA_LANGUAGE_SWITCH_ALLOWED_LANGUAGES, languages)
                }
            }
            recognizer.startListening(intent)
        } catch (e: RuntimeException) {
            pending = null
            cancel()
            result.error("speech_unavailable", e.message, null)
        }
    }
}

