package app.takomic

import android.annotation.SuppressLint
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.AutomaticGainControl
import android.media.audiofx.NoiseSuppressor
import android.os.Process
import android.os.SystemClock
import android.util.Log
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin

/**
 * Captures the microphone as 48 kHz mono s16le in 20 ms frames (960 samples = 1920 bytes,
 * docs/protocol.md §4) on its own thread.
 *
 * Noise suppression on: the VOICE_COMMUNICATION source plus the platform's noise suppressor,
 * echo canceller and gain control (what calls use, and what removes the PC's sound played by this
 * phone from the mic). Off: the plain MIC source.
 *
 * Test tone (debug builds, for the emulator, which has no microphone here): a quiet 440 Hz sine at
 * the same pace instead of the microphone.
 */
class MicCapture(
    private val noiseSuppression: Boolean,
    private val testTone: Boolean,
    private val onFrame: (ByteArray, Float) -> Unit,   // PCM frame, peak 0…1
    private val onError: (String) -> Unit,
) {
    @Volatile private var running = false
    private var thread: Thread? = null
    @Volatile var lastFrameAt = 0L; private set       // elapsedRealtime of the last frame
    @Volatile var lastSoundAt = 0L; private set       // last frame that was not digital silence

    fun start() {
        running = true
        val now = SystemClock.elapsedRealtime()
        lastFrameAt = now
        lastSoundAt = now
        thread = Thread({ if (testTone) runTone() else runMic() }, "takomic-mic").apply { start() }
    }

    fun stop() {
        running = false
        thread?.let { if (it !== Thread.currentThread()) runCatching { it.join(500) } }
        thread = null
    }

    @SuppressLint("MissingPermission")   // checked by the caller before starting
    private fun runMic() {
        Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)
        val source = if (noiseSuppression) MediaRecorder.AudioSource.VOICE_COMMUNICATION else MediaRecorder.AudioSource.MIC
        val min = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        val rec = try {
            AudioRecord(source, RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT,
                maxOf(min, FRAME_BYTES * 8))
        } catch (t: Throwable) {
            onError("AudioRecord: $t"); return
        }
        if (rec.state != AudioRecord.STATE_INITIALIZED) {
            rec.release(); onError("AudioRecord not initialized"); return
        }
        val effects = mutableListOf<android.media.audiofx.AudioEffect>()
        if (noiseSuppression) {
            val sid = rec.audioSessionId
            if (NoiseSuppressor.isAvailable()) NoiseSuppressor.create(sid)?.let { it.enabled = true; effects += it }
            if (AcousticEchoCanceler.isAvailable()) AcousticEchoCanceler.create(sid)?.let { it.enabled = true; effects += it }
            if (AutomaticGainControl.isAvailable()) AutomaticGainControl.create(sid)?.let { it.enabled = true; effects += it }
        }
        Log.i(TakomicApp.TAG, "mic start: source=$source effects=${effects.map { it.javaClass.simpleName }}")
        try {
            rec.startRecording()
            if (rec.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
                onError("recording did not start"); return
            }
            val buf = ByteArray(FRAME_BYTES)
            while (running) {
                var got = 0
                while (got < FRAME_BYTES && running) {
                    val n = rec.read(buf, got, FRAME_BYTES - got)
                    if (n < 0) { onError("read $n"); return }
                    got += n
                }
                if (!running) break
                deliver(buf.copyOf())
            }
        } catch (t: Throwable) {
            onError("mic: $t")
        } finally {
            effects.forEach { runCatching { it.release() } }
            runCatching { rec.stop() }
            rec.release()
        }
    }

    private fun runTone() {
        Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)
        Log.i(TakomicApp.TAG, "test tone start (440 Hz, about -46 dBFS)")
        var n = 0L
        var next = SystemClock.elapsedRealtimeNanos()
        while (running) {
            val buf = ByteArray(FRAME_BYTES)
            for (i in 0 until SAMPLES) {
                val v = (TONE_AMPLITUDE * sin(2 * PI * 440.0 * (n + i) / RATE) * 32767).toInt()
                buf[2 * i] = (v and 0xFF).toByte()
                buf[2 * i + 1] = (v shr 8 and 0xFF).toByte()
            }
            n += SAMPLES
            deliver(buf)
            next += 20_000_000L
            val wait = (next - SystemClock.elapsedRealtimeNanos()) / 1_000_000L
            if (wait > 0) runCatching { Thread.sleep(wait) }
        }
    }

    private fun deliver(frame: ByteArray) {
        var peak = 0
        for (i in 0 until SAMPLES) {
            val s = (frame[2 * i].toInt() and 0xFF) or (frame[2 * i + 1].toInt() shl 8)
            val a = abs(s.toShort().toInt())
            if (a > peak) peak = a
        }
        val now = SystemClock.elapsedRealtime()
        lastFrameAt = now
        if (peak > 0) lastSoundAt = now
        onFrame(frame, peak / 32768f)
    }

    companion object {
        const val RATE = 48000
        const val SAMPLES = 960                 // 20 ms
        const val FRAME_BYTES = SAMPLES * 2     // 1920
        const val TONE_AMPLITUDE = 0.005        // quiet: the test host plays into the shared CABLE Input
    }
}

