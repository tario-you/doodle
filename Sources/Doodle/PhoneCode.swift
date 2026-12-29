import CoreImage.CIFilterBuiltins
import Observation
import SwiftUI

@Observable
final class PhoneState {
    var connected = false
    var url: String?
    var failure: String?
    var lag: String?  // one way, phone to Mac
}

struct PhoneCode: View {
    var state: PhoneState

    var body: some View {
        VStack(spacing: 14) {
            if let url = state.url, let code = Self.code(url) {
                Image(nsImage: code).interpolation(.none).resizable().frame(width: 176, height: 176)
                    .padding(12).background(.white, in: .rect(cornerRadius: 14))
                    .accessibilityLabel("Code to open Doodle on your phone")
                Text(state.connected ? state.lag ?? "Connected" : "Scan with your phone’s camera\non the same Wi-Fi")
                    .monospacedDigit()
                    .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize()
            } else {
                Text(state.failure ?? "Connect this Mac to Wi-Fi first")
                    .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(width: 200, height: 80)
            }
        }
        .padding(20)
    }

    static func code(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let image = filter.outputImage, let cg = CIContext().createCGImage(image, from: image.extent) else { return nil }
        return NSImage(cgImage: cg, size: image.extent.size)
    }
}
