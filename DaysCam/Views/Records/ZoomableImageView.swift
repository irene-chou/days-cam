import SwiftUI
import UIKit

/// The zoom rules of the photo viewer (#788), kept apart from the view so
/// they can be tested.
enum PhotoZoom {
    /// The photo just fits the page.
    static let minimumScale: CGFloat = 1
    /// The furthest a pinch goes.
    static let maximumScale: CGFloat = 4
    /// Where a double tap at 1× lands.
    static let doubleTapScale: CGFloat = 2
    /// The scales VoiceOver's 放大／縮小 step through.
    static let accessibilitySteps: [CGFloat] = [1, 2, 4]
    /// A scale within this of 1× counts as not zoomed, so a pinch that
    /// settles a hair off 1× still pages.
    private static let tolerance: CGFloat = 0.01

    /// `scale` held within 1×–4×, where a pinch settles.
    static func clamped(_ scale: CGFloat) -> CGFloat {
        min(max(scale, minimumScale), maximumScale)
    }

    /// Whether the photo is larger than the page at `scale`.
    static func isZoomed(_ scale: CGFloat) -> Bool {
        scale > minimumScale + tolerance
    }

    /// Where a double tap goes from `scale`: 2× from 1×, back to 1× from
    /// anything larger.
    static func doubleTapTarget(from scale: CGFloat) -> CGFloat {
        isZoomed(scale) ? minimumScale : doubleTapScale
    }

    /// The next step up for VoiceOver's 放大; `scale` itself at the top.
    static func stepUp(from scale: CGFloat) -> CGFloat {
        accessibilitySteps.first { $0 > scale + tolerance } ?? clamped(scale)
    }

    /// The next step down for VoiceOver's 縮小; `scale` itself at 1×.
    static func stepDown(from scale: CGFloat) -> CGFloat {
        accessibilitySteps.last { $0 < scale - tolerance } ?? clamped(scale)
    }

    /// How many times the page's pixels the image is asked for once a zoom
    /// settles at `scale`: the step at or above it, so a small change of
    /// scale does not reload.
    static func detailScale(for scale: CGFloat) -> CGFloat {
        guard isZoomed(scale) else { return minimumScale }
        return accessibilitySteps.first { $0 >= scale - tolerance } ?? maximumScale
    }

    /// The size of an image of `imageSize` fitted inside `bounds`.
    static func fittedSize(for imageSize: CGSize, in bounds: CGSize) -> CGSize {
        guard imageSize.width > 0, imageSize.height > 0, bounds.width > 0, bounds.height > 0 else { return .zero }
        let ratio = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        return CGSize(width: imageSize.width * ratio, height: imageSize.height * ratio)
    }

    /// The part of the photo, in its 1× coordinates, that fills a page of
    /// `bounds` at `scale` with `center` in the middle.
    static func zoomRect(center: CGPoint, bounds: CGSize, scale: CGFloat) -> CGRect {
        let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
        return CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                      width: size.width, height: size.height)
    }
}

/// One page's photo with pinch, double-tap and drag (#788).
///
/// A `UIScrollView` does the zooming: SwiftUI's gestures cannot share a pinch,
/// a drag and the page swipe of the `TabView` around it without fighting over
/// the touches, while a scroll view keeps the photo's edges out of the page
/// and hands the swipe to the pager at 1× by itself.
struct ZoomableImageView: UIViewRepresentable {
    let image: UIImage
    /// Whether `image` is the final one, not the low-resolution stand-in
    /// shown while it loads (#810).
    var isFinal = true
    /// Whether this page is the one on screen; any other page goes back to 1×.
    let isCurrent: Bool
    /// 減少動態效果: the double tap then zooms without animation.
    let reducesMotion: Bool
    /// Called once a zoom ends, with the scale it settled at.
    let onZoomSettled: (CGFloat) -> Void

    func makeUIView(context: Context) -> ZoomingScrollView {
        ZoomingScrollView()
    }

    func updateUIView(_ view: ZoomingScrollView, context: Context) {
        view.reducesMotion = reducesMotion
        view.onZoomSettled = onZoomSettled
        view.setImage(image)
        view.isLowResolution = !isFinal
        if !isCurrent { view.resetZoom(animated: false) }
    }
}

/// The scroll view behind `ZoomableImageView`.
final class ZoomingScrollView: UIScrollView, UIScrollViewDelegate {
    /// The photo; UI tests find it as `photoDetailImage`, its frame growing
    /// with the zoom.
    let imageView = UIImageView()
    var reducesMotion = false
    var onZoomSettled: ((CGFloat) -> Void)?
    /// The photo is the low-resolution stand-in of one still loading (#810):
    /// VoiceOver, and UI tests, read that in the image's value.
    var isLowResolution = false {
        didSet { if isLowResolution != oldValue { updateAccessibilityValue() } }
    }

    /// The bounds the photo was last fitted to.
    private var fittedBounds = CGSize.zero
    /// The pager around this page, which must not page while zoomed.
    private weak var pager: UIScrollView?
    private var locksPager = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        minimumZoomScale = PhotoZoom.minimumScale
        maximumZoomScale = PhotoZoom.maximumScale
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        // The photo's edges never come inside the page; a pinch below 1×
        // still springs back (`bouncesZoom`).
        bounces = false
        decelerationRate = .fast
        clipsToBounds = true
        // The page's own area, for UI tests to pinch inside.
        accessibilityIdentifier = "photoDetailZoomArea"

