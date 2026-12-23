import AppKit
import IOKit
import IOKit.hid
import IOKit.hidsystem
import WhiskerCore

/// The connected mice, and how fast each moves the pointer. Uses the same settings macOS does; quitting restores them.
final class Mice {
    struct Device: Identifiable, Hashable {
        let id: String
        let name: String
    }
    private static let resolution = "HIDPointerResolution", linear = "HIDUseLinearScalingMouseAcceleration", acceleration = "HIDMouseAcceleration"

    private let client = Mice.makeClient()
    /// What macOS used before us. Kept on disk too, so that a crash can't make our own values look like the original ones.
    private var originals: [UInt64: (resolution: Int, linear: Int)] = [:] { didSet { saveOriginals() } }
    private var notifications: IONotificationPortRef?
    private var onChange: (() -> Void)?

    /// The public, simple client can't see or change the pointer's resolution. The full one isn't in the headers.
    private static func makeClient() -> IOHIDEventSystemClient {
        typealias Create = @convention(c) (CFAllocator?) -> Unmanaged<IOHIDEventSystemClient>?
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "IOHIDEventSystemClientCreate"),
           let client = unsafeBitCast(symbol, to: Create.self)(kCFAllocatorDefault) { return client.takeRetainedValue() }
        return IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
    }

    init() {
        // Registry IDs are only good until the Mac restarts.
        guard let saved = UserDefaults.standard.dictionary(forKey: "pointerOriginals"), saved["boot"] as? String == Self.boot,
              let values = saved["values"] as? [String: [Int]] else { return }
        for (key, value) in values where value.count == 2 { if let id = UInt64(key) { originals[id] = (value[0], value[1]) } }
    }
    private func saveOriginals() {
        guard !originals.isEmpty else { return UserDefaults.standard.removeObject(forKey: "pointerOriginals") }
        let values = originals.reduce(into: [String: [Int]]()) { $0[String($1.key)] = [$1.value.resolution, $1.value.linear] }
        UserDefaults.standard.set(["boot": Self.boot, "values": values], forKey: "pointerOriginals")
    }
    private static let boot: String = {
        var buffer = [CChar](repeating: 0, count: 64), size = 64
        return sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 ? String(cString: buffer) : ""
    }()

    static func id(_ vendor: Int, _ product: Int) -> String { String(format: "%04x:%04x", vendor, product) }

    private func services() -> [(service: IOHIDServiceClient, registry: UInt64, device: Device)] {
        let all = IOHIDEventSystemClientCopyServices(client) as NSArray? as? [AnyObject] ?? []
        return all.compactMap { object in
            let service = object as! IOHIDServiceClient
            // Trackpads also count as pointers, but they are digitizers too.
            guard IOHIDServiceClientConformsTo(service, 1, 2) != 0, IOHIDServiceClientConformsTo(service, 0x0D, 5) == 0,
                  number(service, "Built-In") ?? 0 == 0, let name = IOHIDServiceClientCopyProperty(service, "Product" as CFString) as? String, !name.isEmpty,
                  let registry = IOHIDServiceClientGetRegistryID(service) as? NSNumber else { return nil }
            return (service, registry.uint64Value, Device(id: Self.id(number(service, "VendorID") ?? 0, number(service, "ProductID") ?? 0), name: name))
        }
    }
    private func number(_ service: IOHIDServiceClient, _ key: String) -> Int? {
        (IOHIDServiceClientCopyProperty(service, key as CFString) as? NSNumber)?.intValue
    }

    func devices() -> [Device] {
        var seen: Set<String> = []
        return services().map(\.device).filter { seen.insert($0.id).inserted }.sorted { $0.name < $1.name }
    }

    /// Only touches mice that have settings, or had some from us.
    func apply(_ profiles: [MouseProfile]) {
        for (service, registry, device) in services() {
            let pointer = profiles.first { $0.id == device.id }?.pointer
            guard pointer != nil || originals[registry] != nil else { continue }
            guard let resolution = number(service, Self.resolution) else { continue }
            let original = originals[registry] ?? (resolution, number(service, Self.linear) ?? 0)
            originals[registry] = pointer == nil ? nil : original
            set(service, Self.resolution, pointer.map { $0.resolution(from: original.resolution) } ?? original.resolution)
            set(service, Self.linear, pointer.map { $0.linear ? 1 : 0 } ?? original.linear)
            // macOS builds the new curve when the acceleration is set, even to the same value.
            if let value = number(service, Self.acceleration) { set(service, Self.acceleration, value) }
        }
    }
    private func set(_ service: IOHIDServiceClient, _ key: String, _ value: Int) {
        IOHIDServiceClientSetProperty(service, key as CFString, NSNumber(value: value))
    }

    /// What macOS currently uses, for the self test.
    func state(of id: String) -> (resolution: Int, linear: Int)? {
        services().first { $0.device.id == id }.map { (number($0.service, Self.resolution) ?? 0, number($0.service, Self.linear) ?? 0) }
    }

    /// Calls back on the main queue whenever a device is connected or disconnected.
    func observe(_ change: @escaping () -> Void) {
        onChange = change
        let port = IONotificationPortCreate(kIOMainPortDefault)
        notifications = port
        IONotificationPortSetDispatchQueue(port, .main)
        for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            IOServiceAddMatchingNotification(port, type, IOServiceMatching("IOHIDDevice"), { context, iterator in
                Mice.drain(iterator)
                // The event service appears a moment after the device itself.
                let mice = Unmanaged<Mice>.fromOpaque(context!).takeUnretainedValue()
                for delay in [0.3, 1.5, 4] { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak mice] in mice?.onChange?() } }
            }, Unmanaged.passUnretained(self).toOpaque(), &iterator)
            Self.drain(iterator) // arms the notification
        }
    }
    private static func drain(_ iterator: io_iterator_t) {
        while case let object = IOIteratorNext(iterator), object != 0 { IOObjectRelease(object) }
    }
}

