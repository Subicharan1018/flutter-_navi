package com.navivibe.navivibe

import android.media.audiofx.Visualizer
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * The live sonar on Now Playing: a `Visualizer` on the player's own audio
 * session, sending its FFT bytes to Dart (lib/features/live_sonar). It reads
 * only what this app is playing, never the microphone, but Android still asks
 * for the microphone permission before a Visualizer may run.
 *
 * Exists only while the sonar is on: "stop" releases it.
 */
object VisualizerChannel {
    private const val TAG = "NaviSonar"

    private var visualizer: Visualizer? = null
    private var sink: EventChannel.EventSink? = null
    private val main = Handler(Looper.getMainLooper())

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, "com.navivibe/visualizer").setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> try {
                    val id = call.argument<Int>("sessionId") ?: 0
                    require(id != 0) // session 0 is the whole phone's output
                    result.success(start(id))
                } catch (e: Exception) {
                    stop()
                    result.error("visualizer", e.message, null)
                }
                "stop" -> {
                    stop()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        EventChannel(messenger, "com.navivibe/visualizer/fft").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                sink = events
            }

            override fun onCancel(arguments: Any?) {
                sink = null
            }
        })
    }

    /** Returns the sampling rate in Hz, which the band maths needs. */
    private fun start(sessionId: Int): Double {
        stop()
        val v = Visualizer(sessionId)
        v.enabled = false
        v.captureSize = Visualizer.getCaptureSizeRange()[1].coerceAtMost(1024)
        v.setDataCaptureListener(
            object : Visualizer.OnDataCaptureListener {
                override fun onWaveFormDataCapture(vis: Visualizer?, waveform: ByteArray?, samplingRate: Int) {}

                override fun onFftDataCapture(vis: Visualizer?, fft: ByteArray?, samplingRate: Int) {
                    val copy = fft?.copyOf() ?: return
                    main.post { sink?.success(copy) }
                }
            },
            Visualizer.getMaxCaptureRate().coerceAtMost(20000), // about 20 a second
            false,
            true,
        )
        v.enabled = true
        visualizer = v
        Log.i(TAG, "visualizer on session $sessionId, ${v.captureSize}-point FFT")
        return v.samplingRate / 1000.0 // milliHertz → Hz
    }

    private fun stop() {
        visualizer?.let {
            try {
                it.enabled = false
                it.release()
            } catch (e: Exception) {
                Log.w(TAG, "release failed: ${e.message}")
            }
        }
        visualizer = null
    }
}
