package app.takomic.ui

import android.util.Log
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import app.takomic.R
import app.takomic.TakomicApp
import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.MultiFormatReader
import com.google.zxing.NotFoundException
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.common.HybridBinarizer
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/** Full-screen camera that reads the PC's (or another phone's) pairing QR code. */
@Composable
fun ScannerScreen(cameraAllowed: Boolean, onCode: (String) -> Unit, onClose: () -> Unit) {
    val code by rememberUpdatedState(onCode)
    Box(Modifier.fillMaxSize()) {
        Backdrop(glow = 0f)
        if (cameraAllowed) {
            CameraPreview { code(it) }
            Box(Modifier.align(Alignment.Center).size(250.dp).border(3.dp, Tako.kin.copy(alpha = 0.85f), RoundedCornerShape(24.dp)))
        }
        Column(Modifier.fillMaxSize().systemBarsPadding().padding(16.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.scan_title), style = mincho(18.sp), modifier = Modifier.weight(1f))
                val close = stringResource(R.string.close)
                Box(Modifier.size(44.dp).glass(22.dp).clickable(onClick = onClose).semantics { contentDescription = close },
                    contentAlignment = Alignment.Center) { Icon(Icons.Rounded.Close, null, tint = Tako.kinari) }
            }
            Spacer(Modifier.weight(1f))
            Text(
                stringResource(if (cameraAllowed) R.string.scan_hint else R.string.scan_no_camera),
                fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = Tako.kinari, textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth().glass(16.dp).padding(horizontal = 16.dp, vertical = 10.dp),
            )
            Spacer(Modifier.height(32.dp))
        }
    }
}

@Composable
private fun CameraPreview(onCode: (String) -> Unit) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    val executor = remember { Executors.newSingleThreadExecutor() }
    val done = remember { AtomicBoolean(false) }
    val reader = remember {
        MultiFormatReader().apply {
            setHints(mapOf(DecodeHintType.POSSIBLE_FORMATS to listOf(BarcodeFormat.QR_CODE), DecodeHintType.TRY_HARDER to true))
        }
    }
    val previewView = remember { PreviewView(context).apply { scaleType = PreviewView.ScaleType.FILL_CENTER } }
    AndroidView({ previewView }, Modifier.fillMaxSize())
    DisposableEffect(owner) {
        val future = ProcessCameraProvider.getInstance(context)
        future.addListener({
            val provider = runCatching { future.get() }.getOrNull() ?: return@addListener
            val preview = Preview.Builder().build().also { it.surfaceProvider = previewView.surfaceProvider }
            val analysis = ImageAnalysis.Builder()
                .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST).build()
            analysis.setAnalyzer(executor) { img ->
                val text = decode(reader, img)
                img.close()
                if (text != null && text.startsWith("takomic:", ignoreCase = true) && done.compareAndSet(false, true)) {
                    ContextCompat.getMainExecutor(context).execute { onCode(text) }
                }
            }
            try {
                provider.unbindAll()
                provider.bindToLifecycle(owner, CameraSelector.DEFAULT_BACK_CAMERA, preview, analysis)
            } catch (e: Exception) {
                Log.w(TakomicApp.TAG, "camera: $e")
            }
        }, ContextCompat.getMainExecutor(context))
        onDispose {
            runCatching { future.get().unbindAll() }
            executor.shutdown()
        }
    }
}

/** Decodes a QR code from the luminance (Y) plane of a camera frame. */
private fun decode(reader: MultiFormatReader, img: ImageProxy): String? {
    val plane = img.planes.firstOrNull() ?: return null
    val buf = plane.buffer
    val rowStride = plane.rowStride
    val w = img.width
    val h = img.height
    val data = ByteArray(rowStride * h)
    buf.rewind()
    buf.get(data, 0, minOf(data.size, buf.remaining()))
    val source = PlanarYUVLuminanceSource(data, rowStride, h, 0, 0, w, h, false)
    return try {
        reader.decodeWithState(BinaryBitmap(HybridBinarizer(source))).text
    } catch (_: NotFoundException) {
        null
    } catch (_: Exception) {
        null
    } finally {
        reader.reset()
    }
}
