package app.takomic.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp

/** Takomic's look: deep 藍 indigo with 青海波 waves, 朱 vermilion and 金 gold, 生成り text. */
object Tako {
    val ai = Color(0xFF0E1429)
    val aiDeep = Color(0xFF080B1A)
    val shu = Color(0xFFE85738)
    val shuDeep = Color(0xFFB32B1F)
    val kin = Color(0xFFE0B870)
    val kinari = Color(0xFFF7F0DE)
    val ink = aiDeep
    val danger = Color(0xFFFF9E99)
    val shuGradient = Brush.linearGradient(listOf(shu, shuDeep))
}

fun mincho(size: TextUnit, bold: Boolean = true) = TextStyle(
    fontFamily = FontFamily.Serif, fontWeight = if (bold) FontWeight.Bold else FontWeight.Normal,
    fontSize = size, color = Tako.kinari,
)

@Composable
fun TakomicTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = darkColorScheme(
            primary = Tako.shu, onPrimary = Tako.kinari, secondary = Tako.kin,
            background = Tako.ai, surface = Tako.ink, onSurface = Tako.kinari, onBackground = Tako.kinari,
        ),
        content = content,
    )
}

/** Full-screen background: indigo, 青海波 waves, and a warm glow where the takoyaki sits. */
@Composable
fun Backdrop(glow: Float, modifier: Modifier = Modifier) {
    val g by animateFloatAsState(glow, tween(600), label = "glow")
    Box(modifier.fillMaxSize()) {
        Canvas(Modifier.fillMaxSize()) {
            drawRect(Tako.ai)
            val r = 30.dp.toPx()
            val line = Color(0xFF7394D9).copy(alpha = 0.10f)
            val rows = (size.height / (r * 0.5f)).toInt() + 3
            val cols = (size.width / (2 * r)).toInt() + 3
            val stroke = Stroke(width = 1.dp.toPx())
            for (row in 0 until rows) {
                val cy = row * r * 0.5f
                val offset = (if (row % 2 == 0) 0f else r) - r
                for (col in 0 until cols) {
                    val c = Offset(offset + col * 2 * r, cy)
                    drawCircle(Tako.ai, r, c)
                    for (f in floatArrayOf(1f, 0.76f, 0.52f, 0.28f)) drawCircle(line, r * f, c, style = stroke)
                }
            }
            drawRect(Brush.verticalGradient(0.5f to Color.Transparent, 1f to Tako.aiDeep.copy(alpha = 0.85f)))
            drawRect(Brush.radialGradient(
                listOf(Color(0xFFF27326).copy(alpha = 0.30f * g), Color.Transparent),
                center = Offset(size.width / 2, size.height * 0.32f), radius = 340.dp.toPx(),
            ))
        }
    }
}

/** Lacquer-like card: dark translucent with a thin gold hairline. */
fun Modifier.glass(radius: Dp = 20.dp): Modifier {
    val shape = RoundedCornerShape(radius)
    return this.clip(shape).background(Tako.aiDeep.copy(alpha = 0.72f), shape)
        .border(1.dp, Tako.kin.copy(alpha = 0.22f), shape)
}
