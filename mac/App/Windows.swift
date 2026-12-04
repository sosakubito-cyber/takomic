import Combine
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

/// The QR code a phone scans to pair (docs/protocol.md §3.1). Valid for 5 minutes, once.
struct PairView: View {
    @EnvironmentObject var model: HostModel
    @Environment(\.dismiss) private var dismiss
    @State private var token: String?
    @State private var qr: NSImage?
    @State private var expires = Date()
    @State private var now = Date()
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 14) {
            if let name = model.lastPaired {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 56)).foregroundStyle(.green)
                Text(L("\(name) とつながりました", "\(name) is connected")).font(.title3)
                Text(L("録音するアプリで「Takomic Microphone」を選んでください。",
                       "Choose “Takomic Microphone” in the app you record with."))
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button(L("閉じる", "Close")) { dismiss() }.keyboardShortcut(.defaultAction)
            } else {
                Text(L("iPhone の Takomic でこの QR コードを読み取ってください",
                       "Scan this QR code with Takomic on your phone"))
                    .font(.headline).multilineTextAlignment(.center)
                ZStack {
                    if let qr, expires > now {
                        Image(nsImage: qr).interpolation(.none).resizable().frame(width: 280, height: 280)
                    } else {
                        RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.15))
                            .frame(width: 280, height: 280)
                        Button(L("新しい QR コードを表示", "Show a new QR code")) { refresh() }
                    }
                }
                Text(expires > now ? L("残り \(remaining)（1回だけ使えます）", "\(remaining) left (works once)")
                     : L("期限が切れました", "This code has expired"))
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                Text(L("初めてのときは、App Store の「Takomic」を入れて「PC を追加」を押します。",
                       "First time? Get “Takomic” from the App Store and tap “Add a PC”."))
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .padding(24)
        .frame(width: 360)
        .onAppear { refresh() }
        .onDisappear {
            model.cancelPairing(token)
            token = nil
        }
        .onReceive(tick) { now = $0 }
    }

    private var remaining: String {
        let s = max(0, Int(expires.timeIntervalSince(now)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private func refresh() {
        model.cancelPairing(token)
        guard let p = model.newPairing() else { return }
        token = p.token
        expires = p.expires
        now = Date()
        qr = Self.qrImage(p.uri)
    }

    static func qrImage(_ text: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let img = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)) else { return nil }
        let rep = NSCIImageRep(ciImage: img)
        let ns = NSImage(size: rep.size)
        ns.addRepresentation(rep)
        return ns
    }
}

/// Paired phones with a way to remove each (docs/protocol.md §6).
struct DevicesView: View {
    @EnvironmentObject var model: HostModel
    @State private var confirm: PairedDevice?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.devices.isEmpty {
                Text(L("まだスマホをつないでいません。", "No phones are paired yet."))
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 80)
            } else {
                ForEach(model.devices) { d in
                    HStack {
                        Image(systemName: "iphone").font(.title2)
                        VStack(alignment: .leading) {
                            Text(d.name).font(.headline)
                            Text(detail(d)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(L("解除", "Remove")) { confirm = d }
                    }
                    Divider()
                }
            }
            Text(L("解除したスマホは、もう一度 QR コードを読み取るまでつながりません。",
                   "A removed phone cannot connect until it scans a new QR code."))
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(width: 400)
        .alert(L("このスマホの登録を解除しますか？", "Remove this phone?"), isPresented: Binding(
            get: { confirm != nil }, set: { if !$0 { confirm = nil } }), presenting: confirm) { d in
            Button(L("解除", "Remove"), role: .destructive) { model.remove(d) }
            Button(L("キャンセル", "Cancel"), role: .cancel) {}
        } message: { d in
            Text(d.name)
        }
    }

    private func detail(_ d: PairedDevice) -> String {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        let paired = L("登録 ", "Paired ") + f.string(from: d.pairedAt)
        guard let seen = d.lastSeen else { return paired }
        return paired + L("・最後の接続 ", " · last connected ") + f.string(from: seen)
    }
}
