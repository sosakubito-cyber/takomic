import SwiftUI

/// One screen, no scrolling: the takoyaki is the switch; the PC and two settings sit below it,
/// and the rarely used actions live in the menu at the top right.
struct ContentView: View {
    @EnvironmentObject var mic: MicStreamer
    @State private var scanning = false
    @State private var confirmUnpair = false
    @State private var inviting = false
    @State private var showingMore = false
    @State private var choosingPC = false
    @State private var forgetting: PairedHost?

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                if let host = mic.pairedHost {
                    topBar
                    paired(host, height: geo.size.height)
                } else {
                    welcome(height: geo.size.height)
                }
            }
            .padding(.horizontal, 20)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
        .overlayPreferenceValue(MenuAnchorKey.self) { anchors in
            GeometryReader { proxy in dropdowns(anchors, proxy) }
        }
        .background(TakomicBackdrop(glow: mic.isOn ? 1 : 0.25))
        .preferredColorScheme(.dark)
        .sheet(isPresented: $scanning) {
            ScannerSheet { url in
                scanning = false
                mic.pair(with: url)
            }
        }
        .sheet(isPresented: $inviting) {
            InviteSheet().environmentObject(mic)
        }
        .confirmationDialog("この PC との登録を解除しますか？", isPresented: $confirmUnpair, titleVisibility: .visible) {
            Button("解除する", role: .destructive) { mic.unpair() }
        } message: {
            Text("もう一度使うには、PC で QR コードを出して読み取ります。")
        }
        .confirmationDialog("「\(forgetting?.hostName ?? "PC")」の登録を解除しますか？",
                            isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }),
                            titleVisibility: .visible) {
            Button("解除する", role: .destructive) {
                if let h = forgetting { mic.forget(h.hostId) }
                forgetting = nil
            }
        } message: {
            Text("もう一度使うには、PC で QR コードを出して読み取ります。")
        }
        .onOpenURL { url in mic.pair(with: url) }
        #if DEBUG
        .onAppear {
            // Simulator screenshots of the drop-downs (they cannot be opened from simctl).
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-TakomicOpenMenu") { later { open { showingMore = true } } }
            if args.contains("-TakomicOpenPCs") { later { open { choosingPC = true } } }
        }
        #endif
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: "Takomic").font(TakomicFont.mincho(22)).foregroundStyle(TakomicColor.kinari)
            Spacer()
            if mic.pairedHost != nil {
                // Our own drop-down (see `dropdowns`), not a system Menu or popover: the system
                // menu drew its items dimmed on this dark screen and read as disabled, and the
                // popover's pointer left an odd square corner (user feedback 2026-12-04).
                Button { open { showingMore = true } } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold)).foregroundStyle(TakomicColor.kinari)
                        .frame(width: 38, height: 38)
                        .takomicGlass(cornerRadius: 19)
                }
                .accessibilityLabel("その他の操作")
                .anchorPreference(key: MenuAnchorKey.self, value: .bounds) { ["more": $0] }
            }
        }
        .frame(height: 48)
    }

    // MARK: Drop-downs (the "…" menu and the PC list)

    private func open(_ change: () -> Void) {
        withAnimation(.easeOut(duration: 0.16)) { change() }
    }

    private func closeDropdowns() {
        withAnimation(.easeOut(duration: 0.12)) {
            showingMore = false
            choosingPC = false
        }
    }

    /// Closes the drop-down, then runs the action (a sheet or dialog may open next).
    private func pick(_ action: @escaping () -> Void) {
        closeDropdowns()
        later(action)
    }

    private func later(_ action: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: action)
    }

    @ViewBuilder
    private func dropdowns(_ anchors: [String: Anchor<CGRect>], _ proxy: GeometryProxy) -> some View {
        if showingMore || choosingPC {
            ZStack(alignment: .topLeading) {
                // Tap anywhere else to close.
                Color.black.opacity(0.28).ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { closeDropdowns() }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel("閉じる")
                if showingMore, let a = anchors["more"] {
                    let r = proxy[a]
                    let width = min(330, proxy.size.width - 32)
                    MoreActionsMenu(
                        invite: { pick { inviting = true } },
                        addPC: { pick { scanning = true } },
                        unpair: { pick { confirmUnpair = true } })
                    .frame(width: width)
                    .offset(x: r.maxX - width, y: r.maxY + 8)
                    .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .topTrailing)))
                }
                if choosingPC, let a = anchors["pc"], let host = mic.pairedHost {
                    let r = proxy[a]
                    // Sits just above the PC card, as wide as the card.
                    PCPicker(hosts: mic.knownHosts, activeId: host.hostId,
                             choose: { id in closeDropdowns(); mic.switchTo(id) },
                             forget: { h in pick { forgetting = h } },
                             add: { pick { scanning = true } })
                    .frame(width: r.width)
                    .frame(height: max(0, r.minY - 8), alignment: .bottom)
                    .offset(x: r.minX)
                    .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .bottom)))
                }
            }
        }
    }

    // MARK: Paired: the takoyaki is the switch

    private func paired(_ host: PairedHost, height: CGFloat) -> some View {
        let orb = min(300, max(180, height * 0.40))
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            TakoyakiToy(active: mic.isOn, level: mic.level) { mic.isOn ? mic.stop() : mic.start() }
                .frame(width: orb, height: orb)

            statusChip.padding(.top, 2)
            Text(headline)
                .font(TakomicFont.mincho(25)).foregroundStyle(TakomicColor.kinari)
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.top, 10)
            (mic.isError ? Text(mic.statusText) : Text(subline))
                .font(.footnote)
                .foregroundStyle(mic.isError ? Color(red: 1, green: 0.62, blue: 0.6) : TakomicColor.kinari.opacity(0.68))
                .multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.8)
                .padding(.top, 6).padding(.horizontal, 8)
            Spacer(minLength: 10)
            Button { open { choosingPC = true } } label: { pcCard(host) }
                .buttonStyle(.plain)
                .accessibilityHint("つなぐ PC を切り替えます")
                .anchorPreference(key: MenuAnchorKey.self, value: .bounds) { ["pc": $0] }
            settingsCard.padding(.top, 10).padding(.bottom, 8)
        }
    }

    private var statusChip: some View {
        HStack(spacing: 7) {
            Circle().fill(chipColor).frame(width: 7, height: 7)
                .shadow(color: chipColor.opacity(0.8), radius: 3)
            Text(chipText).font(.caption.weight(.bold)).tracking(1.5).foregroundStyle(TakomicColor.kinari.opacity(0.85))
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .takomicGlass(cornerRadius: 14)
    }

    private var chipColor: Color {
        if !mic.isOn { return .gray }
        if mic.isError { return .orange }
        return mic.linkReady ? TakomicColor.shu : TakomicColor.kin
    }

    private var chipText: LocalizedStringKey {
        if !mic.isOn { return "マイク オフ" }
        if mic.isError { return "確認が必要" }
        return mic.linkReady ? "送信中" : "接続中"
    }

    private var headline: LocalizedStringKey {
        if !mic.isOn { return "たこ焼きを長押しして開始" }
        return mic.linkReady ? "PC のマイクになっています" : "PC につないでいます…"
    }

    private var subline: LocalizedStringKey {
        mic.isOn
            ? "画面を消しても、ほかのアプリを使っても送り続けます。止めるときはもう一度長押し。"
            : "長押しすると、この iPhone が PC のマイクになります。指でなぞると回ります。"
    }

    private func pcCard(_ host: PairedHost) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "desktopcomputer")
                .font(.body).foregroundStyle(TakomicColor.kin)
                .frame(width: 36, height: 36)
                .background(TakomicColor.kin.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(host.hostName).font(.headline).foregroundStyle(TakomicColor.kinari).lineLimit(1)
                HStack(spacing: 4) {
                    Image(systemName: "lock.fill").font(.caption2)
                    Text("暗号化・直接接続").font(.caption).lineLimit(1)
                }
                .foregroundStyle(TakomicColor.kinari.opacity(0.55))
            }
            Spacer(minLength: 4)
            if mic.linkReady {
                VStack(alignment: .trailing, spacing: 2) {
                    metric("往復", mic.rttMs)
                    metric("PC 側の待ち", mic.bufferMs)
                }
            }
            Image(systemName: "chevron.up.chevron.down")   // tap to switch PCs
                .font(.caption.weight(.semibold)).foregroundStyle(TakomicColor.kinari.opacity(0.5))
        }
        .contentShape(Rectangle())
        .padding(.horizontal, 14).padding(.vertical, 12)
        .takomicGlass()
    }

    private func metric(_ title: LocalizedStringKey, _ ms: Double?) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.caption2).foregroundStyle(TakomicColor.kinari.opacity(0.5))
            Text(verbatim: ms.map { "\(Int($0)) ms" } ?? "—")
                .font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(TakomicColor.kinari)
        }
    }

    private var settingsCard: some View {
        VStack(spacing: 0) {
            toggleRow("waveform", "ノイズ抑制", Text("周りの雑音を抑えます（停止中に変更）"),
                      isOn: $mic.voiceProcessing).disabled(mic.isOn)
            Rectangle().fill(TakomicColor.kin.opacity(0.14)).frame(height: 1).padding(.leading, 52)
            toggleRow("bolt.fill", "開いたら自動で開始", Text("アプリを開くと、すぐ PC のマイクに"),
                      isOn: $mic.autoStart)
            Rectangle().fill(TakomicColor.kin.opacity(0.14)).frame(height: 1).padding(.leading, 52)
            toggleRow(mic.listening ? "speaker.wave.2.fill" : "speaker.wave.2", "PC の音を聞く",
                      mic.listenProblem.map { Text($0) }
                          ?? (mic.listening ? Text("PC の音をこの iPhone で再生中") : Text("PC で鳴っている音をこの iPhone で再生")),
                      isOn: $mic.listen, warn: mic.listenProblem != nil)
        }
        .takomicGlass()
    }

    private func toggleRow(_ icon: String, _ title: LocalizedStringKey, _ note: Text, isOn: Binding<Bool>,
                           warn: Bool = false) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.body).foregroundStyle(TakomicColor.kin).frame(width: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(TakomicColor.kinari)
                    note.font(.caption)
                        .foregroundStyle(warn ? Color(red: 1, green: 0.62, blue: 0.6) : TakomicColor.kinari.opacity(0.55))
                        .lineLimit(warn ? 2 : 1).minimumScaleFactor(0.85)
                }
            }
        }
        .tint(TakomicColor.shu)
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    // MARK: Not paired: onboarding

    /// First run: the name sits big over the takoyaki, the steps follow, and the one action
    /// (add a PC) is at the bottom where the thumb reaches it.
    private func welcome(height: CGFloat) -> some View {
        // Everything stacks from the top with fixed gaps; the leftover space goes below the
        // button, so the button sits where the thumb rests rather than at the very bottom.
        let orb = min(280, max(140, height * 0.32))
        return VStack(spacing: 0) {
            wordmark.padding(.top, 10)
            Spacer(minLength: 2)
            TakoyakiOrb(active: true, level: 0.05)
                .frame(width: orb, height: orb)
            Text("iPhone を、PC のマイクに")
                .font(TakomicFont.mincho(24)).foregroundStyle(TakomicColor.kinari)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text("Windows の音声入力や Zoom など、どのアプリでもこの iPhone で話せます。")
                .font(.footnote).foregroundStyle(TakomicColor.kinari.opacity(0.68))
                .multilineTextAlignment(.center).padding(.horizontal, 12).padding(.top, 6)
            stepsCard.padding(.top, 18)
            if mic.pairingInProgress || mic.isError {
                Text(verbatim: mic.statusText)
                    .font(.footnote)
                    .foregroundStyle(mic.isError ? Color(red: 1, green: 0.62, blue: 0.6) : TakomicColor.kinari.opacity(0.75))
                    .multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.85)
                    .padding(.top, 10)
            }
            Button { scanning = true } label: { Label("PC を追加（QR コードを読む）", systemImage: "qrcode.viewfinder") }
                .buttonStyle(TakomicPrimaryButtonStyle())
                .disabled(mic.pairingInProgress)
                .padding(.top, 14)
            Spacer(minLength: 8)
        }
    }

    /// The name, centred and large: Mincho "Takomic" between gold rules, its kana above.
    private var wordmark: some View {
        VStack(spacing: 2) {
            Text(verbatim: "タコマイク")
                .font(TakomicFont.mincho(12)).tracking(7).foregroundStyle(TakomicColor.kin)
            HStack(spacing: 14) {
                Rectangle().fill(TakomicColor.kin.opacity(0.7)).frame(width: 28, height: 1)
                Text(verbatim: "Takomic")
                    .font(TakomicFont.mincho(44)).foregroundStyle(TakomicColor.kinari)
                    .shadow(color: TakomicColor.shu.opacity(0.35), radius: 12)
                Rectangle().fill(TakomicColor.kin.opacity(0.7)).frame(width: 28, height: 1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Takomic"))
    }

    private var stepsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("はじめかた").font(TakomicFont.mincho(13)).tracking(2).foregroundStyle(TakomicColor.kin)
            step("一", "PC に Takomic を入れる", "Windows 版を開くと QR コードが出ます")
            step("二", "QR コードを読む", "下のボタンか、iPhone のカメラで")
            step("三", "話す", "たこ焼きを長押しして、PC で音声入力（Win + H）など")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .takomicGlass()
    }

    private func step(_ n: LocalizedStringKey, _ title: LocalizedStringKey, _ body: LocalizedStringKey) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(n).font(TakomicFont.mincho(14)).foregroundStyle(TakomicColor.kinari)
                .frame(width: 28, height: 28)
                .background(TakomicColor.shuGradient, in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(TakomicColor.kinari)
                Text(body).font(.caption).foregroundStyle(TakomicColor.kinari.opacity(0.6))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
        }
    }
}

