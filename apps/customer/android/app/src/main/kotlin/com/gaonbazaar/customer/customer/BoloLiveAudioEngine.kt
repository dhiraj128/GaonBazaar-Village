package com.gaonbazaar.customer.customer

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.NoiseSuppressor
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.EventChannel
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.sqrt

/**
 * Full-duplex 16kHz PCM capture (with hardware AEC + NoiseSuppressor) and
 * 24kHz PCM streaming playback engine for Bolo Live voice calls.
 */
class BoloLiveAudioEngine(private val context: Context) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null

    private val isCapturing = AtomicBoolean(false)
    private var captureThread: Thread? = null
    private var audioRecord: AudioRecord? = null
    private var aec: AcousticEchoCanceler? = null
    private var noiseSuppressor: NoiseSuppressor? = null

    private val isPlaying = AtomicBoolean(false)
    private var playbackThread: Thread? = null
    private var audioTrack: AudioTrack? = null
    private val playbackQueue = LinkedBlockingQueue<ByteArray>()

    @Volatile
    private var previousAudioMode: Int = AudioManager.MODE_NORMAL
    private var aecActive: Boolean = false
    private var nsActive: Boolean = false

    fun attachEventSink(sink: EventChannel.EventSink?) {
        eventSink = sink
    }

    fun startSession(): Map<String, Any> {
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO)
            != PackageManager.PERMISSION_GRANTED
        ) {
            throw SecurityException("RECORD_AUDIO permission missing")
        }
        stopSession()

        val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        if (audioManager != null) {
            previousAudioMode = audioManager.mode
            try {
                audioManager.mode = AudioManager.MODE_IN_COMMUNICATION
                routeToSpeakerIfNoHeadset(audioManager)
            } catch (_: Exception) {
            }
        }

        ensurePlaybackTrack()
        startCaptureLoop()
        return mapOf(
            "started" to true,
            "aecActive" to aecActive,
            "nsActive" to nsActive,
            "inputSampleRate" to 16000,
            "outputSampleRate" to 24000,
        )
    }

    fun playPcm24k(chunk: ByteArray) {
        if (chunk.isEmpty()) return
        ensurePlaybackTrack()
        playbackQueue.offer(chunk)
    }

    fun playWavBytes(wavBytes: ByteArray) {
        if (wavBytes.size <= 44) return
        val pcm = wavBytes.copyOfRange(44, wavBytes.size)
        clearPlayback()
        playPcm24k(pcm)
    }

    fun clearPlayback() {
        playbackQueue.clear()
        val track = audioTrack ?: return
        try {
            track.pause()
            track.flush()
            track.play()
        } catch (_: Exception) {
        }
    }

    fun stopSession() {
        isCapturing.set(false)
        try {
            captureThread?.join(350)
        } catch (_: Exception) {
        }
        captureThread = null

        try {
            aec?.release()
        } catch (_: Exception) {
        }
        aec = null
        aecActive = false

        try {
            noiseSuppressor?.release()
        } catch (_: Exception) {
        }
        noiseSuppressor = null
        nsActive = false

        try {
            audioRecord?.stop()
        } catch (_: Exception) {
        }
        try {
            audioRecord?.release()
        } catch (_: Exception) {
        }
        audioRecord = null

        isPlaying.set(false)
        playbackQueue.clear()
        playbackQueue.offer(ByteArray(0))
        try {
            playbackThread?.join(350)
        } catch (_: Exception) {
        }
        playbackThread = null

        try {
            audioTrack?.pause()
            audioTrack?.flush()
            audioTrack?.release()
        } catch (_: Exception) {
        }
        audioTrack = null

        val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        if (audioManager != null) {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    audioManager.clearCommunicationDevice()
                } else {
                    @Suppress("DEPRECATION")
                    audioManager.isSpeakerphoneOn = false
                }
                audioManager.mode = previousAudioMode
            } catch (_: Exception) {
            }
        }
    }

    private fun routeToSpeakerIfNoHeadset(audioManager: AudioManager) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val devices = audioManager.availableCommunicationDevices
            val hasExternalHeadset = devices.any {
                it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                    it.type == AudioDeviceInfo.TYPE_BLE_HEADSET ||
                    it.type == AudioDeviceInfo.TYPE_WIRED_HEADSET ||
                    it.type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES ||
                    it.type == AudioDeviceInfo.TYPE_USB_HEADSET
            }
            if (!hasExternalHeadset) {
                val speaker = devices.firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }
                if (speaker != null) {
                    audioManager.setCommunicationDevice(speaker)
                }
            }
        } else {
            @Suppress("DEPRECATION")
            val wiredOrBt = audioManager.isWiredHeadsetOn || audioManager.isBluetoothScoOn || audioManager.isBluetoothA2dpOn
            if (!wiredOrBt) {
                @Suppress("DEPRECATION")
                audioManager.isSpeakerphoneOn = true
            }
        }
    }

    private fun ensurePlaybackTrack() {
        if (audioTrack != null && isPlaying.get()) return
        val outRate = 24000
        val minBuf = AudioTrack.getMinBufferSize(
            outRate,
            AudioFormat.CHANNEL_OUT_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        ).coerceAtLeast(4800)

        val attrs = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
            .build()
        val format = AudioFormat.Builder()
            .setSampleRate(outRate)
            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
            .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
            .build()

        val track = AudioTrack.Builder()
            .setAudioAttributes(attrs)
            .setAudioFormat(format)
            .setBufferSizeInBytes(minBuf * 4)
            .setTransferMode(AudioTrack.MODE_STREAM)
            .build()
        track.play()
        audioTrack = track
        isPlaying.set(true)

        playbackThread = Thread {
            while (isPlaying.get()) {
                try {
                    val data = playbackQueue.take()
                    if (!isPlaying.get()) break
                    if (data.isNotEmpty()) {
                        var offset = 0
                        while (offset < data.size && isPlaying.get()) {
                            val written = track.write(data, offset, data.size - offset, AudioTrack.WRITE_BLOCKING)
                            if (written <= 0) break
                            offset += written
                        }
                    }
                } catch (_: InterruptedException) {
                    break
                } catch (_: Exception) {
                }
            }
        }.apply {
            name = "BoloAudioTrackThread"
            start()
        }
    }

    private fun startCaptureLoop() {
        val sampleRate = 16000
        val minBuf = AudioRecord.getMinBufferSize(
            sampleRate,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        ).coerceAtLeast(3200)

        val record = AudioRecord(
            MediaRecorder.AudioSource.VOICE_COMMUNICATION,
            sampleRate,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
            minBuf * 2
        )
        if (record.state != AudioRecord.STATE_INITIALIZED) {
            record.release()
            throw IllegalStateException("AudioRecord failed to initialize")
        }
        val sessionId = record.audioSessionId
        try {
            if (AcousticEchoCanceler.isAvailable()) {
                aec = AcousticEchoCanceler.create(sessionId)?.apply {
                    enabled = true
                    aecActive = enabled
                }
            }
        } catch (_: Exception) {
        }
        try {
            if (NoiseSuppressor.isAvailable()) {
                noiseSuppressor = NoiseSuppressor.create(sessionId)?.apply {
                    enabled = true
                    nsActive = enabled
                }
            }
        } catch (_: Exception) {
        }

        audioRecord = record
        isCapturing.set(true)
        record.startRecording()

        captureThread = Thread {
            val frameBuf = ByteArray(3200) // ~100ms of 16kHz 16-bit mono PCM
            while (isCapturing.get()) {
                val read = try {
                    record.read(frameBuf, 0, frameBuf.size)
                } catch (_: Exception) {
                    -1
                }
                if (read > 0 && isCapturing.get()) {
                    val slice = frameBuf.copyOf(read)
                    val rms = computeNormalizedRms(slice)
                    mainHandler.post {
                        eventSink?.success(
                            mapOf(
                                "pcm" to slice,
                                "rms" to rms,
                            )
                        )
                    }
                }
            }
        }.apply {
            name = "BoloAudioCaptureThread"
            start()
        }
    }

    private fun computeNormalizedRms(pcm: ByteArray): Double {
        if (pcm.size < 2) return 0.0
        var sumSq = 0.0
        var count = 0
        var i = 0
        while (i + 1 < pcm.size) {
            val lo = pcm[i].toInt() and 0xFF
            val hi = pcm[i + 1].toInt() and 0xFF
            val sample = ((hi shl 8) or lo).toShort().toDouble()
            sumSq += sample * sample
            count++
            i += 2
        }
        if (count == 0) return 0.0
        val rms = sqrt(sumSq / count)
        return (rms / 6000.0).coerceIn(0.0, 1.0)
    }
}