        imageView.contentMode = .scaleAspectFit
        imageView.isAccessibilityElement = true
        imageView.accessibilityTraits = .image
        imageView.accessibilityIdentifier = "photoDetailImage"
        imageView.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: "放大") { [weak self] _ in self?.step(up: true) ?? false },
            UIAccessibilityCustomAction(name: "縮小") { [weak self] _ in self?.step(up: false) ?? false }
        ]
        addSubview(imageView)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    // MARK: - Image and layout

    /// Shows `image`. One of the same shape, such as the sharper one loaded
    /// after zooming, swaps in where the photo already is; another shape
    /// starts over at 1×.
    func setImage(_ image: UIImage) {
        guard image !== imageView.image else { return }
        let previous = imageView.image?.size
        imageView.image = image
        if let previous, Self.sameShape(previous, image.size) { return }
        fit()
    }

    private static func sameShape(_ first: CGSize, _ second: CGSize) -> Bool {
        guard first.height > 0, second.height > 0 else { return false }
        let ratio = (first.width / first.height) / (second.width / second.height)
        return abs(ratio - 1) < 0.01
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != fittedBounds {
            fit()
        } else {
            centerImage()
        }
        // SwiftUI may switch the pager back on when it updates.
        if locksPager, pager?.isScrollEnabled == true { pager?.isScrollEnabled = false }
    }

    /// Lays the photo out at 1×, fitted and centered.
    private func fit() {
        fittedBounds = bounds.size
        if zoomScale != PhotoZoom.minimumScale { zoomScale = PhotoZoom.minimumScale }
        let size = PhotoZoom.fittedSize(for: imageView.image?.size ?? .zero, in: bounds.size)
        imageView.frame = CGRect(origin: .zero, size: size)
        contentSize = size
        contentOffset = .zero
        centerImage()
        settle()
    }

    /// Keeps a photo smaller than the page in its middle.
    private func centerImage() {
        var frame = imageView.frame
        frame.origin.x = frame.width < bounds.width ? (bounds.width - frame.width) / 2 : 0
        frame.origin.y = frame.height < bounds.height ? (bounds.height - frame.height) / 2 : 0
        if frame.origin != imageView.frame.origin { imageView.frame = frame }
    }

    // MARK: - Zooming

    /// Back to 1×: for a page that is no longer the one on screen.
    func resetZoom(animated: Bool) {
        guard zoomScale != PhotoZoom.minimumScale else { return }
        setZoomScale(PhotoZoom.minimumScale, animated: animated)
        if !animated { settle() }
    }

    /// Zooms to `scale` with `center`, a point of the photo at 1×, in the
    /// middle of the page.
    func zoom(to scale: CGFloat, center: CGPoint, animated: Bool) {
        let target = PhotoZoom.clamped(scale)
        if PhotoZoom.isZoomed(target) {
            zoom(to: PhotoZoom.zoomRect(center: center, bounds: bounds.size, scale: target), animated: animated)
        } else {
            setZoomScale(PhotoZoom.minimumScale, animated: animated)
        }
        if !animated { settle() }
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        zoom(to: PhotoZoom.doubleTapTarget(from: zoomScale), center: recognizer.location(in: imageView),
             animated: !reducesMotion)
    }

    /// VoiceOver's 放大／縮小: one step, around what is in the middle now.
    private func step(up: Bool) -> Bool {
        let target = up ? PhotoZoom.stepUp(from: zoomScale) : PhotoZoom.stepDown(from: zoomScale)
        guard abs(target - zoomScale) > 0.001 else { return false }
        let middle = convert(CGPoint(x: bounds.midX, y: bounds.midY), to: imageView)
        zoom(to: target, center: middle, animated: !reducesMotion)
        return true
    }

    /// A zoom ended: the pager is held while zoomed, VoiceOver hears the
    /// scale, and the page may load a sharper image.
    private func settle() {
        updatePagerLock()
        let scale = PhotoZoom.clamped(zoomScale)
        updateAccessibilityValue()
        // Deferred: this may run inside a SwiftUI update.
        DispatchQueue.main.async { [weak self] in self?.onZoomSettled?(scale) }
    }

    /// The image's value: the scale while zoomed, and that it is a
    /// low-resolution preview while the final image loads.
    private func updateAccessibilityValue() {
        imageView.accessibilityValue = Self.accessibilityValue(scale: PhotoZoom.clamped(zoomScale),
                                                               isLowResolution: isLowResolution)
    }

    /// "2 倍", "低解析度預覽" or both; `nil` for the final image at 1×.
    static func accessibilityValue(scale: CGFloat, isLowResolution: Bool) -> String? {
        var parts: [String] = []
        if PhotoZoom.isZoomed(scale) { parts.append(String(format: "%g 倍", Double((scale * 10).rounded() / 10))) }
        if isLowResolution { parts.append(DisplayImageLoader.lowResolutionValue) }
        return parts.isEmpty ? nil : parts.joined(separator: "，")
    }

    /// While zoomed a sideways drag moves the photo, even at its edge, so the
    /// pager around this page is switched off until the photo is back at 1×.
    private func updatePagerLock() {
        let zoomed = PhotoZoom.isZoomed(zoomScale)
        guard zoomed != locksPager else { return }
        if pager == nil { pager = enclosingScrollView() }
        pager?.isScrollEnabled = !zoomed
        locksPager = zoomed
    }

    private func enclosingScrollView() -> UIScrollView? {
        var ancestor = superview
        while let view = ancestor {
            if let scrollView = view as? UIScrollView { return scrollView }
            ancestor = view.superview
        }
        return nil
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        // Leaving the viewer, or the page being let go, ends the zoom and
        // gives the pager back.
        if newWindow == nil { resetZoom(animated: false) }
    }

    // MARK: - UIScrollViewDelegate

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerImage()
        updatePagerLock()
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        settle()
    }
}
