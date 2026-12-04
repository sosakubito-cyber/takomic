package app.takomic

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioManager
import android.media.AudioRecordingConfiguration
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.util.Log
import androidx.annotation.StringRes
import androidx.core.content.ContextCompat
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.toByteString
import org.json.JSONObject
import kotlin.math.min
import kotlin.math.pow

/** A status line: a string resource and an optional PC name for its %1$s. */
data class Status(@StringRes val res: Int, val arg: String? = null)

data class UiState(
    val isOn: Boolean = false,                 // the microphone switch (the takoyaki)
    val status: Status = Status(R.string.st_idle),
    val isError: Boolean = false,
    val linkReady: Boolean = false,            // the PC accepted the stream
    val rttMs: Int? = null,
    val bufferMs: Int? = null,
    val level: Float = 0f,
    val pairedHost: PairedHost? = null,
    val knownHosts: List<PairedHost> = emptyList(),
    val pairingInProgress: Boolean = false,
    val voiceProcessing: Boolean = true,
    val autoStart: Boolean = true,
    val listen: Boolean = false,               // "Hear the PC"
    val listening: Boolean = false,            // the PC is sending its sound
    @StringRes val listenProblem: Int? = null,
    val testTone: Boolean = false,             // debug builds: a tone instead of the microphone
)

enum class InviteError { UNPAIRED, OLD_HOST, UNREACHABLE }

/**
 * Streams the microphone as 48 kHz mono s16le to the paired Windows host (docs/protocol.md) over
 * a certificate-pinned TLS 1.3 WebSocket, plays the PC's sound when asked, and keeps reconnecting.
 * A port of the iOS MicStreamer. All state lives on the main thread; the microphone and the
 * WebSocket call in from their own threads and post here.
 */
object Streamer {
    private lateinit var app: Context
    private lateinit var store: PairingStore
    private lateinit var discovery: Discovery
    private val main = Handler(Looper.getMainLooper())
    private val prefs by lazy { app.getSharedPreferences("settings", Context.MODE_PRIVATE) }

    private val _state = MutableStateFlow(UiState())
    val state: StateFlow<UiState> = _state
    private val s get() = _state.value

    /** The connection and audio run while the mic or the speaker is on. */
    val active get() = s.isOn || s.listen

    // network
    private var secret: String? = null
    private var pinMismatch = false
    private var hostBusy = false
    private var task: WebSocket? = null
    private var ready = false
    @Volatile private var sendSocket: WebSocket? = null
    private var hostIndex = 0
    private var failuresThisRound = 0
    private var reconnectAttempt = 0
    private var discovering = false
    private var lastPongAt = 0L
    private var readyAt = 0L
    private var sendStalls = 0
    private var droppedFrames = 0L

    // audio
    private var mic: MicCapture? = null
    private val speaker = SpeakerOutput()
    @Volatile private var speakerOn = false
    private var lastRebuild = 0L
    private var lastZeroRecovery = 0L
    private var micFailed = false
    private var micSilencedByOther = false
    @Volatile private var lastLevelPost = 0L

    fun init(context: Context) {
        app = context.applicationContext
        store = PairingStore(app)
        discovery = Discovery(app)
        val loaded = store.load()
        secret = loaded?.second
        _state.value = UiState(
            pairedHost = loaded?.first,
            knownHosts = store.all(),
            voiceProcessing = prefs.getBoolean("voiceProcessing", true),
            autoStart = prefs.getBoolean("autoStart", true),
            listen = prefs.getBoolean("listen", false),
            testTone = BuildConfig.DEBUG && prefs.getBoolean("testTone", false),
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val am = app.getSystemService(Context.AUDIO_SERVICE) as AudioManager
            am.registerAudioRecordingCallback(recordingCallback, main)
        }
    }

    /** Called by the activity when the app is opened (like the iOS app's launch). */
    fun onAppOpened(micPermission: Boolean) {
        if (s.pairedHost == null || active) return
        if (s.autoStart && micPermission) start() else if (s.listen) listenChanged()
    }