/**
 * "Hear the PC" (docs/protocol.md §4.1): plays 48 kHz stereo s16le frames from the PC. A small
 * jitter buffer waits for ~80 ms before playing and drops the oldest audio when more than
 * ~300 ms piles up, so the delay never grows.
 */
class SpeakerOutput {
    private val lock = Object()
    private val ring = ByteArray(CAPACITY)
    private var read = 0
    private var count = 0
    private var priming = true
    @Volatile private var running = false
    private var thread: Thread? = null
    private var track: AudioTrack? = null

    fun start(voiceCall: Boolean) {
        if (running) return
        running = true
        thread = Thread({ play(voiceCall) }, "takomic-speaker").apply { start() }
    }

    fun stop() {
        running = false
        synchronized(lock) { (lock as Object).notifyAll() }
        thread?.let { runCatching { it.join(500) } }
        thread = null
        reset()
    }

    fun reset() = synchronized(lock) { read = 0; count = 0; priming = true }

    /** One frame of interleaved little-endian Int16 stereo from the PC. */
    fun push(data: ByteArray) {
        val n = data.size / 4 * 4
        if (n == 0) return
        synchronized(lock) {
            for (i in 0 until n) {
                if (count == CAPACITY) { read = (read + 4) % CAPACITY; count -= 4 }
                ring[(read + count) % CAPACITY] = data[i]
                count++
            }
            if (count > MAX_FILL) {
                val drop = (count - TARGET) / 4 * 4
                read = (read + drop) % CAPACITY
                count -= drop
            }
            (lock as Object).notifyAll()
        }
    }

    private fun play(voiceCall: Boolean) {
        Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)
        val attrs = AudioAttributes.Builder()
            .setUsage(if (voiceCall) AudioAttributes.USAGE_VOICE_COMMUNICATION else AudioAttributes.USAGE_MEDIA)
            .setContentType(if (voiceCall) AudioAttributes.CONTENT_TYPE_SPEECH else AudioAttributes.CONTENT_TYPE_MUSIC)
            .build()
        val fmt = AudioFormat.Builder().setSampleRate(48000)
            .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO).setEncoding(AudioFormat.ENCODING_PCM_16BIT).build()
        val min = AudioTrack.getMinBufferSize(48000, AudioFormat.CHANNEL_OUT_STEREO, AudioFormat.ENCODING_PCM_16BIT)
        val t = try {
            AudioTrack.Builder().setAudioAttributes(attrs).setAudioFormat(fmt)
                .setBufferSizeInBytes(maxOf(min, FRAME * 4)).setTransferMode(AudioTrack.MODE_STREAM).build()
        } catch (e: Throwable) {
            Log.w(TakomicApp.TAG, "AudioTrack: $e"); running = false; return
        }
        track = t
        t.play()
        val out = ByteArray(FRAME)
        try {
            while (running) {
                synchronized(lock) {
                    if (priming && count < TARGET) {
                        (lock as Object).wait(20)
                        java.util.Arrays.fill(out, 0)
                    } else {
                        priming = false
                        var i = 0
                        while (i < FRAME && count > 0) {
                            out[i] = ring[read]; read = (read + 1) % CAPACITY; count--; i++
                        }
                        if (i < FRAME) {
                            java.util.Arrays.fill(out, i, FRAME, 0)
                            priming = true             // ran dry: wait for a cushion again
                        }
                    }
                }
                if (!running) break
                t.write(out, 0, FRAME)                 // blocks for about 20 ms
            }
        } catch (e: Throwable) {
            Log.w(TakomicApp.TAG, "speaker: $e")
        } finally {
            runCatching { t.stop() }
            t.release()
            track = null
        }
    }

    companion object {
        private const val BYTES_PER_MS = 48 * 4               // stereo s16
        private const val FRAME = 20 * BYTES_PER_MS           // 3840
        private const val CAPACITY = 1000 * BYTES_PER_MS      // 1 s
        private const val TARGET = 80 * BYTES_PER_MS
        private const val MAX_FILL = 300 * BYTES_PER_MS
    }
}
