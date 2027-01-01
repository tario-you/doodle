import AppKit
import IOKit.hid
import IOKit.hidsystem

/// A Huion pen tablet, read directly while Doodle is in front, so the tablet covers Doodle's window and not the whole screen.
/// Without Huion's driver macOS offers no such setting. Taking the pen needs no permission; letting go gives it back to macOS.
final class PenTablet {
    /// One report: where the pen is on the tablet (0...1, origin top left) and what it is doing.
    struct Report: Equatable {
        var at: CGPoint
        var pressure: Double
        var tip: Bool

        /// Report 10: a byte of switches, then x, y and pressure, low byte first. nil once the pen leaves the tablet.
        init?(_ b: UnsafeBufferPointer<UInt8>, max: CGSize) {
            guard b.count >= 8, b[0] == 10, b[1] & 0x40 != 0 else { return nil }
            func word(_ i: Int) -> Double { Double(b[i]) + 256 * Double(b[i + 1]) }
            at = CGPoint(x: word(2) / max.width, y: word(4) / max.height)
            pressure = min(word(6) / 8191, 1)
            tip = b[1] & 1 != 0
        }
    }

    var onReport: (Report?) -> Void = { _ in }
    var onTake: () -> Void = {}
    private(set) var aspect: CGFloat = 1.6
    private var extent = CGSize(width: 32_000, height: 20_000)
    private var wanted = false
    private var held: IOHIDDevice?
    private let bytes = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
    private lazy var manager: IOHIDManager = {
        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(m, [kIOHIDVendorIDKey: 0x256C, kIOHIDPrimaryUsagePageKey: kHIDPage_Digitizer,
                                          kIOHIDPrimaryUsageKey: kHIDUsage_Dig_Pen] as CFDictionary)
        let me = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(m, { me, _, _, device in
            Unmanaged<PenTablet>.fromOpaque(me!).takeUnretainedValue().take(device)
        }, me)
        IOHIDManagerRegisterDeviceRemovalCallback(m, { me, _, _, device in
            let pen = Unmanaged<PenTablet>.fromOpaque(me!).takeUnretainedValue()
            if pen.held == device { pen.letGo() }
        }, me)
        return m
    }()

    // MARK: The tablet's own buttons. They type keys, some of them Control and the like, so macOS is told they type nothing.

    private let system = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
    /// Every key and modifier of a keyboard, to none. Only the tablet is told, in every app, until it is unplugged.
    static let silence: [[String: Int]] = (Array(0x04...0xA4) + Array(0xE0...0xE7)).map {
        [kIOHIDKeyboardModifierMappingSrcKey: 0x7_0000_0000 + $0, kIOHIDKeyboardModifierMappingDstKey: 0x7_0000_0000]
    }

    /// Now and, since macOS readies a tablet's keys a moment after it is plugged in, again shortly after.
    func silenceKeys() {
        for wait in [0, 0.5, 2.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [system] in
                for key in (IOHIDEventSystemClientCopyServices(system) as? [IOHIDServiceClient]) ?? []
                where IOHIDServiceClientCopyProperty(key, kIOHIDVendorIDKey as CFString) as? Int == 0x256C
                    && IOHIDServiceClientConformsTo(key, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Keyboard)) != 0 {
                    IOHIDServiceClientSetProperty(key, kIOHIDUserKeyUsageMapKey as CFString, Self.silence as CFArray)
                }
            }
        }
    }

    /// Whether a tablet is there, also while Doodle is not in front and macOS has the pen.
    var pluggedIn: Bool { (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>)?.isEmpty == false }

    /// Takes the pen from macOS, now or when the tablet is plugged in.
    func start() {
        guard !wanted else { return }
        wanted = true
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>)?.first.map(take)
    }

    func stop() {
        guard wanted else { return }
        wanted = false
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        letGo()
    }

    private func take(_ device: IOHIDDevice) {
        silenceKeys()
        guard wanted, held == nil, IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeSeizeDevice)) == kIOReturnSuccess else { return }
        held = device
        func axis(_ usage: Int) -> IOHIDElement? {
            (IOHIDDeviceCopyMatchingElements(device, [kIOHIDElementUsagePageKey: kHIDPage_GenericDesktop,
                                                      kIOHIDElementUsageKey: usage] as CFDictionary, 0) as? [IOHIDElement])?.first
        }
        if let x = axis(kHIDUsage_GD_X), let y = axis(kHIDUsage_GD_Y) {
            let size = CGSize(width: IOHIDElementGetLogicalMax(x), height: IOHIDElementGetLogicalMax(y))
            let inches = CGSize(width: IOHIDElementGetPhysicalMax(x), height: IOHIDElementGetPhysicalMax(y))
            if size.width > 0, size.height > 0 { extent = size }
            if inches.width > 0, inches.height > 0 { aspect = inches.width / inches.height }
        }
        IOHIDDeviceRegisterInputReportCallback(device, bytes, 64, { me, _, _, _, _, bytes, count in
            let pen = Unmanaged<PenTablet>.fromOpaque(me!).takeUnretainedValue()
            pen.onReport(Report(UnsafeBufferPointer(start: bytes, count: count), max: pen.extent))
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        onTake()
    }

    private func letGo() {
        guard let device = held else { return }
        held = nil
        IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        onReport(nil)
    }
}
