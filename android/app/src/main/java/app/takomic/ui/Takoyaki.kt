package app.takomic.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import app.takomic.R
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/**
 * The microphone switch: a takoyaki (raw batter when off, cooked when on). Press and hold for
 * 0.6 s while a gold ring fills, so a stray touch in a pocket does not switch it. Swipe to spin
 * it, tap to make it hop. With TalkBack a double tap switches it.
 */
@Composable
fun TakoyakiToy(active: Boolean, level: Float, onToggle: () -> Unit, modifier: Modifier = Modifier) {
    val scope = rememberCoroutineScope()
    val haptic = LocalHapticFeedback.current
    val toggle by rememberUpdatedState(onToggle)
    val hold = remember { Animatable(0f) }
    val hop = remember { Animatable(0f) }
    var spin by remember { mutableFloatStateOf(0f) }
    val spinBack = remember { Animatable(0f) }
    val lvl by animateFloatAsState(if (active) level.coerceIn(0f, 1f) else 0f, tween(90), label = "level")
    val desc = stringResource(R.string.mic_switch_label)
    val state = stringResource(if (active) R.string.state_on else R.string.state_off)
    val action = stringResource(if (active) R.string.mic_stop else R.string.mic_start)

    Box(
        modifier
            .semantics {
                role = Role.Switch
                contentDescription = desc
                stateDescription = state
                onClick(label = action) { toggle(); true }
            }
            .pointerInput(Unit) {
                awaitEachGesture {
                    val down = awaitFirstDown()
                    var dragged = false
                    var fired = false
                    val holdJob: Job = scope.launch {
                        hold.snapTo(0f)
                        hold.animateTo(1f, tween(HOLD_MS, easing = LinearEasing))
                        fired = true
                        haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                        toggle()
                        hold.animateTo(0f, tween(350, delayMillis = 100))
                    }
                    var last = down.position
                    while (true) {
                        val ev = awaitPointerEvent()
                        val ch = ev.changes.firstOrNull { it.id == down.id } ?: break
                        if (!ch.pressed) break
                        if (!dragged && (ch.position - down.position).getDistance() > viewConfiguration.touchSlop) {
                            dragged = true
                            if (!fired) { holdJob.cancel(); scope.launch { hold.animateTo(0f, tween(150)) } }
                        }
                        if (dragged) {
                            spin += (ch.position.x - last.x) * 0.6f
                            ch.consume()
                        }
                        last = ch.position
                    }
                    if (!fired) { holdJob.cancel(); scope.launch { hold.animateTo(0f, tween(150)) } }
                    if (dragged) {
                        // Roll back to face the front, with a little overshoot.
                        scope.launch {
                            spinBack.snapTo(spin)
                            spinBack.animateTo(0f, spring(dampingRatio = 0.45f, stiffness = Spring.StiffnessVeryLow)) { spin = value }
                        }
                    } else if (!fired) {
                        scope.launch {
                            hop.animateTo(1f, tween(140))
                            hop.animateTo(0f, spring(dampingRatio = 0.4f, stiffness = Spring.StiffnessMediumLow))
                        }
                        scope.launch {
                            spinBack.snapTo(0f)
                            spinBack.animateTo(360f, tween(520)) { spin = value }
                            spin = 0f
                        }
                    }
                }
            },
        contentAlignment = Alignment.Center,
    ) {
        Canvas(Modifier.fillMaxSize()) {
            // Warm glow under the takoyaki when it is on, pulsing with the voice.
            if (active) {
                drawCircle(Brush.radialGradient(
                    listOf(Color(0xFFF27326).copy(alpha = 0.35f + 0.4f * lvl), Color.Transparent),
                    center = center, radius = size.minDimension * 0.55f), radius = size.minDimension * 0.55f)
            }
        }
        Image(
            painterResource(if (active) R.drawable.takoyaki_cooked else R.drawable.takoyaki_raw),
            contentDescription = null,
            modifier = Modifier.fillMaxSize(0.82f).graphicsLayer {
                rotationZ = spin
                translationY = -hop.value * 28.dp.toPx()
                val sc = 1f + lvl * 0.08f
                scaleX = sc; scaleY = sc
            },
        )
        Canvas(Modifier.fillMaxSize()) {
            val p = hold.value
            if (p > 0.01f) {
                val w = 5.dp.toPx()
                val inset = w / 2 + 2.dp.toPx()
                drawArc(Tako.kin, -90f, 360f * p, false,
                    topLeft = Offset(inset, inset), size = Size(size.width - 2 * inset, size.height - 2 * inset),
                    style = Stroke(w, cap = StrokeCap.Round))
            }
        }
    }
}

const val HOLD_MS = 600
