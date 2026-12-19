import AppKit
import PDFKit

extension ReaderView {
    /// PDFKit draws page content at full resolution but its annotation layers at
    /// 1x and stretches them, so shapes and notes look pixelated. This gives
    /// those layers the same scale as the page. The class name is PDFKit's own;
    /// if it ever changes, annotations are merely soft again.
    func sharpenAnnotations() {
        guard let window, let root = layer else { return }
        let scale = window.backingScaleFactor * scaleFactor
        func walk(_ l: CALayer) {
            if String(describing: type(of: l)) == "PDFPageLayerAnnotationEffect" {
                if abs(l.contentsScale - scale) > 0.01 {
                    l.contentsScale = scale
                    l.setNeedsDisplay()
                }
                return
            }
            l.sublayers?.forEach(walk)
        }
        walk(root)
    }

    /// Layers come and go as pages scroll and annotations change, so check just
    /// before each screen update. Nothing is redrawn unless a scale is wrong.
    func keepAnnotationsSharp() {
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { [weak self] observer, _ in
            guard let self else { return CFRunLoopObserverInvalidate(observer) }
            MainActor.assumeIsolated { self.sharpenAnnotations() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }
}
