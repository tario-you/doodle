import CoreImage.CIFilterBuiltins
import Observation
import SwiftUI

@Observable
final class ToolbarState {
    var ink: Ink = .black
    var size = Ink.defaultSize
    var showSizes = false
    var trackpad = false
    var phone = false
    var showCode = false
    var url: String?
    var failure: String?
    var lag: String?  // one way, phone to Mac
    var canUndo = false
}

struct Toolbar: View {
    @Bindable var state: ToolbarState
    var pick: (Ink) -> Void
    var trackpad: () -> Void
    var phone: () -> Void
    var resize: (Double) -> Void
    var undo: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            tool("rectangle.and.hand.point.up.left", "Draw on the trackpad (T)", on: state.trackpad,
                 label: state.trackpad ? "esc" : nil, action: trackpad)
            tool("iphone", state.phone ? "Phone connected" + (state.lag.map { ": \($0)" } ?? "") : "Draw on your phone", on: state.phone, action: phone)
                .popover(isPresented: $state.showCode, arrowEdge: .top) { PhoneCode(state: state) }
            divider
            ForEach(Array(Ink.pens.enumerated()), id: \.element) { i, ink in swatch(ink, key: i + 1) }
            tool("eraser", "Eraser (E)", on: state.ink == .eraser) { pick(.eraser) }
            divider
            sizeDot(state.size, on: false, help: "Line width ([ and ])") { state.showSizes.toggle() }
                .popover(isPresented: $state.showSizes, arrowEdge: .top) {
                    HStack(spacing: 2) {
                        ForEach(Ink.sizes, id: \.self) { size in
                            sizeDot(size, on: size == state.size, help: "Width \(Int(size))") {
                                resize(size)
                                state.showSizes = false
                            }
                        }
                    }
                    .padding(8)
                }
            tool("arrow.uturn.backward", "Undo (⌘Z)", on: false, action: undo)
                .disabled(!state.canUndo)
        }
        .padding(5)
        .glassEffect(.regular, in: .capsule)
        .padding(24)
    }

    private var divider: some View {
        Capsule().fill(.primary.opacity(0.12)).frame(width: 1, height: 18).padding(.horizontal, 6)
    }

    private func tool(_ symbol: String, _ help: String, on: Bool, label: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 15, weight: .medium))
                if let label { Text(label).font(.system(size: 12, weight: .medium)) }
            }
            .padding(.horizontal, label == nil ? 0 : 11)
            .frame(minWidth: 34, minHeight: 34)
            .foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .background(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.clear), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func sizeDot(_ size: Double, on: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Capsule().fill(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .frame(width: 18, height: size)
                .frame(width: 34, height: 34)
                .background(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.clear), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func swatch(_ ink: Ink, key: Int) -> some View {
        let on = state.ink == ink
        return Button { pick(ink) } label: {
            Circle().fill(Swatch(ink: ink))
                .frame(width: on ? 14 : 18, height: on ? 14 : 18)
                .overlay { if on { Circle().stroke(Swatch(ink: ink), lineWidth: 2).frame(width: 22, height: 22) } }
                .frame(width: 34, height: 34)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help("\(ink.name) (\(key))")
        .accessibilityLabel(ink.name)
        .accessibilityAddTraits(on ? .isSelected : [])
        .animation(.snappy(duration: 0.18), value: on)
    }
}

private struct Swatch: ShapeStyle {
    var ink: Ink
    func resolve(in environment: EnvironmentValues) -> some ShapeStyle {
        Color(nsColor: ink.color(dark: environment.colorScheme == .dark))
    }
}

private struct PhoneCode: View {
    var state: ToolbarState

    var body: some View {
        VStack(spacing: 14) {
            if let url = state.url, let code = Self.code(url) {
                Image(nsImage: code).interpolation(.none).resizable().frame(width: 176, height: 176)
                    .padding(12).background(.white, in: .rect(cornerRadius: 14))
                    .accessibilityLabel("Code to open Doodle on your phone")
                Text(state.phone ? state.lag ?? "Connected" : "Scan with your phone’s camera\non the same Wi-Fi")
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