    // region settings

    fun setVoiceProcessing(on: Boolean) {
        if (s.isOn) return
        prefs.edit().putBoolean("voiceProcessing", on).apply()
        _state.update { it.copy(voiceProcessing = on) }
    }

    fun setAutoStart(on: Boolean) {
        prefs.edit().putBoolean("autoStart", on).apply()
        _state.update { it.copy(autoStart = on) }
    }

    fun setTestTone(on: Boolean) {
        if (!BuildConfig.DEBUG) return
        prefs.edit().putBoolean("testTone", on).apply()
        _state.update { it.copy(testTone = on) }
        if (s.isOn) rebuildAudio()
    }

    fun setListen(on: Boolean) {
        if (on == s.listen) return
        prefs.edit().putBoolean("listen", on).apply()
        _state.update { it.copy(listen = on) }
        listenChanged()
    }

    // endregion
    // region pairing

    /** Pairs with the host described by a scanned `takomic://pair` URL. */
    fun pair(text: String) {
        val offer = PairingOffer.parse(text)
        if (offer == null) {
            setStatus(Status(R.string.st_not_takomic_qr), error = true)
            return
        }
        _state.update { it.copy(isOn = false) }
        teardown()
        _state.update { it.copy(pairingInProgress = true) }
        pinMismatch = false
        setStatus(Status(R.string.st_pairing, offer.hostName))
        Log.i(TakomicApp.TAG, "pairing with ${offer.hostName} (${offer.hosts.size} address(es), port ${offer.port})")
        tryPair(offer, 0, 0)
    }

    /** Tries every address in the QR code, and the whole list a few times. */
    private fun tryPair(offer: PairingOffer, index: Int, round: Int) {
        if (index >= offer.hosts.size) {
            if (round < 2 && !pinMismatch) {
                main.postDelayed({ if (s.pairingInProgress) tryPair(offer, 0, round + 1) }, 2500)
                return
            }
            _state.update { it.copy(pairingInProgress = false) }
            setStatus(Status(if (pinMismatch) R.string.st_pin_mismatch else R.string.st_pair_unreachable), error = true)
            Log.i(TakomicApp.TAG, "pairing failed (pin mismatch: $pinMismatch)")
            return
        }
        val ip = offer.hosts[index]
        val pairMsg = JSONObject().put("type", "pair").put("v", 1).put("token", offer.token)
            .put("deviceId", store.deviceId).put("deviceName", deviceName())
        oneShot(ip, offer.port, "/v1/pair", offer.fingerprint, pairMsg.toString()) { reply, _ ->
            when {
                reply?.optString("type") == "paired" && reply.has("secret") -> {
                    val hosts = offer.hosts.toMutableList().also { java.util.Collections.swap(it, 0, index) }
                    val host = PairedHost(offer.hostId, reply.optString("hostName", offer.hostName).ifEmpty { offer.hostName },
                        hosts, offer.port, offer.fingerprint)
                    val sec = reply.getString("secret")
                    store.save(host, sec)
                    secret = sec
                    _state.update { it.copy(pairedHost = host, knownHosts = store.all(), pairingInProgress = false) }
                    setStatus(Status(R.string.st_paired, host.hostName))
                    Log.i(TakomicApp.TAG, "paired with ${host.hostName} via $ip")
                    start()
                }
                reply?.optString("code") == "bad_token" -> {
                    _state.update { it.copy(pairingInProgress = false) }
                    setStatus(Status(R.string.st_bad_token), error = true)
                }
                else -> tryPair(offer, index + 1, round)
            }
        }
    }

