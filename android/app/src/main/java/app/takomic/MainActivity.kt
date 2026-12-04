package app.takomic

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.util.Log
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.SystemBarStyle
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.takomic.ui.InviteScreen
import app.takomic.ui.MainScreen
import app.takomic.ui.ScannerScreen
import app.takomic.ui.TakomicTheme

class MainActivity : ComponentActivity() {
    private enum class Screen { MAIN, SCANNER, INVITE }

    private var screen by mutableStateOf(Screen.MAIN)
    private var cameraAllowed by mutableStateOf(false)

    private val micPermission = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { r ->
        Streamer.micPermissionResult(r[Manifest.permission.RECORD_AUDIO] == true)
    }
    private val cameraPermission = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        cameraAllowed = granted
        screen = Screen.SCANNER
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // The screen is always dark indigo, so the system bar icons must be light in every theme.
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
        )
        Streamer.micPermissionRequester = ::askMicPermission
        setContent {
            TakomicTheme {
                val s by Streamer.state.collectAsStateWithLifecycle()
                when (screen) {
                    Screen.MAIN -> MainScreen(
                        s,
                        onToggleMic = { if (s.isOn) Streamer.stop() else Streamer.start() },
                        onScan = ::openScanner,
                        onInvite = { screen = Screen.INVITE },
                    )
                    Screen.SCANNER -> {
                        BackHandler { screen = Screen.MAIN }
                        ScannerScreen(cameraAllowed, onCode = { screen = Screen.MAIN; Streamer.pair(it) },
                            onClose = { screen = Screen.MAIN })
                    }
                    Screen.INVITE -> {
                        BackHandler { screen = Screen.MAIN }
                        InviteScreen(s.pairedHost?.hostId, onClose = { screen = Screen.MAIN })
                    }
                }
            }
        }
        val handled = handleIntent(intent)
        if (savedInstanceState == null && !handled) Streamer.onAppOpened(Streamer.hasMicPermission())
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleIntent(intent)
    }

    override fun onDestroy() {
        if (Streamer.micPermissionRequester == ::askMicPermission) Streamer.micPermissionRequester = null
        super.onDestroy()
    }

    private fun askMicPermission() {
        val perms = mutableListOf(Manifest.permission.RECORD_AUDIO)
        if (Build.VERSION.SDK_INT >= 33) perms += Manifest.permission.POST_NOTIFICATIONS
        micPermission.launch(perms.toTypedArray())
    }

    private fun openScanner() {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
            cameraAllowed = true
            screen = Screen.SCANNER
        } else {
            cameraPermission.launch(Manifest.permission.CAMERA)
        }
    }

    /** `takomic://pair?...` from the camera app, a browser or `adb shell am start -d`. */
    private fun handleIntent(intent: Intent?): Boolean {
        val data = intent?.data
        if (intent?.action == Intent.ACTION_VIEW && data?.scheme == "takomic") {
            screen = Screen.MAIN
            Streamer.pair(data.toString())
            intent.data = null
            return true
        }
        if (BuildConfig.DEBUG) {
            // Emulator tests:  adb shell am start -n <package>/app.takomic.MainActivity --es takomic_action start
            val action = intent?.getStringExtra("takomic_action") ?: return false
            intent.removeExtra("takomic_action")
            Log.d(TakomicApp.TAG, "debug action: $action")
            when {
                action == "start" -> Streamer.start()
                action == "stop" -> Streamer.stop()
                action == "listen_on" -> Streamer.setListen(true)
                action == "listen_off" -> Streamer.setListen(false)
                action == "tone_on" -> Streamer.setTestTone(true)
                action == "tone_off" -> Streamer.setTestTone(false)
                action == "invite" -> screen = Screen.INVITE
                action == "main" -> screen = Screen.MAIN
                action.startsWith("switch:") -> Streamer.switchTo(action.removePrefix("switch:"))
                action == "list" -> Streamer.state.value.knownHosts.forEach {
                    Log.d(TakomicApp.TAG, "known PC ${it.hostId} ${it.hostName} ${it.hosts} active=${it.hostId == Streamer.state.value.pairedHost?.hostId}")
                }
            }
            return true
        }
        return false
    }
}