/// Finds the mouse an event came from. Not thread safe; the engine owns it.
struct SenderLookup {
    /// Undocumented: the registry ID of the HID service that sent the event.
    static let field = CGEventField(rawValue: 87)!
    private var cache: [Int64: String?] = [:]

    mutating func mouse(for event: CGEvent) -> String? {
        let sender = event.getIntegerValueField(Self.field)
        guard sender != 0 else { return nil }
        if let known = cache[sender] { return known }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(UInt64(bitPattern: sender)))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        func property(_ key: String) -> Int? {
            (IORegistryEntrySearchCFProperty(service, kIOServicePlane, key as CFString, kCFAllocatorDefault,
                                             IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)) as? NSNumber)?.intValue
        }
        let found = property("VendorID").flatMap { vendor in property("ProductID").map { Mice.id(vendor, $0) } }
        cache[sender] = found
        return found
    }
}

/// Talks to Logitech mice while the user asked for it. Everything except the public functions runs on `thread`.
final class LogitechLink {
    private final class Connection {
        let device: IOHIDDevice
        var slots: [LogitechDevice]
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
        init(_ device: IOHIDDevice, slots: [LogitechDevice]) { self.device = device; self.slots = slots }
        deinit { buffer.deallocate() }
    }
    private let thread = EngineThread()
    private var manager: IOHIDManager?
    private var connections: [Connection] = []
    private var wanted: Set<Int> = []

    /// Called on `thread`.
    var onButton: ((Int, Bool) -> Void)?
    /// Called on the main queue with the extra buttons that were found.
    var onFound: ((Set<Int>) -> Void)?

    /// `nil` leaves Logitech devices alone entirely.
    func use(_ buttons: Set<Int>?) {
        thread.async { [self] in
            guard let buttons else { return stop() }
            wanted = buttons
            if manager == nil { start() } else { each { $0.want(buttons) } }
        }
    }
    /// Mice forget the change when they sleep.
    func restart() { thread.async { [self] in each { [wanted] slot in slot.want(wanted) + slot.start() } } }
    /// Gives the buttons back and waits for it, for quitting.
    func finish() {
        let done = DispatchSemaphore(value: 0)
        thread.async { self.stop(); done.signal() }
        _ = done.wait(timeout: .now() + 1)
    }

