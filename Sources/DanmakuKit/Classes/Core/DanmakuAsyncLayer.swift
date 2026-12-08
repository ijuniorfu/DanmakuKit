//
//  DanmakuAsyncLayer.swift
//  DanmakuKit
//
//  Created by Q YiZhong on 2020/8/16.
//

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// A counter that cancels drawings in flight: every redraw raises it, and a drawing that sees a value other than the one
/// it started with is outdated. Read from the drawing queues and raised on the main thread, so it is locked.
final class Sentinel {

    private let lock = NSLock()

    private var value: Int32 = 0

    public func getValue() -> Int32 {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    public func increase() {
        lock.lock()
        value &+= 1
        lock.unlock()
    }

}

/// The bitmap a danmaku is drawn into.
public enum DanmakuBitmapFormat {
    /// 8 bits per component, sRGB.
    case standard
    /// 16-bit float components in extended linear sRGB, for content brighter than SDR white (colours above 1).
    case extendedRange
}

/// One drawing of a layer, prepared on the main thread and run on a drawing queue. Whatever `draw` and `finish` need is
/// captured when the task is made, so the drawing never reads state the main thread may change meanwhile.
public struct DanmakuDisplayTask {

    public var format: DanmakuBitmapFormat

    public var draw: (_ context: CGContext, _ size: CGSize, _ isCancelled: () -> Bool) -> Void

    /// Applied to the finished image on the drawing queue (to tag its headroom, say).
    public var finish: ((CGImage) -> CGImage)?

    public init(format: DanmakuBitmapFormat = .standard,
                draw: @escaping (_ context: CGContext, _ size: CGSize, _ isCancelled: () -> Bool) -> Void,
                finish: ((CGImage) -> CGImage)? = nil) {
        self.format = format
        self.draw = draw
        self.finish = finish
    }

}

public class DanmakuAsyncLayer: CALayer {

    /// When true, it is drawn asynchronously and is ture by default.
    public var displayAsync = true

    public var willDisplay: ((_ layer: DanmakuAsyncLayer) -> Void)?

    /// Draws the layer when `makeDisplayTask` is not set.
    public var displaying: ((_ context: CGContext, _ size: CGSize, _ isCancelled:(() -> Bool)) -> Void)?

    /// Called on the main thread at each drawing; wins over `displaying`.
    public var makeDisplayTask: (() -> DanmakuDisplayTask?)?

    public var didDisplay: ((_ layer: DanmakuAsyncLayer, _ finished: Bool) -> Void)?

    /// The number of queues to draw the danmaku. Each is serial; a few keep up with any screenful of danmaku, more only
    /// add threads that compete with the app's own work.
    public static var drawDanmakuQueueCount = min(4, max(1, ProcessInfo.processInfo.activeProcessorCount)) {
        didSet {
            guard drawDanmakuQueueCount != oldValue else { return }
            pool = nil
        }
    }

    /// The quality of service of the drawing queues: below the UI's, as a danmaku is drawn while it is still off screen
    /// or before its first frame.
    public static var drawDanmakuQueueQoS: DispatchQoS = .userInitiated {
        didSet { pool = nil }
    }

    private let sentinel = Sentinel()

    private static var pool: DanmakuQueuePool?

