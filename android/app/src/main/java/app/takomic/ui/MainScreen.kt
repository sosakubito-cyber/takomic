package app.takomic.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AddCircleOutline
import androidx.compose.material.icons.rounded.Bolt
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Computer
import androidx.compose.material.icons.rounded.DeleteOutline
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.HighlightOff
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.QrCode
import androidx.compose.material.icons.rounded.QrCodeScanner
import androidx.compose.material.icons.rounded.UnfoldMore
import androidx.compose.material.icons.rounded.VolumeUp
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.Icon
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.takomic.BuildConfig
import app.takomic.PairedHost
import app.takomic.R
import app.takomic.Status
import app.takomic.Streamer
import app.takomic.UiState

@Composable
fun statusText(st: Status): String =
    if (st.arg != null) stringResource(st.res, st.arg) else stringResource(st.res)

/** One screen, no scrolling: the takoyaki is the switch; the PC and settings sit below it. */
@Composable
fun MainScreen(
    s: UiState,
    onToggleMic: () -> Unit,
    onScan: () -> Unit,
    onInvite: () -> Unit,
) {
    var confirmUnpair by remember { mutableStateOf(false) }
    var forgetting by remember { mutableStateOf<PairedHost?>(null) }

    Box(Modifier.fillMaxSize()) {
        Backdrop(glow = if (s.isOn) 1f else 0.25f)
        BoxWithConstraints(Modifier.fillMaxSize().systemBarsPadding().padding(horizontal = 20.dp)) {
            val h = maxHeight
            val host = s.pairedHost
            if (host != null) {
                Paired(s, host, onToggleMic, onScan, onInvite,
                    onUnpair = { confirmUnpair = true }, onForget = { forgetting = it })
            } else {
                Welcome(s, h, onScan)
            }
        }
    }

    if (confirmUnpair) {
        ConfirmDialog(stringResource(R.string.confirm_unpair_title),
            onConfirm = { confirmUnpair = false; Streamer.unpair() }, onDismiss = { confirmUnpair = false })
    }
    forgetting?.let { h ->
        ConfirmDialog(stringResource(R.string.confirm_forget_title, h.hostName),
            onConfirm = { forgetting = null; Streamer.forget(h.hostId) }, onDismiss = { forgetting = null })
    }
}

@Composable
private fun ConfirmDialog(title: String, onConfirm: () -> Unit, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = Tako.ink,
        title = { Text(title, color = Tako.kinari) },
        text = { Text(stringResource(R.string.confirm_unpair_body), color = Tako.kinari.copy(alpha = 0.8f)) },
        confirmButton = { TextButton(onClick = onConfirm) { Text(stringResource(R.string.unpair), color = Tako.danger) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.cancel), color = Tako.kinari) } },
    )
}

// region paired

@Composable
private fun Paired(
    s: UiState, host: PairedHost,
    onToggleMic: () -> Unit, onScan: () -> Unit, onInvite: () -> Unit,
    onUnpair: () -> Unit, onForget: (PairedHost) -> Unit,
) {
    Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
        TopBar(onInvite, onScan, onUnpair)
        // The takoyaki gets the height that is left over, so the PC card and the settings always
        // fit, also on short screens (e.g. 16:9 phones with a navigation bar).
        BoxWithConstraints(Modifier.weight(6f).fillMaxWidth(), contentAlignment = Alignment.Center) {
            val orb = minOf(300.dp, maxHeight, maxWidth * 0.8f)
            TakoyakiToy(s.isOn, s.level, onToggleMic, Modifier.size(orb))
        }
        StatusChip(s)
        Text(
            stringResource(if (!s.isOn) R.string.headline_off else if (s.linkReady) R.string.headline_on else R.string.headline_connecting),
            style = mincho(23.sp), maxLines = 1, overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(top = 10.dp),
        )
        Text(
            if (s.isError) statusText(s.status) else stringResource(if (s.isOn) R.string.subline_on else R.string.subline_off),
            fontSize = 13.sp, textAlign = TextAlign.Center, maxLines = 3,
            color = if (s.isError) Tako.danger else Tako.kinari.copy(alpha = 0.68f),
            modifier = Modifier.padding(top = 6.dp, start = 8.dp, end = 8.dp),
        )
        Spacer(Modifier.weight(1f).heightIn(min = 10.dp))
        PcCard(s, host, onForget, onScan)
        SettingsCard(s, Modifier.padding(top = 10.dp, bottom = 8.dp))
    }
}