/// One row of a drop-down: white text and icon at full strength (never dimmed).
private struct MenuRow: View {
    var title: LocalizedStringKey
    var icon: String
    var destructive = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.body).frame(width: 24)
                    .foregroundStyle(destructive ? TakomicColor.danger : TakomicColor.kin)
                Text(title).font(.body)
                    .foregroundStyle(destructive ? TakomicColor.danger : TakomicColor.kinari)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.vertical, 6).frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Where the drop-downs attach: the "…" button and the PC card.
private struct MenuAnchorKey: PreferenceKey {
    static let defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

/// A drop-down card: the app's ink color, rounded on every corner, with a thin gold line.
private struct DropdownCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(TakomicColor.ink, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(TakomicColor.kin.opacity(0.25), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
    }
}

private struct MenuDivider: View {
    var body: some View { Rectangle().fill(TakomicColor.kin.opacity(0.16)).frame(height: 1) }
}

/// The rarely used actions, shown at the top right like a menu, in the app's own colors.
private struct MoreActionsMenu: View {
    var invite: () -> Void
    var addPC: () -> Void
    var unpair: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            MenuRow(title: "別の iPhone を追加（QR を表示）", icon: "qrcode", action: invite)
            MenuDivider()
            MenuRow(title: "PC を追加（QR コードを読む）", icon: "qrcode.viewfinder", action: addPC)
            MenuDivider()
            MenuRow(title: "この PC との登録を解除", icon: "xmark.circle", destructive: true, action: unpair)
        }
        .padding(.vertical, 6)
        .modifier(DropdownCard())
    }
}

