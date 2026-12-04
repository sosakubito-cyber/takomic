package app.takomic.ui

import android.app.Activity
import android.graphics.Bitmap
import android.view.WindowManager
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.WarningAmber
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.takomic.InviteError
import app.takomic.R
import app.takomic.Streamer
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel
import kotlinx.coroutines.delay

private sealed interface Phase {
    data object Loading : Phase
    data class Ready(val qr: Bitmap, val uri: String, val expiresAt: Long) : Phase
    data class Failed(val error: InviteError) : Phase
}

/**
 * Shows a one-time pairing QR code on this (already paired) phone, so another phone can be added
 * without going to the PC (docs/protocol.md §3.3): valid for 5 minutes and for one phone only.
 */
@Composable
fun InviteScreen(hostId: String?, onClose: () -> Unit) {
    var phase by remember { mutableStateOf<Phase>(Phase.Loading) }
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    var attempt by remember { mutableStateOf(0) }
    val initialHost = remember { hostId }

    LaunchedEffect(attempt) {
        phase = Phase.Loading
        Streamer.requestInvite(
            done = { r ->
                r.onSuccess { (uri, expiresIn) ->
                    phase = Phase.Ready(qrBitmap(uri), uri, System.currentTimeMillis() + expiresIn * 1000L)
                }
            },
            fail = { phase = Phase.Failed(it) },
        )
    }
    LaunchedEffect(Unit) {
        while (true) { now = System.currentTimeMillis(); delay(1000) }
    }
    // A dim screen is hard for another camera to read: brighten while the code is shown.
    val activity = LocalContext.current as? Activity
    DisposableEffect(phase is Phase.Ready) {
        val w = activity?.window
        val saved = w?.attributes?.screenBrightness
        if (phase is Phase.Ready && w != null) {
            w.attributes = w.attributes.apply { screenBrightness = maxOf(0.85f, saved ?: -1f) }
            w.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
        onDispose {
            if (w != null && saved != null) {
                w.attributes = w.attributes.apply { screenBrightness = saved }
                w.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            }
        }
    }
    // Switching PCs elsewhere closes this screen.
    LaunchedEffect(hostId) {
        if (hostId != initialHost) onClose()
    }

    Box(Modifier.fillMaxSize().background(Tako.ink)) {
        Column(Modifier.fillMaxSize().systemBarsPadding().padding(24.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(18.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.invite_title), style = mincho(18.sp), modifier = Modifier.weight(1f))
                val close = stringResource(R.string.close)
                Box(Modifier.size(44.dp).glass(22.dp).clickable(onClick = onClose).semantics { contentDescription = close },
                    contentAlignment = Alignment.Center) { Icon(Icons.Rounded.Close, null, tint = Tako.kinari) }
            }
            when (val p = phase) {
                Phase.Loading -> {
                    Spacer(Modifier.weight(1f))
                    CircularProgressIndicator(color = Tako.kinari)
                    Text(stringResource(R.string.invite_loading), fontSize = 13.sp, color = Tako.kinari.copy(alpha = 0.75f))
                    Spacer(Modifier.weight(1f))
                }
                is Phase.Ready -> {
                    val left = maxOf(0L, (p.expiresAt - now + 999) / 1000).toInt()
                    Text(stringResource(R.string.invite_body), fontSize = 15.sp, color = Tako.kinari, textAlign = TextAlign.Center)
                    val label = stringResource(R.string.invite_qr_label)
                    Image(
                        p.qr.asImageBitmap(), label, filterQuality = FilterQuality.None,
                        modifier = Modifier.widthIn(max = 300.dp).fillMaxWidth().aspectRatio(1f)
                            .background(Color.White, RoundedCornerShape(18.dp)).padding(14.dp)
                            .alpha(if (left > 0) 1f else 0.15f),
                    )
                    Text(
                        if (left > 0) stringResource(R.string.invite_valid, left / 60, left % 60) else stringResource(R.string.invite_expired),
                        fontSize = 13.sp, color = Tako.kinari.copy(alpha = 0.75f),
                    )
                    Text(stringResource(R.string.invite_wifi), fontSize = 13.sp, color = Tako.kinari.copy(alpha = 0.6f), textAlign = TextAlign.Center)
                    Spacer(Modifier.weight(1f))
                    PrimaryButton(stringResource(R.string.invite_new), null) { attempt++ }
                }
                is Phase.Failed -> {
                    Spacer(Modifier.weight(1f))
                    Icon(Icons.Rounded.WarningAmber, null, tint = Tako.kin, modifier = Modifier.size(44.dp))
                    Text(stringResource(when (p.error) {
                        InviteError.UNPAIRED -> R.string.invite_err_unpaired
                        InviteError.OLD_HOST -> R.string.invite_err_old
                        InviteError.UNREACHABLE -> R.string.invite_err_unreachable
                    }), fontSize = 15.sp, color = Tako.kinari, textAlign = TextAlign.Center)
                    Spacer(Modifier.weight(1f))
                    PrimaryButton(stringResource(R.string.invite_retry), null) { attempt++ }
                }
            }
        }
    }
}

fun qrBitmap(text: String): Bitmap {
    val m = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, 0, 0,
        mapOf(EncodeHintType.ERROR_CORRECTION to ErrorCorrectionLevel.M, EncodeHintType.MARGIN to 1))
    val bmp = Bitmap.createBitmap(m.width, m.height, Bitmap.Config.ARGB_8888)
    for (y in 0 until m.height) for (x in 0 until m.width) {
        bmp.setPixel(x, y, if (m[x, y]) android.graphics.Color.BLACK else android.graphics.Color.WHITE)
    }
    return bmp
}