@Composable
private fun TopBar(onInvite: () -> Unit, onScan: () -> Unit, onUnpair: () -> Unit) {
    var open by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().height(52.dp), verticalAlignment = Alignment.CenterVertically) {
        Text("Takomic", style = mincho(22.sp))
        Spacer(Modifier.weight(1f))
        Box {
            val more = stringResource(R.string.more_actions)
            Box(
                Modifier.size(40.dp).glass(20.dp).clickable { open = true }.semantics { contentDescription = more },
                contentAlignment = Alignment.Center,
            ) { Icon(Icons.Rounded.MoreHoriz, null, tint = Tako.kinari) }
            TakoDropdown(open, { open = false }) {
                MenuRow(stringResource(R.string.menu_invite), Icons.Rounded.QrCode) { open = false; onInvite() }
                MenuDivider()
                MenuRow(stringResource(R.string.menu_add_pc), Icons.Rounded.QrCodeScanner) { open = false; onScan() }
                MenuDivider()
                MenuRow(stringResource(R.string.menu_unpair), Icons.Rounded.HighlightOff, destructive = true) { open = false; onUnpair() }
            }
        }
    }
}

@Composable
private fun TakoDropdown(expanded: Boolean, onDismiss: () -> Unit, content: @Composable () -> Unit) {
    DropdownMenu(
        expanded = expanded, onDismissRequest = onDismiss,
        offset = DpOffset(0.dp, 8.dp),
        shape = RoundedCornerShape(18.dp),
        containerColor = Tako.ink,
        border = BorderStroke(1.dp, Tako.kin.copy(alpha = 0.25f)),
        modifier = Modifier.width(320.dp),
    ) { content() }
}

@Composable
private fun MenuRow(title: String, icon: ImageVector, destructive: Boolean = false, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, null, tint = if (destructive) Tako.danger else Tako.kin, modifier = Modifier.size(22.dp))
        Spacer(Modifier.width(12.dp))
        Text(title, color = if (destructive) Tako.danger else Tako.kinari, fontSize = 16.sp)
    }
}

@Composable
private fun MenuDivider() = Box(Modifier.fillMaxWidth().height(1.dp).background(Tako.kin.copy(alpha = 0.16f)))

@Composable
private fun StatusChip(s: UiState) {
    val color = when {
        !s.isOn -> Color.Gray
        s.isError -> Color(0xFFFF9500)
        s.linkReady -> Tako.shu
        else -> Tako.kin
    }
    val text = stringResource(when {
        !s.isOn -> R.string.chip_off
        s.isError -> R.string.chip_attention
        s.linkReady -> R.string.chip_sending
        else -> R.string.chip_connecting
    })
    Row(Modifier.padding(top = 2.dp).glass(14.dp).padding(horizontal = 12.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(7.dp).shadow(3.dp, CircleShape, ambientColor = color, spotColor = color).background(color, CircleShape))
        Spacer(Modifier.width(7.dp))
        Text(text, fontSize = 12.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.5.sp, color = Tako.kinari.copy(alpha = 0.85f))
    }
}

