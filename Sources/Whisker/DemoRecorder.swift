#if DEMO
import SwiftUI
import UniformTypeIdentifiers
import WhiskerCore

/// Records the GIFs for the README from the real settings window. Only compiled by `docs/record.sh`.
///
/// Uses a temporary settings file. The pointer in the recordings is drawn; the real one stays free.
final class DemoRecorder {
    private let model: AppModel
    private let window: NSWindow
    private var frames: [(image: CGImage, delay: Double)] = []
    private var pointer = CGPoint(x: 500, y: 600)

    static func run(folder: URL) {
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        NSApp.appearance = NSAppearance(named: .darkAqua)
        if language == "en" {
            DemoRecorder().buttons(folder.appending(path: "buttons.gif"))
            DemoRecorder().scrolling(folder.appending(path: "scrolling.gif"))
            DemoRecorder().apps(folder.appending(path: "apps.gif"))
            DemoRecorder().mice(folder.appending(path: "mice.png"))
        }
        let still = DemoRecorder()
        still.settle()
        still.write(png: folder.appending(path: "language-\(language).png"))
        NSApp.terminate(nil)
    }

    private init() {
        let file = FileManager.default.temporaryDirectory.appending(path: "whisker-demo-\(UUID().uuidString).json")
        model = AppModel(store: ConfigStore(url: file))
        window = NSWindow(contentViewController: NSHostingController(
            rootView: SettingsView(model: model).environment(\.layoutDirection, AppDelegate.layoutDirection)))
        window.title = "Whisker"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.center()
        window.orderFrontRegardless()
        settle(1)
    }

    // MARK: Scenes (coordinates are points from the top left of the window)

    private func buttons(_ url: URL) {
        hold(0.8)
        move(to: CGPoint(x: 280, y: 125))
        act { self.model.isRecording = true }
        hold(1.4)
        let trigger = Trigger(3, .hold)
        act {
            self.model.edited.mappings.insert(.suggested(for: trigger), at: 0)
            self.model.highlighted = trigger
        }
        hold(1.4)
        act { self.model.isRecording = false }
        move(to: CGPoint(x: 494, y: 302))
        hold(0.5)
        act { self.model.set(.action(.system(.showDesktop)), for: trigger) }
        hold(1.2)
        move(to: CGPoint(x: 517, y: 262))
        hold(0.5)
        act {
            self.model.highlighted = nil
            self.model.edited.mappings = Defaults.fullGestures
        }
        hold(2.2)
        write(gif: url)
    }

    private func scrolling(_ url: URL) {
        model.tab = .scrolling
        settle()
        hold(1)
        move(to: CGPoint(x: 390, y: 102))
        act { self.model.edited.scroll.smoothness = .regular }
        hold(0.9)
        move(to: CGPoint(x: 480, y: 102))
        act { self.model.edited.scroll.smoothness = .high }
        hold(0.9)
        move(to: CGPoint(x: 425, y: 143))
        act { self.model.edited.scroll.speed = .medium }
        hold(0.9)
        move(to: CGPoint(x: 514, y: 241))
        act { self.model.edited.scroll.reversed = false }
        hold(1.8)
        write(gif: url)
    }

    private func apps(_ url: URL) {
        model.tab = .apps
        settle()
        hold(1)
        move(to: CGPoint(x: 72, y: 141))
        act { self.model.config.apps = [AppProfile(bundleID: "com.apple.Safari", name: "Safari", behavior: self.model.config.base)] }
        hold(1.2)
        act { self.model.config.apps.append(AppProfile(bundleID: "com.apple.Chess", name: "Chess", behavior: nil)) }
        hold(1.4)
        move(to: CGPoint(x: 253, y: 47))
        act {
            self.model.tab = .scrolling
            self.model.scope = "com.apple.Safari"
        }
        hold(1.4)
        act { self.model.edited.scroll.smoothness = .high }
        hold(1.8)
        write(gif: url)
    }

    private func mice(_ url: URL) {
        // Made-up mice, so recording never changes the real ones.
        model.connectedMice = [.init(id: "demo:1", name: "Desk Mouse"), .init(id: "demo:2", name: "Travel Mouse")]
        var pointer = PointerSettings()
        pointer.speed = 1.41
        pointer.linear = true
        model[mouse: model.connectedMice[0]].pointer = pointer
        model.tab = .mice
        settle()
        write(png: url)
    }

    // MARK: Recording

    private func settle(_ seconds: Double = 0.6) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }
    private func act(_ change: () -> Void) { change(); settle() }
    private func hold(_ seconds: Double) { frames.append((render(snapshot()), seconds)) }

    private func move(to target: CGPoint) {
        let background = snapshot(), start = pointer, steps = 14
        for step in 1...steps {
            let t = Double(step) / Double(steps), eased = t * t * (3 - 2 * t)
            pointer = CGPoint(x: start.x + (target.x - start.x) * eased, y: start.y + (target.y - start.y) * eased)
            frames.append((render(background), 0.04))
        }
    }

    private func snapshot() -> NSBitmapImageRep {
        let view = window.contentView!.superview!
        let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: image)
        return image
    }

    /// Flattens the snapshot onto an opaque background: GIF turns translucent pixels black or white.
    private func render(_ background: NSBitmapImageRep, withPointer: Bool = true) -> CGImage {
        let size = window.frame.size, bounds = CGRect(origin: .zero, size: size)
        let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.interpolationQuality = .high
        context.setFillColor(gray: 0.16, alpha: 1)
        context.fill(bounds)
        context.draw(background.cgImage!, in: bounds)
        if withPointer {
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            let cursor = NSCursor.arrow
            cursor.image.draw(at: NSPoint(x: pointer.x - cursor.hotSpot.x, y: size.height - pointer.y - cursor.image.size.height + cursor.hotSpot.y),
                              from: .zero, operation: .sourceOver, fraction: 1)
        }
        return context.makeImage()!
    }

    private func write(gif url: URL) {
        let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frames.count, nil)!
        CGImageDestinationSetProperties(output, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for frame in frames {
            CGImageDestinationAddImage(output, frame.image, [kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFUnclampedDelayTime: frame.delay, kCGImagePropertyGIFDelayTime: frame.delay]] as CFDictionary)
        }
        CGImageDestinationFinalize(output)
        window.close()
    }

    private func write(png url: URL) {
        let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(output, render(snapshot(), withPointer: false), nil)
        CGImageDestinationFinalize(output)
        window.close()
    }
}
#endif