    override init() {
        super.init()
        #if os(macOS)
        contentsScale = NSScreen.main?.backingScaleFactor ?? 1.0
        #else
        contentsScale = UIScreen.main.scale
        #endif
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    deinit {
        sentinel.increase()
    }

    public override func setNeedsDisplay() {
        sentinel.increase()
        super.setNeedsDisplay()
    }

    public override func display() {
        display(isAsync: displayAsync)
    }

    private func currentTask() -> DanmakuDisplayTask? {
        if let makeDisplayTask = makeDisplayTask {
            return makeDisplayTask()
        }
        guard let displaying = displaying else { return nil }
        return DanmakuDisplayTask(draw: displaying)
    }

    private func display(isAsync: Bool) {
        guard bounds.size.width > 0, bounds.size.height > 0, let task = currentTask() else {
            sentinel.increase()
            willDisplay?(self)
            contents = nil
            didDisplay?(self, true)
            return
        }

        let size = bounds.size
        let scale = contentsScale
        let opaque = isOpaque
        let backgroundColor = (opaque && self.backgroundColor != nil) ? self.backgroundColor : nil

        if isAsync {
            willDisplay?(self)
            let value = sentinel.getValue()
            let sentinel = self.sentinel
            let isCancelled = { () -> Bool in
                return value != sentinel.getValue()
            }
            queue.async {
                guard !isCancelled() else { return }
                let image = DanmakuAsyncLayer.render(task, size: size, scale: scale, opaque: opaque,
                                                     backgroundColor: backgroundColor, isCancelled: isCancelled)
                DispatchQueue.main.async {
                    if isCancelled() || image == nil {
                        self.didDisplay?(self, false)
                    } else {
                        self.contents = image
                        self.didDisplay?(self, true)
                    }
                }
            }
        } else {
            sentinel.increase()
            willDisplay?(self)
            contents = DanmakuAsyncLayer.render(task, size: size, scale: scale, opaque: opaque,
                                                backgroundColor: backgroundColor, isCancelled: { false })
            didDisplay?(self, true)
        }
    }

    /// Draws `task` into a new bitmap. On iOS and tvOS the context is flipped like UIKit's image contexts (origin at the
    /// top left), so drawing code written for them (UIGraphicsPushContext, NSString.draw) works unchanged.
    private static func render(_ task: DanmakuDisplayTask, size: CGSize, scale: CGFloat, opaque: Bool,
                               backgroundColor: CGColor?, isCancelled: () -> Bool) -> CGImage? {
        let width = Int((size.width * scale).rounded(.up))
        let height = Int((size.height * scale).rounded(.up))
        guard width > 0, height > 0,
              let context = makeContext(task.format, width: width, height: height, opaque: opaque) else { return nil }
        #if os(macOS)
        context.scaleBy(x: scale, y: scale)
        #else
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        #endif
        if opaque {
            let rect = CGRect(origin: .zero, size: size)
            context.saveGState()
            if backgroundColor == nil || (backgroundColor?.alpha ?? 0) < 1 {
                context.setFillColor(gray: 1, alpha: 1)
                context.fill(rect)
            }
            if let backgroundColor = backgroundColor {
                context.setFillColor(backgroundColor)
                context.fill(rect)
            }
            context.restoreGState()
        }
        task.draw(context, size, isCancelled)
        guard !isCancelled(), let image = context.makeImage() else { return nil }
        return task.finish?(image) ?? image
    }

    private static func makeContext(_ format: DanmakuBitmapFormat, width: Int, height: Int, opaque: Bool) -> CGContext? {
        switch format {
        case .standard:
            #if os(macOS)
            let space = CGColorSpaceCreateDeviceRGB()
            let info = (opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue
            #else
            // BGRA, the layout Core Animation shows without converting.
            guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
            let info = (opaque ? CGImageAlphaInfo.noneSkipFirst : .premultipliedFirst).rawValue
                | CGBitmapInfo.byteOrder32Little.rawValue
            #endif
            return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                             space: space, bitmapInfo: info)
        case .extendedRange:
            guard let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else { return nil }
            let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue
                | CGBitmapInfo.byteOrder16Little.rawValue
            return CGContext(data: nil, width: width, height: height, bitsPerComponent: 16, bytesPerRow: 0,
                             space: space, bitmapInfo: info)
        }
    }

    /// The shared pool's next queue. The pool is made on first use: before, it was made only when
    /// `drawDanmakuQueueCount` was set, and every layer otherwise made a serial queue of its own, one per danmaku.
    private static func nextQueue() -> DispatchQueue {
        if let pool = pool {
            return pool.queue
        }
        let created = DanmakuQueuePool(name: "com.DanmakuKit.DanmakuAsynclayer", queueCount: drawDanmakuQueueCount,
                                       qos: drawDanmakuQueueQoS)
        pool = created
        return created.queue
    }

    private lazy var queue: DispatchQueue = DanmakuAsyncLayer.nextQueue()

}