@Composable
private fun PcCard(s: UiState, host: PairedHost, onForget: (PairedHost) -> Unit, onScan: () -> Unit) {
    var open by remember { mutableStateOf(false) }
    val hint = stringResource(R.string.switch_pc_hint)
    Box {
        Row(
            Modifier.fillMaxWidth().glass().clickable { open = true }.semantics { contentDescription = "${host.hostName}. $hint" }
                .padding(horizontal = 14.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(Modifier.size(36.dp).background(Tako.kin.copy(alpha = 0.10f), RoundedCornerShape(10.dp)), contentAlignment = Alignment.Center) {
                Icon(Icons.Rounded.Computer, null, tint = Tako.kin)
            }
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(host.hostName, color = Tako.kinari, fontWeight = FontWeight.SemiBold, fontSize = 17.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Rounded.Lock, null, tint = Tako.kinari.copy(alpha = 0.55f), modifier = Modifier.size(11.dp))
                    Spacer(Modifier.width(4.dp))
                    Text(stringResource(R.string.encrypted_direct), fontSize = 12.sp, color = Tako.kinari.copy(alpha = 0.55f),
                        maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
                }
            }
            if (s.linkReady) {
                Spacer(Modifier.width(8.dp))
                Column(horizontalAlignment = Alignment.End) {
                    Metric(stringResource(R.string.round_trip), s.rttMs)
                    Metric(stringResource(R.string.pc_buffer), s.bufferMs)
                }
                Spacer(Modifier.width(6.dp))
            }
            Icon(Icons.Rounded.UnfoldMore, null, tint = Tako.kinari.copy(alpha = 0.5f), modifier = Modifier.size(18.dp))
        }
        TakoDropdown(open, { open = false }) {
            Text(stringResource(R.string.pcs_title), fontSize = 12.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.2.sp,
                color = Tako.kinari.copy(alpha = 0.6f), modifier = Modifier.padding(start = 16.dp, top = 8.dp, bottom = 4.dp))
            for (h in s.knownHosts) {
                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
                    Row(
                        Modifier.weight(1f).heightIn(min = 48.dp).clickable { open = false; Streamer.switchTo(h.hostId) }.padding(start = 16.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(Icons.Rounded.Computer, null, tint = Tako.kin, modifier = Modifier.size(22.dp))
                        Spacer(Modifier.width(12.dp))
                        Text(h.hostName, color = Tako.kinari, fontSize = 16.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                        if (h.hostId == host.hostId) {
                            Icon(Icons.Rounded.Check, stringResource(R.string.in_use), tint = Tako.shu)
                        }
                    }
                    val remove = stringResource(R.string.remove_named, h.hostName)
                    Box(Modifier.size(48.dp).clickable { open = false; onForget(h) }.semantics { contentDescription = remove },
                        contentAlignment = Alignment.Center) {
                        Icon(Icons.Rounded.DeleteOutline, null, tint = Tako.kinari.copy(alpha = 0.55f), modifier = Modifier.size(20.dp))
                    }
                }
                MenuDivider()
            }
            MenuRow(stringResource(R.string.menu_add_pc), Icons.Rounded.AddCircleOutline) { open = false; onScan() }
        }
    }
}

@Composable
private fun Metric(title: String, ms: Int?) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(title, fontSize = 11.sp, color = Tako.kinari.copy(alpha = 0.5f))
        Spacer(Modifier.width(6.dp))
        Text(ms?.let { "$it ms" } ?: "—", fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = Tako.kinari)
    }
}

@Composable
private fun SettingsCard(s: UiState, modifier: Modifier) {
    Column(modifier.fillMaxWidth().glass()) {
        ToggleRow(Icons.Rounded.GraphicEq, stringResource(R.string.noise_suppression), stringResource(R.string.noise_suppression_note),
            s.voiceProcessing, enabled = !s.isOn) { Streamer.setVoiceProcessing(it) }
        RowDivider()
        ToggleRow(Icons.Rounded.Bolt, stringResource(R.string.auto_start), stringResource(R.string.auto_start_note), s.autoStart) {
            Streamer.setAutoStart(it)
        }
        RowDivider()
        val note = s.listenProblem?.let { stringResource(it) }
            ?: stringResource(if (s.listening) R.string.hear_pc_playing else R.string.hear_pc_note)
        ToggleRow(Icons.Rounded.VolumeUp, stringResource(R.string.hear_pc), note, s.listen, warn = s.listenProblem != null) {
            Streamer.setListen(it)
        }
        if (BuildConfig.DEBUG) {
            RowDivider()
            ToggleRow(Icons.Rounded.MusicNote, stringResource(R.string.test_tone), stringResource(R.string.test_tone_note), s.testTone) {
                Streamer.setTestTone(it)
            }
        }
    }
}

@Composable
private fun RowDivider() = Box(Modifier.fillMaxWidth().padding(start = 52.dp).height(1.dp).background(Tako.kin.copy(alpha = 0.14f)))