    /**
     * Opens a pinned WebSocket, sends one message, waits for one text reply and closes. The
     * callback runs on the main thread with the reply (or null) and the HTTP status of a refused
     * upgrade (404 from a PC older than Takomic 0.2.5 on /v1/invite).
     */
    private fun oneShot(ip: String, port: Int, path: String, fingerprint: String, message: String,
                        done: (JSONObject?, Int?) -> Unit) {
        var finished = false
        fun finish(reply: JSONObject?, code: Int?) = main.post {
            if (finished) return@post
            finished = true
            done(reply, code)
        }
        val client = Net.pinnedClient(fingerprint) { pinMismatch = true }
        val req = Request.Builder().url("https://$ip:$port$path").build()
        val ws = client.newWebSocket(req, object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                webSocket.send(message)
            }
            override fun onMessage(webSocket: WebSocket, text: String) {
                webSocket.close(1000, null)
                finish(parse(text), null)
            }
            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                webSocket.close(1000, null)
                finish(null, null)
            }
            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                Log.i(TakomicApp.TAG, "$path at $ip failed: ${t.javaClass.simpleName} ${t.message ?: ""} http=${response?.code}")
                finish(null, response?.code)
            }
        })
        main.postDelayed({
            if (!finished) { ws.cancel(); finish(null, null) }
        }, 8000)
    }

    // endregion
    // region inviting another phone

    /** Asks the paired PC for a one-time `takomic://pair` URL another phone can scan (§3.3). */
    fun requestInvite(done: (Result<Pair<String, Int>>) -> Unit, fail: (InviteError) -> Unit) {
        val host = s.pairedHost
        val sec = secret
        if (host == null || sec == null || host.hosts.isEmpty()) { fail(InviteError.UNPAIRED); return }
        tryInvite(host, sec, 0, false, done, fail)
    }

    private fun tryInvite(host: PairedHost, sec: String, index: Int, sawOld: Boolean,
                          done: (Result<Pair<String, Int>>) -> Unit, fail: (InviteError) -> Unit) {
        if (index >= host.hosts.size) { fail(if (sawOld) InviteError.OLD_HOST else InviteError.UNREACHABLE); return }
        val msg = JSONObject().put("type", "invite").put("v", 1).put("deviceId", store.deviceId).put("secret", sec)
        oneShot(host.hosts[index], host.port, "/v1/invite", host.fingerprint, msg.toString()) { reply, code ->
            val uri = reply?.optString("uri")
            when {
                reply?.optString("type") == "invite" && !uri.isNullOrEmpty() -> {
                    // Debug builds only: lets an emulator test pair a second phone with this code.
                    if (BuildConfig.DEBUG) Log.d(TakomicApp.TAG, "invite uri: $uri")
                    done(Result.success(uri to reply.optInt("expiresIn", 300)))
                }
                reply?.optString("code") == "unpaired" -> fail(InviteError.UNPAIRED)
                else -> tryInvite(host, sec, index + 1, sawOld || code == 404, done, fail)
            }
        }
    }

    // endregion
    // region several PCs

    /** Forgets the active PC. If other PCs are remembered, switches to the next one (mic off). */
    fun unpair() {
        val current = s.pairedHost ?: return
        _state.update { it.copy(isOn = false) }
        teardown()
        store.remove(current.hostId)
        val next = store.load()
        secret = next?.second
        _state.update { it.copy(pairedHost = next?.first, knownHosts = store.all()) }
        setStatus(if (next != null) Status(R.string.st_removed_named, current.hostName) else Status(R.string.st_unpaired_all))
    }

    /** Forgets a PC that is not the active one. */
    fun forget(hostId: String) {
        if (hostId == s.pairedHost?.hostId) { unpair(); return }
        store.remove(hostId)
        _state.update { it.copy(knownHosts = store.all()) }
    }

    /** Connects to another remembered PC. The mic and "Hear the PC" stay as they were. */
    fun switchTo(hostId: String) {
        if (hostId == s.pairedHost?.hostId) return
        val host = store.all().firstOrNull { it.hostId == hostId } ?: return
        val sec = store.secret(hostId) ?: return
        val wasOn = s.isOn
        _state.update { it.copy(isOn = false) }
        teardown()
        store.setActive(hostId)
        secret = sec
        pinMismatch = false
        hostBusy = false
        reconnectAttempt = 0
        _state.update { it.copy(pairedHost = host) }
        setStatus(Status(R.string.st_switched, host.hostName))
        Log.i(TakomicApp.TAG, "switched to ${host.hostName}")
        if (wasOn) start() else if (s.listen) listenChanged()
    }

    // endregion
    // region controls

    fun hasMicPermission() =
        ContextCompat.checkSelfPermission(app, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    /** Set by the visible activity: asks the user for the microphone permission. */
    var micPermissionRequester: (() -> Unit)? = null

    fun micPermissionResult(granted: Boolean) {
        if (granted) start() else setStatus(Status(R.string.st_mic_denied), error = true)
    }

    /** Mic on (the takoyaki). Asks for the microphone permission first if needed. */
    fun start() {
        if (s.isOn || s.pairedHost == null) return
        if (!s.testTone && !hasMicPermission()) {
            val ask = micPermissionRequester
            if (ask != null) ask() else setStatus(Status(R.string.st_mic_denied), error = true)
            return
        }
        _state.update { it.copy(isOn = true) }
        StreamService.sync(app)
        rebuildAudio()
        ensureConnected()
    }

    /** Mic off. The speaker (if on) keeps playing the PC's sound. */
    fun stop() {
        _state.update { it.copy(isOn = false, level = 0f) }
        if (s.listen) {
            rebuildAudio()
            updateStatus()
            StreamService.sync(app)
        } else {
            teardown()
        }
    }

    /** Everything off (the notification's Stop button). */
    fun stopAll() {
        if (s.listen) {
            prefs.edit().putBoolean("listen", false).apply()
            _state.update { it.copy(listen = false) }
        }
        _state.update { it.copy(isOn = false) }
        teardown()
    }

    /** Everything off: audio, connection, discovery. */
    private fun teardown() {
        main.removeCallbacks(watchdog)
        main.removeCallbacks(audioRetry)
        stopAudio()
        disconnect()
        discovery.stop()
        discovering = false
        _state.update { it.copy(level = 0f, listening = false) }
        setStatus(Status(R.string.st_stopped))
        StreamService.sync(app)
    }

    private fun ensureConnected() {
        if (!active || task != null || discovering) return
        hostIndex = 0
        failuresThisRound = 0
        connect()
    }

    private fun listenChanged() {
        if (s.pairedHost == null) return
        _state.update { it.copy(listenProblem = null) }
        if (s.listen) {
            speaker.reset()
            rebuildAudio()
            StreamService.sync(app)
            val t = task
            if (t != null && ready) t.send("""{"type":"listen","on":true}""") else ensureConnected()
        } else {
            _state.update { it.copy(listening = false) }
            val t = task
            if (t != null && ready) t.send("""{"type":"listen","on":false}""")
            if (s.isOn) {
                rebuildAudio()
                updateStatus()
                StreamService.sync(app)
            } else {
                teardown()
            }
        }
    }

    // endregion
    // region audio

    /** Fresh capture and playback for the current switches. */
    private fun rebuildAudio() {
        lastRebuild = SystemClock.elapsedRealtime()
        stopAudio()
        startAudio()
        main.removeCallbacks(watchdog)
        main.postDelayed(watchdog, 1000)
    }

    private fun startAudio() {
        if (!active) return
        micFailed = false
        micSilencedByOther = false
        if (s.isOn) {
            val m = MicCapture(s.voiceProcessing, s.testTone, ::onMicFrame) { why ->
                Log.w(TakomicApp.TAG, "microphone: $why")
                main.post { if (mic != null && s.isOn) micFailure() }
            }
            mic = m
            m.start()
        }
        if (s.listen) {
            // While the mic runs with noise suppression, play as a call so the platform's echo
            // canceller can remove the PC's sound from the microphone.
            speaker.start(voiceCall = s.isOn && s.voiceProcessing)
            speakerOn = true
        }
        updateStatus()
    }

    private fun stopAudio() {
        mic?.stop()
        mic = null
        if (speakerOn) { speaker.stop(); speakerOn = false }
    }

    private fun micFailure() {
        micFailed = true
        mic?.stop()
        mic = null
        updateStatus()
        main.removeCallbacks(audioRetry)
        main.postDelayed(audioRetry, 2000)
    }

    private val audioRetry = Runnable {
        if (active && s.isOn && micFailed) rebuildAudio()
    }

    /** "Sending" must mean audio is really leaving the phone: check once a second. */
    private val watchdog: Runnable = object : Runnable {
        override fun run() {
            if (!active) return
            main.postDelayed(this, 1000)
            val m = mic ?: return
            if (!s.isOn || micFailed) return
            val now = SystemClock.elapsedRealtime()
            if (now - lastRebuild < 3000) return
            if (now - m.lastFrameAt > 2000) {
                Log.i(TakomicApp.TAG, "restarting audio: no microphone frames for 2 s")
                rebuildAudio()
            } else if (now - m.lastSoundAt > 10_000 && now - lastZeroRecovery > 30_000 && !micSilencedByOther) {
                lastZeroRecovery = now
                Log.i(TakomicApp.TAG, "restarting audio: microphone delivers digital silence")
                rebuildAudio()
            }
        }
    }

    /** Called on the microphone thread for every 20 ms frame. */
    private fun onMicFrame(frame: ByteArray, peak: Float) {
        val ws = sendSocket
        if (ws != null) {
            // Network stalled: drop instead of piling up latency (about 0.5 s queued).
            if (ws.queueSize() > 25L * MicCapture.FRAME_BYTES) droppedFrames++
            else ws.send(frame.toByteString())
        }
        val now = SystemClock.elapsedRealtime()
        if (now - lastLevelPost > 66) {
            lastLevelPost = now
            main.post { if (s.isOn) _state.update { it.copy(level = peak) } }
        }
    }

    /** Android 10+ silences our recording while another app (a call) takes the microphone. */
    private val recordingCallback = object : AudioManager.AudioRecordingCallback() {
        override fun onRecordingConfigChanged(configs: MutableList<AudioRecordingConfiguration>) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || mic == null) return
            val ours = configs.filter { it.clientAudioSource == micSource() }
            val silenced = ours.isNotEmpty() && ours.all { it.isClientSilenced }
            if (silenced != micSilencedByOther) {
                micSilencedByOther = silenced
                Log.i(TakomicApp.TAG, "microphone silenced by another app: $silenced")
                updateStatus()
            }
        }
    }

    private fun micSource() =
        if (s.voiceProcessing) android.media.MediaRecorder.AudioSource.VOICE_COMMUNICATION
        else android.media.MediaRecorder.AudioSource.MIC

    // endregion
    // region WebSocket

    private fun connect() {
        val host = s.pairedHost ?: return
        val sec = secret ?: return
        if (!active) return
        if (host.hosts.isEmpty()) { rediscover(); return }
        val ip = host.hosts[hostIndex % host.hosts.size]
        val client = Net.pinnedClient(host.fingerprint) { pinMismatch = true }
        val req = Request.Builder().url("https://$ip:${host.port}/v1/stream").build()
        ready = false
        val hello = JSONObject().put("type", "hello").put("v", 1).put("deviceId", store.deviceId)
            .put("secret", sec).put("sampleRate", 48000).put("format", "s16le").put("channels", 1)
            .put("listen", s.listen)
        Log.i(TakomicApp.TAG, "connecting to ${host.hostName} at $ip:${host.port}")
        val ws = client.newWebSocket(req, StreamListener())
        task = ws
        ws.send(hello.toString())
        if (reconnectAttempt == 0) setStatus(Status(R.string.st_connecting_named, host.hostName))
    }

    private class StreamListener : WebSocketListener() {
        override fun onMessage(webSocket: WebSocket, text: String) {
            main.post { if (webSocket === task) handleMessage(text, webSocket) }
        }

        override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
            if (speakerOn && s.listen) speaker.push(bytes.toByteArray())   // the PC's sound
        }

        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
            webSocket.close(1000, null)
            main.post { connectionLost(webSocket, "closed by PC ($code)") }
        }

        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
            main.post { connectionLost(webSocket, "${t.javaClass.simpleName} ${t.message ?: ""}") }
        }
    }

    private fun handleMessage(text: String, ws: WebSocket) {
        val obj = parse(text) ?: return
        when (obj.optString("type")) {
            "ready" -> {
                ready = true
                hostBusy = false
                reconnectAttempt = 0
                failuresThisRound = 0
                promoteCurrentHost()
                readyAt = SystemClock.elapsedRealtime()
                lastPongAt = readyAt
                sendStalls = 0
                sendSocket = ws
                _state.update { it.copy(linkReady = true) }
                Log.i(TakomicApp.TAG, "ready: the PC accepted the stream")
                main.removeCallbacks(pinger)
                main.postDelayed(pinger, 2000)
                updateStatus()
            }
            "pong" -> {
                lastPongAt = SystemClock.elapsedRealtime()
                val sent = obj.optDouble("t", Double.NaN)
                if (!sent.isNaN()) {
                    val rtt = (System.currentTimeMillis() - sent).toInt()
                    _state.update { it.copy(rttMs = rtt, bufferMs = obj.optDouble("buffer_ms", 0.0).toInt()) }
                }
                if (obj.has("rx_ms")) checkDelivery(obj.optDouble("rx_ms"))
            }
            "listening" -> {
                _state.update { it.copy(listening = obj.optBoolean("on"), listenProblem = null) }
                updateStatus()
            }
            "listen_error" -> {
                val p = if (obj.optString("code") == "default_is_cable") R.string.listen_cable else R.string.listen_failed
                _state.update { it.copy(listening = false, listenProblem = p) }
                updateStatus()
            }
            "error" -> when (obj.optString("code")) {
                "unpaired" -> {
                    task = null
                    ws.cancel()
                    val name = s.pairedHost?.hostName ?: "PC"
                    unpair()
                    setStatus(Status(R.string.st_unpaired_by_pc, name), error = true)
                }
                "busy" -> {
                    hostBusy = true
                    setStatus(Status(R.string.st_busy), error = true)
                }
            }
        }
    }

    /** The PC reports how long ago its last audio frame arrived. Pings without audio: reconnect. */
    private fun checkDelivery(rxMs: Double) {
        val now = SystemClock.elapsedRealtime()
        val m = mic
        val settled = now - readyAt > 4000 && now - lastRebuild > 4000
        val micFine = m != null && now - m.lastFrameAt < 1000
        if (!s.isOn || !settled || !micFine) { sendStalls = 0; return }
        sendStalls = if (rxMs < 0 || rxMs > 3000) sendStalls + 1 else 0
        if (sendStalls < 2) return
        sendStalls = 0
        Log.i(TakomicApp.TAG, "PC gets pings but no audio (rx_ms $rxMs); reconnecting")
        disconnect()
        ensureConnected()
    }

    private val pinger: Runnable = object : Runnable {
        override fun run() {
            val t = task ?: return
            if (!ready) return
            val now = SystemClock.elapsedRealtime()
            if (now - lastPongAt > 7000) {
                // No answer for a while (the PC went away without closing): start over.
                Log.i(TakomicApp.TAG, "no pong for ${now - lastPongAt} ms; reconnecting")
                t.cancel()
                connectionLost(t, "pong timeout")
                return
            }
            t.send("""{"type":"ping","t":${System.currentTimeMillis()}}""")
            main.postDelayed(this, 2000)
        }
    }

    /** Moves the address that just worked to the front of the stored list. */
    private fun promoteCurrentHost() {
        val host = s.pairedHost ?: return
        if (host.hosts.isEmpty()) return
        val i = hostIndex % host.hosts.size
        if (i != 0) {
            val list = host.hosts.toMutableList()
            val ip = list.removeAt(i)
            list.add(0, ip)
            hostIndex = 0
            val h = host.copy(hosts = list)
            store.save(h)
            _state.update { it.copy(pairedHost = h, knownHosts = store.all()) }
        }
    }

    private fun connectionLost(ws: WebSocket, why: String) {
        if (ws !== task) return
        val wasReady = ready
        Log.i(TakomicApp.TAG, "connection lost (ready=$wasReady): $why")
        ready = false
        sendSocket = null
        main.removeCallbacks(pinger)
        task = null
        speaker.reset()
        _state.update { it.copy(linkReady = false, rttMs = null, bufferMs = null, listening = false) }
        val host = s.pairedHost ?: return
        if (!active) return
        if (hostBusy) {
            // The PC is reachable but another phone is sending: wait and try the same address.
            hostBusy = false
            main.postDelayed({ if (active && task == null && !discovering) connect() }, 4000)
            return
        }
        if (!wasReady) {
            // Try the next stored address; after a full round, look the PC up again via DNS-SD.
            hostIndex++
            failuresThisRound++
            if (failuresThisRound >= maxOf(1, host.hosts.size)) {
                failuresThisRound = 0
                rediscover()
                return
            }
            connect()
            return
        }
        scheduleReconnect()
    }

    private fun scheduleReconnect() {
        val delay = min(5.0, 0.5 * 2.0.pow(reconnectAttempt.toDouble()))
        reconnectAttempt++
        setStatus(Status(R.string.st_reconnecting), error = true)
        main.postDelayed({ if (active && task == null && !discovering) connect() }, (delay * 1000).toLong())
    }

    private fun rediscover() {
        val host = s.pairedHost ?: return
        if (discovering) return
        discovering = true
        setStatus(Status(R.string.st_looking_for, host.hostName), error = true)
        discovery.find(host.hostId) { ips ->
            discovering = false
            val h = s.pairedHost
            if (!active || h == null || h.hostId != host.hostId) return@find
            val new = ips.filter { it !in h.hosts }
            if (new.isNotEmpty()) {
                val updated = h.copy(hosts = (new + h.hosts).take(8))
                store.save(updated)
                _state.update { it.copy(pairedHost = updated, knownHosts = store.all()) }
                Log.i(TakomicApp.TAG, "discovery: new address(es) for ${h.hostName}: $new")
            }
            hostIndex = 0
            scheduleReconnect()
        }
    }

    private fun disconnect() {
        main.removeCallbacks(pinger)
        val t = task
        task = null
        ready = false
        sendSocket = null
        _state.update { it.copy(linkReady = false, rttMs = null, bufferMs = null) }
        t?.close(1000, null)
    }

    // endregion
    // region status

    private fun updateStatus() {
        if (!active) return
        when {
            s.isOn && micFailed -> setStatus(Status(R.string.st_mic_cant_start), error = true)
            s.isOn && micSilencedByOther -> setStatus(Status(R.string.st_mic_in_use), error = true)
            hostBusy -> setStatus(Status(R.string.st_busy), error = true)
            ready -> setStatus(Status(if (s.isOn) R.string.st_sending else R.string.st_playing_pc))
            else -> setStatus(Status(R.string.st_connecting))
        }
    }

    private fun setStatus(st: Status, error: Boolean = false) {
        _state.update { it.copy(status = st, isError = error) }
        StreamService.refresh(app)
    }

    // endregion

    private fun deviceName(): String =
        Settings.Global.getString(app.contentResolver, Settings.Global.DEVICE_NAME)?.takeIf { it.isNotBlank() }
            ?: "${Build.MANUFACTURER} ${Build.MODEL}"

    private fun parse(s: String): JSONObject? = runCatching { JSONObject(s) }.getOrNull()
}
