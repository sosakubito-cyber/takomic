package app.takomic

import android.app.Application
import android.os.Build
import android.util.Log
import java.security.Security

class TakomicApp : Application() {
    override fun onCreate() {
        super.onCreate()
        // The PC accepts TLS 1.3 only. Android 10+ has it built in; Android 8 and 9 get it from
        // the bundled Conscrypt provider.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            try {
                Security.insertProviderAt(org.conscrypt.Conscrypt.newProvider(), 1)
            } catch (t: Throwable) {
                Log.w(TAG, "Conscrypt unavailable: $t")
            }
        }
        Streamer.init(this)
    }

    companion object {
        const val TAG = "Takomic"
    }
}
