import AppKit

/// Keeps monochrome primitives system-tintable without making the status
/// button's colored CALayer part of a template-image compositing group.
@MainActor
final class StatusBarTemplateImagePresenter {
    private var imageView: NSImageView?
    private var presentedCGImage: CGImage?
    private var presentedFrame: CGRect?

    private(set) var contentsUpdateCount = 0

    var currentContentFrame: CGRect? { imageView?.frame }
    var presentedImageForDiagnostics: CGImage? { presentedCGImage }

    func display(_ image: NSImage, in host: NSView, contentSize: CGSize) {
        let view = ensureImageView(in: host)
        let frame = StatusIconGeometry.contentFrame(in: host.bounds, contentSize: contentSize)
        view.image = image
        view.frame = frame
        presentedCGImage = nil
        presentedFrame = frame
        contentsUpdateCount += 1
    }

    func display(templateCGImage: CGImage, in host: NSView, contentSize: CGSize) {
        guard contentSize.width.isFinite, contentSize.height.isFinite,
              contentSize.width > 0, contentSize.height > 0
        else { return }
        let installedNewView = imageView?.superview !== host
        let view = ensureImageView(in: host)
        let frame = StatusIconGeometry.contentFrame(in: host.bounds, contentSize: contentSize)
        let frameChanged = installedNewView
            || presentedFrame != frame
            || !Self.framesMatch(view.frame, frame)
        let contentsChanged = installedNewView
            || (presentedCGImage.map { $0 !== templateCGImage } ?? true)
        guard frameChanged || contentsChanged else { return }
        if contentsChanged {
            let image = NSImage(cgImage: templateCGImage, size: contentSize)
            image.isTemplate = true
            view.image = image
            presentedCGImage = templateCGImage
            contentsUpdateCount += 1
        }
        if frameChanged {
            view.frame = frame
            presentedFrame = frame
        }
    }

    func clear() {
        imageView?.removeFromSuperview()
        imageView = nil
        presentedCGImage = nil
        presentedFrame = nil
    }

    private func ensureImageView(in host: NSView) -> NSImageView {
        if let existing = imageView, existing.superview === host {
            return existing
        }
        clear()
        let view = StatusBarTemplateImageView()
        view.imageScaling = .scaleNone
        view.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        view.setAccessibilityElement(false)
        host.addSubview(view)
        imageView = view
        return view
    }

    private static func framesMatch(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.minX - rhs.minX) <= 0.01 && abs(lhs.minY - rhs.minY) <= 0.01
            && abs(lhs.width - rhs.width) <= 0.01 && abs(lhs.height - rhs.height) <= 0.01
    }
}

private final class StatusBarTemplateImageView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
