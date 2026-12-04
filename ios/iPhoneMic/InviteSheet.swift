import Combine
import CoreImage.CIFilterBuiltins
import SwiftUI

/// Shows a one-time pairing QR code on this (already paired) iPhone, so another iPhone can be
/// added without going to the PC. The PC issues the code (docs/protocol.md §3.3): valid for
/// 5 minutes and for one phone only, exactly like the QR code in the PC's window.
struct InviteSheet: View {
    @EnvironmentObject var mic: MicStreamer
    @Environment(\.dismiss) private var dismiss

    private enum Phase { case loading, ready(UIImage, Date), failed(MicStreamer.InviteError) }
    @State private var phase = Phase.loading
    @State private var now = Date()
    @State private var savedBrightness: CGFloat?
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            ZStack {
                TakomicColor.ink.ignoresSafeArea()
                VStack(spacing: 18) {
                    content
                }
                .padding(24)
            }
            .navigationTitle("別の iPhone を追加")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
        .onAppear(perform: load)
        .onReceive(tick) { now = $0 }
        .onDisappear(perform: restoreBrightness)
        .onChange(of: mic.pairedHost) { _, _ in dismiss() }
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .loading:
            Spacer()
            ProgressView().tint(TakomicColor.kinari)
            Text("PC から QR コードを受け取っています…")
                .font(.footnote).foregroundStyle(TakomicColor.kinari.opacity(0.75))
            Spacer()
        case .ready(let image, let expires):
            let left = max(0, Int(expires.timeIntervalSince(now).rounded(.up)))
            Text("新しい iPhone に App Store から Takomic を入れて、「PC を追加」でこの QR コードを読み取ってください。")
                .font(.callout).foregroundStyle(TakomicColor.kinari)
                .multilineTextAlignment(.center)
            Image(uiImage: image)
                .interpolation(.none).resizable().scaledToFit()
                .padding(14)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .frame(maxWidth: 300)
                .opacity(left > 0 ? 1 : 0.15)
                .accessibilityLabel("ペアリング用の QR コード")
            if left > 0 {
                Text("あと \(left / 60):\(String(format: "%02d", left % 60)) 有効です（1台だけ追加できます）")
                    .font(.footnote.monospacedDigit()).foregroundStyle(TakomicColor.kinari.opacity(0.75))
            } else {
                Text("期限が切れました")
                    .font(.footnote).foregroundStyle(TakomicColor.kinari.opacity(0.75))
            }
            Text("新しい iPhone も、PC と同じ Wi-Fi につないでおきます。")
                .font(.footnote).foregroundStyle(TakomicColor.kinari.opacity(0.6))
                .multilineTextAlignment(.center)
            Spacer(minLength: 0)
            Button("新しい QR コードにする", action: load)
                .buttonStyle(TakomicPrimaryButtonStyle())
        case .failed(let error):
            Spacer()
            Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(TakomicColor.kin)
            Text(message(error))
                .font(.callout).foregroundStyle(TakomicColor.kinari)
                .multilineTextAlignment(.center)
            Spacer()
            Button("もう一度", action: load)
                .buttonStyle(TakomicPrimaryButtonStyle())
        }
    }

    private func message(_ e: MicStreamer.InviteError) -> LocalizedStringKey {
        switch e {
        case .unpaired:
            return "この iPhone は PC から登録を解除されています。PC で QR コードを出して、つなぎ直してください。"
        case .oldHost:
            return "PC の Takomic が古いため、この機能が使えません。PC の Takomic を新しくしてください（0.2.5 以降）。PC のトレイのメニュー「スマホをつなぐ」でも追加できます。"
        case .unreachable:
            return "PC に届きませんでした。PC の Takomic が動いていて、同じ Wi-Fi につながっているか確かめてください。"
        }
    }

    private func load() {
        phase = .loading
        mic.requestInvite { result in
            switch result {
            case .success(let invite):
                if let image = Self.qrImage(invite.uri.absoluteString) {
                    phase = .ready(image, Date().addingTimeInterval(TimeInterval(invite.expiresIn)))
                    brighten()
                } else {
                    phase = .failed(.unreachable)
                }
            case .failure(let e):
                phase = .failed(e)
            }
        }
    }

    // A dim screen is hard for another camera to read: brighten while the code is shown.
    private func brighten() {
        guard savedBrightness == nil, let screen = activeScreen else { return }
        savedBrightness = screen.brightness
        screen.brightness = max(screen.brightness, 0.85)
    }

    private func restoreBrightness() {
        if let b = savedBrightness, let screen = activeScreen { screen.brightness = b }
        savedBrightness = nil
    }

    private var activeScreen: UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
    }

    static func qrImage(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let out = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