@Composable
private fun ToggleRow(
    icon: ImageVector, title: String, note: String, checked: Boolean,
    enabled: Boolean = true, warn: Boolean = false, onChange: (Boolean) -> Unit,
) {
    Row(
        Modifier.fillMaxWidth().clickable(enabled = enabled) { onChange(!checked) }.padding(horizontal = 14.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, null, tint = Tako.kin.copy(alpha = if (enabled) 1f else 0.5f), modifier = Modifier.width(26.dp))
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(title, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis,
                color = Tako.kinari.copy(alpha = if (enabled) 1f else 0.5f))
            Text(note, fontSize = 12.sp, maxLines = if (warn) 2 else 1, overflow = TextOverflow.Ellipsis,
                color = if (warn) Tako.danger else Tako.kinari.copy(alpha = 0.55f))
        }
        Switch(
            checked = checked, onCheckedChange = onChange, enabled = enabled,
            colors = SwitchDefaults.colors(checkedTrackColor = Tako.shu, checkedThumbColor = Tako.kinari,
                uncheckedTrackColor = Tako.aiDeep, uncheckedThumbColor = Tako.kinari.copy(alpha = 0.7f),
                uncheckedBorderColor = Tako.kin.copy(alpha = 0.3f)),
        )
    }
}

// endregion
// region welcome

/** First run: the name over the takoyaki, the steps, and the one action at the bottom. */
@Composable
private fun Welcome(s: UiState, height: androidx.compose.ui.unit.Dp, onScan: () -> Unit) {
    val orb = minOf(260.dp, maxOf(130.dp, height * 0.28f))
    Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
        Column(Modifier.padding(top = 14.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Text(stringResource(R.string.kana_name), style = mincho(12.sp).copy(color = Tako.kin, letterSpacing = 7.sp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.width(28.dp).height(1.dp).background(Tako.kin.copy(alpha = 0.7f)))
                Text("Takomic", style = mincho(42.sp), modifier = Modifier.padding(horizontal = 14.dp))
                Box(Modifier.width(28.dp).height(1.dp).background(Tako.kin.copy(alpha = 0.7f)))
            }
        }
        Spacer(Modifier.weight(0.3f))
        TakoyakiToy(active = true, level = 0.05f, onToggle = {}, modifier = Modifier.size(orb))
        Text(stringResource(R.string.welcome_title), style = mincho(23.sp), maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text(stringResource(R.string.welcome_body), fontSize = 13.sp, color = Tako.kinari.copy(alpha = 0.68f),
            textAlign = TextAlign.Center, modifier = Modifier.padding(top = 6.dp, start = 12.dp, end = 12.dp))
        Column(
            Modifier.padding(top = 16.dp).fillMaxWidth().glass().padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(stringResource(R.string.getting_started), style = mincho(13.sp).copy(color = Tako.kin, letterSpacing = 2.sp))
            Step("一", stringResource(R.string.step1_title), stringResource(R.string.step1_body))
            Step("二", stringResource(R.string.step2_title), stringResource(R.string.step2_body))
            Step("三", stringResource(R.string.step3_title), stringResource(R.string.step3_body))
        }
        if (s.pairingInProgress || s.isError) {
            Text(statusText(s.status), fontSize = 13.sp, textAlign = TextAlign.Center, maxLines = 3,
                color = if (s.isError) Tako.danger else Tako.kinari.copy(alpha = 0.75f),
                modifier = Modifier.padding(top = 10.dp))
        }
        PrimaryButton(stringResource(R.string.add_pc_button), Icons.Rounded.QrCodeScanner, enabled = !s.pairingInProgress,
            modifier = Modifier.padding(top = 14.dp), onClick = onScan)
        Spacer(Modifier.weight(0.7f).heightIn(min = 8.dp))
    }
}

@Composable
private fun Step(n: String, title: String, body: String) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(28.dp).background(Tako.shuGradient, CircleShape), contentAlignment = Alignment.Center) {
            Text(n, style = mincho(14.sp))
        }
        Spacer(Modifier.width(12.dp))
        Column {
            Text(title, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = Tako.kinari)
            Text(body, fontSize = 12.sp, color = Tako.kinari.copy(alpha = 0.6f), maxLines = 2)
        }
    }
}

@Composable
fun PrimaryButton(text: String, icon: ImageVector?, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) {
    Button(
        onClick = onClick, enabled = enabled,
        modifier = modifier.fillMaxWidth().height(54.dp),
        shape = RoundedCornerShape(27.dp),
        colors = ButtonDefaults.buttonColors(containerColor = Tako.shu, contentColor = Tako.kinari,
            disabledContainerColor = Tako.shu.copy(alpha = 0.4f), disabledContentColor = Tako.kinari.copy(alpha = 0.6f)),
    ) {
        if (icon != null) {
            Icon(icon, null)
            Spacer(Modifier.width(8.dp))
        }
        Text(text, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
    }
}

// endregion
