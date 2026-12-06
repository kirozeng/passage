import AppKit
import SwiftUI

/// Where a scroll view is and how much there is to scroll. Read from the
/// AppKit scroll view behind a SwiftUI `ScrollView`, on every macOS version.
/// Owners keep it in `@State` without observing it, so only the scroll bar
/// re-renders while scrolling; anything else asks for a threshold crossing.
@MainActor
final class ScrollMetrics: ObservableObject {
    @Published private(set) var offset: CGFloat = 0
    @Published private(set) var content: CGFloat = 0
    @Published private(set) var viewport: CGFloat = 0
    /// Scrolled within the last moment.
    @Published private(set) var active = false

    fileprivate weak var scrollView: NSScrollView?
    private var idle: DispatchWorkItem?
    private var threshold = CGFloat.infinity, past = false, onCross: ((Bool) -> Void)?

    var scrollable: CGFloat { max(0, content - viewport) }

    /// Calls `action` now and whenever the offset crosses `threshold`.
    func track(past threshold: CGFloat, _ action: @escaping (Bool) -> Void) {
        self.threshold = threshold
        onCross = action
        past = offset > threshold
        action(past)
    }

    fileprivate func read() {
        guard let view = scrollView, let document = view.documentView else { return }
        let y = view.contentView.bounds.origin.y, height = document.frame.height, visible = view.contentView.bounds.height
        let moved = abs(y - offset) > 0.5
        if moved { offset = y }
        if abs(height - content) > 0.5 { content = height }
        if abs(visible - viewport) > 0.5 { viewport = visible }
        if moved { poke() }
        if (offset > threshold) != past { past.toggle(); onCross?(past) }
    }

    /// Keeps the bar shown for a moment after the last scroll.
    func poke() {
        if !active { active = true }
        idle?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.active = false }
        idle = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: work)
    }

    func scroll(toFraction fraction: CGFloat) {
        guard let view = scrollView else { return }
        let y = (min(max(fraction, 0), 1) * scrollable).rounded()
        view.contentView.scroll(to: NSPoint(x: view.contentView.bounds.origin.x, y: y))
        view.reflectScrolledClipView(view.contentView)
        read()
    }
}

/// Put inside the scrolled content: finds the enclosing scroll view and
/// reports its movement to `metrics`.
struct ScrollProbe: NSViewRepresentable {
    let metrics: ScrollMetrics

    func makeNSView(context: Context) -> ProbeView { ProbeView(metrics: metrics) }
    func updateNSView(_ view: ProbeView, context: Context) {}

    final class ProbeView: NSView {
        let metrics: ScrollMetrics
        private var observers: [NSObjectProtocol] = []

        init(metrics: ScrollMetrics) { self.metrics = metrics; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard window != nil, let scroll = enclosingScrollView else { return }
            metrics.scrollView = scroll
            scroll.contentView.postsBoundsChangedNotifications = true
            scroll.documentView?.postsFrameChangedNotifications = true
            let metrics = metrics
            let read: (Notification) -> Void = { _ in MainActor.assumeIsolated { metrics.read() } }
            observers.append(NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main, using: read))
            observers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: scroll.contentView, queue: .main, using: read))
            if let document = scroll.documentView {
                observers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: document, queue: .main, using: read))
            }
            DispatchQueue.main.async { metrics.read() }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    }
}

/// A thin bar on the right edge of a long list: appears while scrolling or
/// when the pointer comes near, and can be dragged to move through the list
/// quickly. Clicking the track jumps there.
struct FastScrollBar: View {
    @ObservedObject var metrics: ScrollMetrics
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var dragging = false
    /// Where in the thumb the drag started, so the thumb doesn't jump under the pointer.
    @State private var grab: CGFloat = 0

    private var needed: Bool { metrics.viewport > 0 && metrics.content > metrics.viewport * 1.6 }
    private var shown: Bool { needed && (metrics.active || hovering || dragging) }

    var body: some View {
        GeometryReader { geo in
            let track = geo.size.height
            let thumb = min(track, max(44, track * metrics.viewport / max(metrics.content, 1)))
            let travel = max(track - thumb, 1)
            let progress = metrics.scrollable > 0 ? min(max(metrics.offset / metrics.scrollable, 0), 1) : 0
            let top = travel * progress
            let wide = hovering || dragging
            ZStack(alignment: .top) {
                Capsule().fill(palette.field)
                    .frame(width: 8)
                    .opacity(wide ? 1 : 0)
                Capsule().fill(palette.ink.opacity(dragging ? 0.55 : wide ? 0.42 : 0.28))
                    .frame(width: wide ? 8 : 5, height: thumb)
                    .offset(y: top)
            }
            .frame(width: 22, height: track, alignment: .top)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !dragging {
                            dragging = true
                            let start = value.startLocation.y
                            grab = (start >= top && start <= top + thumb) ? start - top : thumb / 2
                        }
                        metrics.scroll(toFraction: (value.location.y - grab) / travel)
                    }
                    .onEnded { _ in dragging = false; metrics.poke() }
            )
            .onHover { inside in hovering = inside && needed }
            .opacity(shown ? 1 : 0.001)
            .animation(Motion.pick(Motion.fade, reduced: reduceMotion), value: shown)
            .animation(Motion.pick(Motion.snappy, reduced: reduceMotion), value: wide)
        }
        .frame(width: 22)
        .help(L.t("拖动快速浏览", "Drag to move quickly"))
    }
}