    private func start() {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        // The vendor's own channel: directly connected mice, and wireless receivers.
        let matches = [(0xFF43, 0x0202), (0xFF00, 0x0002)].map { [kIOHIDVendorIDKey: 0x046D, kIOHIDDeviceUsagePageKey: $0.0, kIOHIDDeviceUsageKey: $0.1] }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            Unmanaged<LogitechLink>.fromOpaque(context!).takeUnretainedValue().connected(device)
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            let link = Unmanaged<LogitechLink>.fromOpaque(context!).takeUnretainedValue()
            link.connections.removeAll { $0.device === device }
            link.report()
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetCurrent(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = manager
    }

    private func stop() {
        guard let manager else { return }
        each { $0.want([]) }
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetCurrent(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = nil
        connections = []
        report()
    }

    private func connected(_ device: IOHIDDevice) {
        guard !connections.contains(where: { $0.device === device }) else { return }
        let product = (IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? NSNumber)?.intValue ?? 0
        let isReceiver = product & 0xFF00 == 0xC500
        let connection = Connection(device, slots: (isReceiver ? Array(1...6) : [0xFF]).map { LogitechDevice(index: $0) })
        connections.append(connection)
        IOHIDDeviceRegisterInputReportCallback(device, connection.buffer, 64, { context, _, sender, _, id, bytes, length in
            guard let context, let sender else { return }
            let link = Unmanaged<LogitechLink>.fromOpaque(context).takeUnretainedValue()
            var data = Array(UnsafeBufferPointer(start: bytes, count: length))
            if data.first != UInt8(truncatingIfNeeded: id) { data.insert(UInt8(truncatingIfNeeded: id), at: 0) }
            link.received(data, from: sender)
        }, Unmanaged.passUnretained(self).toOpaque())
        for index in connection.slots.indices {
            _ = connection.slots[index].want(wanted)
            send(connection.slots[index].start(), to: connection)
        }
    }

    private func received(_ data: [UInt8], from sender: UnsafeMutableRawPointer) {
        guard let connection = connections.first(where: { Unmanaged.passUnretained($0.device).toOpaque() == sender }) else { return }
        for index in connection.slots.indices {
            let before = connection.slots[index].available
            let result = connection.slots[index].receive(data)
            send(result.send, to: connection)
            result.buttons.forEach { onButton?($0.number, $0.down) }
            if connection.slots[index].available != before { report() }
        }
    }

    private func each(_ change: (inout LogitechDevice) -> [[UInt8]]) {
        for connection in connections { for index in connection.slots.indices { send(change(&connection.slots[index]), to: connection) } }
    }
    private func send(_ reports: [[UInt8]], to connection: Connection) {
        for report in reports { IOHIDDeviceSetReport(connection.device, kIOHIDReportTypeOutput, CFIndex(report[0]), report, report.count) }
    }
    private func report() {
        let found = connections.flatMap(\.slots).reduce(into: Set<Int>()) { $0.formUnion($1.available) }
        DispatchQueue.main.async { self.onFound?(found) }
    }
}

/// Marks where Auto Scroll started.
final class AutoScrollMarker {
    private var panel: NSPanel?

    /// `nil` hides it. Events count from the top of the main screen, AppKit from the bottom.
    func show(at point: CGPoint?) {
        guard let point, let main = NSScreen.screens.first else { panel?.orderOut(nil); return }
        let panel = panel ?? make()
        panel.setFrameOrigin(NSPoint(x: point.x - 14, y: main.frame.maxY - point.y - 14))
        panel.orderFrontRegardless()
    }
    private func make() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 28, height: 28), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let image = NSImageView(image: NSImage(systemSymbolName: "arrow.up.and.down.and.arrow.left.and.right", accessibilityDescription: nil) ?? NSImage())
        image.contentTintColor = .white
        image.frame = NSRect(x: 6, y: 6, width: 16, height: 16)
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 28, height: 28))
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.65).cgColor
        box.layer?.cornerRadius = 14
        box.addSubview(image)
        panel.contentView = box
        self.panel = panel
        return panel
    }
}
