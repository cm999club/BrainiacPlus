package com.cm999club.brainiac_plus

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Handler
import android.os.Looper
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import kotlin.concurrent.thread

/**
 * Captures the phone's microphone as raw PCM and hands it to Dart.
 *
 * Written against AudioRecord directly rather than pulled in as a package:
 * the project's pubspec is a locked file, so a recording plugin is not an
 * option — and this needs no dependency at all.
 *
 * The format is not a preference. The desktop's voice detector reads frames
 * of 20 ms assuming 16 kHz mono 16-bit, and whisper is fed the result; at any
 * other rate it hears noise and transcribes nothing, a failure that presents
 * itself as "the microphone doesn't work".
 */
class MicStreamer(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : EventChannel.StreamHandler {

    companion object {
        const val SAMPLE_RATE = 16000
        const val METHOD_CHANNEL = "brainiac/mic"
        const val EVENT_CHANNEL = "brainiac/mic/frames"
        const val PERMISSION_REQUEST = 4711

        /** 20 ms at 16 kHz mono 16-bit — the frame the desktop expects. */
        const val FRAME_BYTES = 640
    }

    private val methods = MethodChannel(messenger, METHOD_CHANNEL)
    private val events = EventChannel(messenger, EVENT_CHANNEL)
    private val main = Handler(Looper.getMainLooper())

    private var recorder: AudioRecord? = null
    private var recording = false
    private var sink: EventChannel.EventSink? = null
    private var pendingPermission: MethodChannel.Result? = null

    init {
        events.setStreamHandler(this)
        methods.setMethodCallHandler { call, result ->
            when (call.method) {
                "hasPermission" -> result.success(hasPermission())
                "requestPermission" -> requestPermission(result)
                "start" -> result.success(start())
                "stop" -> {
                    stop()
                    result.success(true)
                }
                "isRecording" -> result.success(recording)
                else -> result.notImplemented()
            }
        }
    }

    private fun hasPermission(): Boolean =
        ContextCompat.checkSelfPermission(activity, Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED

    private fun requestPermission(result: MethodChannel.Result) {
        if (hasPermission()) {
            result.success(true)
            return
        }
        // One request at a time: a second dialog while the first is open
        // leaves the earlier result never answered, and Dart waiting forever.
        if (pendingPermission != null) {
            result.success(false)
            return
        }
        pendingPermission = result
        ActivityCompat.requestPermissions(
            activity,
            arrayOf(Manifest.permission.RECORD_AUDIO),
            PERMISSION_REQUEST,
        )
    }

    /** Called by the activity when the system dialog is answered. */
    fun onPermissionResult(requestCode: Int, grantResults: IntArray) {
        if (requestCode != PERMISSION_REQUEST) return
        val granted =
            grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        pendingPermission?.success(granted)
        pendingPermission = null
    }

    private fun start(): Boolean {
        if (recording) return true
        if (!hasPermission()) return false

        val minimum = AudioRecord.getMinBufferSize(
            SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        if (minimum <= 0) return false

        // Several frames of headroom: a buffer sized exactly to the minimum
        // drops audio the moment the thread is scheduled late, and dropped
        // audio in the middle of a word is a sentence the desktop never
        // finishes.
        val bufferSize = maxOf(minimum, FRAME_BYTES * 8)

        val record = try {
            AudioRecord(
                MediaRecorder.AudioSource.VOICE_RECOGNITION,
                SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                bufferSize,
            )
        } catch (e: Exception) {
            return false
        }

        if (record.state != AudioRecord.STATE_INITIALIZED) {
            record.release()
            return false
        }

        recorder = record
        recording = true
        record.startRecording()
        // The microphone keeps working (and stays visible in the
        // notification shade) if the user leaves the app.
        MicForegroundService.start(activity)

        thread(name = "brainiac-mic") {
            val buffer = ByteArray(FRAME_BYTES)
            while (recording) {
                val read = record.read(buffer, 0, buffer.size)
                if (read < 0) {
                    // An error code, not a short read: the microphone was
                    // taken (a call, another recorder) or died. Looping on it
                    // burned CPU forever while the screen said «streaming»;
                    // ending the stream lets Dart stop and say why.
                    recording = false
                    main.post { sink?.endOfStream() }
                    break
                }
                if (read == 0) continue
                val frame = if (read == buffer.size) buffer.copyOf() else buffer.copyOf(read)
                // Sinks are main-thread only; posting keeps the capture
                // thread free to keep reading while Dart deals with the data.
                main.post { sink?.success(frame) }
            }
        }
        return true
    }

    private fun stop() {
        if (recording || recorder != null) MicForegroundService.stop(activity)
        recording = false
        val record = recorder
        recorder = null
        try {
            if (record?.state == AudioRecord.STATE_INITIALIZED) record.stop()
        } catch (_: IllegalStateException) {
            // Already stopped; nothing to undo.
        }
        record?.release()
    }

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink?) {
        this.sink = sink
    }

    override fun onCancel(arguments: Any?) {
        // Dart stopped listening: the microphone has no one to talk to, so it
        // closes. Leaving it open would be a recording nobody can see.
        stop()
        sink = null
    }

    fun dispose() {
        stop()
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
    }
}
