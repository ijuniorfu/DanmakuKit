
//
//  DanmakuCell.swift
//  DanmakuKit
//
//  Created by Q YiZhong on 2020/8/16.
//

import Foundation
import QuartzCore
// Use shared platform typealiases
// (see PlatformTypes.swift)

open class DanmakuCell: PlatformView {

    public var model: DanmakuCellModel?
    
    public internal(set) var animationTime: TimeInterval = 0
    
    var animationBeginTime: TimeInterval = 0

    /// Raised each time the cell is shot, so the end of an animation from an earlier shot (a reused cell's) is ignored.
    var shotGeneration = 0

    #if canImport(UIKit)
    public override class var layerClass: AnyClass {
        return DanmakuAsyncLayer.self
    }
    #else
    public override func makeBackingLayer() -> CALayer {
        return DanmakuAsyncLayer()
    }

    public override var wantsLayer: Bool {
        get { return true }
        set { super.wantsLayer = newValue }
    }
    #endif

    public required override init(frame: CGRect) {
        super.init(frame: frame)
        #if os(macOS)
        self.wantsLayer = true
        #endif
        setupLayer()
    }
    
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    /// Overriding this method, you can get the timing before the content rendering.
    open func willDisplay() {}
    
    
    /// Overriding this method to draw danmaku.
    /// - Parameters:
    ///   - context: drawing context
    ///   - size: bounds.size
    ///   - isCancelled: Whether drawing is cancelled
    open func displaying(_ context: CGContext, _ size: CGSize, _ isCancelled: Bool) {}
    
    /// The bitmap `model` is drawn into. Called on the main thread at each drawing.
    open func bitmapFormat(for model: DanmakuCellModel?) -> DanmakuBitmapFormat { .standard }

    /// Overriding this method to draw danmaku from `model`, the cell's model when the drawing began: it runs on a
    /// drawing queue, where `self.model` may already be another one (a reused cell). Calls `displaying(_:_:_:)` by default.
    open func displaying(_ context: CGContext, _ size: CGSize, model: DanmakuCellModel?, isCancelled: () -> Bool) {
        displaying(context, size, isCancelled())
    }

    /// The image drawn for `model`, changed on the drawing queue before it is shown. Returns it unchanged by default.
    open func finishDisplaying(_ image: CGImage, model: DanmakuCellModel?) -> CGImage { image }

    /// Overriding this method, you can get the timing after the content rendering.
    /// - Parameter finished: False if draw is cancelled
    open func didDisplay(_ finished: Bool) {}
    
    /// Overriding this method, you can get th timing of danmaku enter track.
    open func enterTrack() {}
    
    /// Overriding this method, you can get th timing of danmaku leave track.
    open func leaveTrack() {}
    
    /// Decide whether to use asynchronous rendering.
    public var displayAsync = true {
        didSet {
            guard let layer = layer as? DanmakuAsyncLayer else { return }
            layer.displayAsync = displayAsync
        }
    }
    
    /// This method can trigger the rendering process, the content can be re-rendered in the displaying(_:_:_:) method.
    public func redraw() {
        #if os(macOS)
        layer?.setNeedsDisplay()
        #else
        layer.setNeedsDisplay()
        #endif
    }
    
}

extension DanmakuCell {
    
    var realFrame: CGRect {
        #if os(macOS)
        if let presentation = layer?.presentation() {
            return presentation.frame
        } else {
            return frame
        }
        #else
        if let presentation = layer.presentation() {
            return presentation.frame
        } else {
            return frame
        }
        #endif
    }
    
    func setupLayer() {
        guard let layer = layer as? DanmakuAsyncLayer else { return }

        #if os(macOS)
        layer.contentsScale = PlatformScreen.main?.backingScaleFactor ?? 1.0
        #else
        layer.contentsScale = PlatformScreen.main.scale
        #endif
        
        layer.willDisplay = { [weak self] _ in
            guard let strongSelf = self else { return }
            strongSelf.willDisplay()
        }
        
        layer.makeDisplayTask = { [weak self] in
            guard let strongSelf = self else { return nil }
            let model = strongSelf.model
            return DanmakuDisplayTask(
                format: strongSelf.bitmapFormat(for: model),
                draw: { context, size, isCancelled in
                    strongSelf.displaying(context, size, model: model, isCancelled: isCancelled)
                },
                finish: { strongSelf.finishDisplaying($0, model: model) })
        }
        
        layer.didDisplay = { [weak self] (_, finished) in
            guard let strongSelf = self else { return }
            strongSelf.didDisplay(finished)
        }
    }
    
}