/// The remembered PCs. Tap one to connect to it; the mic and "Hear the PC" stay as they were.
private struct PCPicker: View {
    var hosts: [PairedHost]
    var activeId: String
    var choose: (String) -> Void
    var forget: (PairedHost) -> Void
    var add: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Text("つなぐ PC")
                .font(.caption.weight(.bold)).tracking(1.2)
                .foregroundStyle(TakomicColor.kinari.opacity(0.6))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 4)
            ForEach(hosts, id: \.hostId) { h in
                HStack(spacing: 0) {
                    Button { choose(h.hostId) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "desktopcomputer").font(.body).frame(width: 24)
                                .foregroundStyle(TakomicColor.kin)
                            Text(h.hostName).font(.body).foregroundStyle(TakomicColor.kinari).lineLimit(1)
                            Spacer(minLength: 0)
                            if h.hostId == activeId {
                                Image(systemName: "checkmark").font(.body.weight(.semibold))
                                    .foregroundStyle(TakomicColor.shu)
                                    .accessibilityLabel("使用中")
                            }
                        }
                        .padding(.leading, 16).frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button { forget(h) } label: {
                        Image(systemName: "trash").font(.callout)
                            .foregroundStyle(TakomicColor.kinari.opacity(0.55))
                            .frame(width: 48, height: 48)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("「\(h.hostName)」の登録を解除")
                }
                MenuDivider()
            }
            MenuRow(title: "PC を追加（QR コードを読む）", icon: "plus.circle", action: add)
        }
        .padding(.bottom, 6)
        .modifier(DropdownCard())
    }
}

private struct ScannerSheet: View {
    var onCode: (URL) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                TakomicColor.ink.ignoresSafeArea()
                if QRScannerView.isAvailable {
                    QRScannerView(onCode: onCode).ignoresSafeArea()
                    VStack {
                        Spacer()
                        Text("PC（または登録済みの iPhone）に出ている QR コードを枠に入れてください")
                            .font(.footnote.weight(.semibold)).foregroundStyle(TakomicColor.kinari)
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .takomicGlass(cornerRadius: 16)
                            .padding(.bottom, 40)
                    }
                } else {
                    Text("この iPhone ではアプリ内の読み取りが使えません。\n標準のカメラアプリで QR コードを読み取ってください。")
                        .multilineTextAlignment(.center).foregroundStyle(TakomicColor.kinari).padding()
                }
            }
            .navigationTitle("QR コードを読み取る")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }
}
