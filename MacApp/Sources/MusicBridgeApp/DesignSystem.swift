import AppKit
import CoreImage
import ImageIO
import SwiftUI

/// Colours for the redesigned window. The interface itself is monochrome;
/// colour comes from album art. Amber is reserved for "needs your decision".
struct Palette {
    let scheme: ColorScheme
    var dark: Bool { scheme == .dark }
    var ink: Color { dark ? Color(white: 0.96) : Color(red: 0.11, green: 0.11, blue: 0.12) }
    var ink2: Color { ink.opacity(dark ? 0.6 : 0.58) }
    var ink3: Color { ink.opacity(dark ? 0.32 : 0.32) }
    var field: Color { dark ? Color.white.opacity(0.08) : Color.black.opacity(0.055) }
    var track: Color { dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08) }
    var line: Color { dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08) }
    var base: Color { dark ? Color(red: 0.055, green: 0.055, blue: 0.063) : Color(red: 0.965, green: 0.96, blue: 0.95) }
    var veil: Color { dark ? Color(red: 0.04, green: 0.04, blue: 0.047).opacity(0.62) : Color(red: 0.965, green: 0.96, blue: 0.95).opacity(0.7) }
    var amber: Color { dark ? Color(red: 1, green: 0.70, blue: 0.25) : Color(red: 0.72, green: 0.43, blue: 0) }
    var button: Color { ink }
    var buttonInk: Color { dark ? Color(white: 0.04) : .white }
    var ambientOpacity: Double { dark ? 0.75 : 0.6 }
    var glowOpacity: Double { dark ? 0.6 : 0.45 }
}

private struct PaletteKey: EnvironmentKey { static let defaultValue = Palette(scheme: .dark) }
extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

/// One motion vocabulary for the whole window.
enum Motion {
    static let spring = Animation.spring(response: 0.45, dampingFraction: 0.86)
    static let snappy = Animation.spring(response: 0.3, dampingFraction: 0.82)
    static let soft = Animation.easeInOut(duration: 0.6)
    static let fade = Animation.easeOut(duration: 0.25)
    static func pick(_ animation: Animation, reduced: Bool) -> Animation { reduced ? .easeInOut(duration: 0.15) : animation }
}

// MARK: Images

/// Downsampled, cached cover thumbnails so the grid stays smooth.
final class CoverCache: @unchecked Sendable {
    static let shared = CoverCache()
    private let cache = NSCache<NSString, NSImage>()

    func cached(_ url: URL, size: Int) -> NSImage? { cache.object(forKey: key(url, size)) }

    func load(_ url: URL, size: Int) async -> NSImage? {
        if let hit = cached(url, size: size) { return hit }
        let image = await Task.detached(priority: .utility) { () -> NSImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceThumbnailMaxPixelSize: size,
                                            kCGImageSourceCreateThumbnailWithTransform: true]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }.value
        if let image { cache.setObject(image, forKey: key(url, size)) }
        return image
    }

    private func key(_ url: URL, _ size: Int) -> NSString { "\(url.path)#\(size)" as NSString }

    private static let context = CIContext(options: [.useSoftwareRenderer: false])

    func cachedBlur(_ url: URL) -> NSImage? { cache.object(forKey: "\(url.path)#blur" as NSString) }

    /// A tiny, pre-blurred and saturated copy with transparent falloff around it.
    /// Drawn scaled up, it reads as a soft glow without any live blur filter.
    /// The cover occupies the middle half of the returned image.
    func blurred(_ url: URL) async -> NSImage? {
        if let hit = cachedBlur(url) { return hit }
        let image = await Task.detached(priority: .utility) { () -> NSImage? in
            let side = 40, canvas = side * 2
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                              kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary)
            else { return nil }
            let placed = CIImage(cgImage: thumb)
                .transformed(by: CGAffineTransform(translationX: CGFloat(canvas - thumb.width) / 2, y: CGFloat(canvas - thumb.height) / 2))
            let output = placed
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.7])
                .applyingGaussianBlur(sigma: 6)
                .cropped(to: CGRect(x: 0, y: 0, width: canvas, height: canvas))
            guard let cg = CoverCache.context.createCGImage(output, from: output.extent) else { return nil }
            return NSImage(cgImage: cg, size: NSSize(width: canvas, height: canvas))
        }.value
        if let image { cache.setObject(image, forKey: "\(url.path)#blur" as NSString) }
        return image
    }
}

/// Soft colour bloom made from a cover; the visible colour sits in the middle half of the frame.
struct CoverBloom: View {
    let url: URL?
    @State private var image: NSImage?
    var body: some View {
        ZStack {
            if let image { Image(nsImage: image).resizable().interpolation(.medium).transition(.opacity) }
        }
        .task(id: url) {
            guard let url else { image = nil; return }
            if let hit = CoverCache.shared.cachedBlur(url) { image = hit; return }
            let loaded = await CoverCache.shared.blurred(url)
            withAnimation(Motion.fade) { image = loaded }
        }
    }
}

struct CoverImage: View {
    let url: URL?
    var size = 480
    /// `.fit` keeps the artwork's own proportions (some covers are portrait).
    var contentMode: ContentMode = .fill
    @State private var image: NSImage?
    @Environment(\.palette) private var palette

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else {
                Rectangle().fill(palette.track)
                Image(systemName: "music.note").font(.system(size: 22, weight: .light)).foregroundStyle(palette.ink3)
            }
        }
        .task(id: url) {
            guard let url else { image = nil; return }
            if let hit = CoverCache.shared.cached(url, size: size) { image = hit; return }
            let loaded = await CoverCache.shared.load(url, size: size)
            withAnimation(Motion.fade) { image = loaded }
        }
    }
}

/// The cut-out iPod photo shipped in the app bundle (see Resources/CREDITS.md).
enum DeviceArt {
    static let silverClassic: NSImage? = {
        if let url = Bundle.main.url(forResource: "ipod-classic-silver", withExtension: "png") { return NSImage(contentsOf: url) }
        return nil
    }()
    /// Screen position inside the photo, as fractions of its size.
    /// The LCD inside the photo's front glass (glass measured at x 53–651, y 56–516 of 707×1200),
    /// inset by the thin black border a real iPod classic has around its display.
    static let screen = CGRect(x: 0.087, y: 0.055, width: 0.826, height: 0.368)
    static let aspect: CGFloat = 707.0 / 1200.0
}

// MARK: Small shared pieces

/// Status dot under each album.
struct SyncMark: View {
    let state: AlbumSyncState
    @Environment(\.palette) private var palette
    var body: some View {
        let filled = state == .onDevice || state == .needsDecision
        let colour: Color = state == .needsDecision ? palette.amber : state == .onDevice ? palette.ink : palette.ink3
        Circle()
            .strokeBorder(colour, lineWidth: filled ? 0 : 1.25)
            .background(Circle().fill(filled ? colour : .clear))
            .frame(width: 7, height: 7)
            .shadow(color: state == .needsDecision ? palette.amber.opacity(0.8) : .clear, radius: 4)
            .animation(Motion.spring, value: state)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var enabled
    var height: CGFloat = 38
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: height > 34 ? 14 : 13, weight: .semibold))
            .foregroundStyle(palette.buttonInk)
            .padding(.horizontal, 20)
            .frame(minHeight: height)
            .background(Capsule().fill(palette.button))
            .shadow(color: .black.opacity(palette.dark ? 0.5 : 0.18), radius: 14, y: 8)
            .opacity(enabled ? 1 : 0.35)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Motion.snappy, value: configuration.isPressed)
    }
}

struct QuietButtonStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12))
            .foregroundStyle(hovering ? palette.ink : palette.ink2)
            .padding(.horizontal, 10).frame(height: 26)
            .background(Capsule().fill(hovering ? palette.field : .clear))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .onHover { inside in withAnimation(Motion.fade) { hovering = inside } }
            .animation(Motion.snappy, value: configuration.isPressed)
    }
}

/// A thin capacity bar: used, pending (marching stripes) and free space.
struct CapacityBar: View {
    let used: Double
    let pending: Double
    var height: CGFloat = 4
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let usedWidth = max(used > 0 ? 3 : 0, geo.size.width * min(1, used))
            let pendingWidth = geo.size.width * min(1 - min(1, used), max(0, pending))
            HStack(spacing: 0) {
                Rectangle().fill(palette.ink.opacity(0.9)).frame(width: usedWidth)
                Stripes(phase: phase).fill(palette.ink2).frame(width: pendingWidth).clipped()
                Spacer(minLength: 0)
            }
            .frame(height: height)
            .background(palette.track)
            .clipShape(Capsule())
            .animation(Motion.spring, value: used)
            .animation(Motion.spring, value: pending)
        }
        .frame(height: height)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) { phase = 1 }
        }
    }
}

private struct Stripes: Shape {
    var phase: CGFloat
    var animatableData: CGFloat { get { phase } set { phase = newValue } }
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let step: CGFloat = 6, offset = phase * step
        var x = -rect.height - step + offset
        while x < rect.width + step {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            path.addLine(to: CGPoint(x: x + rect.height + step / 2, y: rect.minY))
            path.addLine(to: CGPoint(x: x + step / 2, y: rect.maxY))
            path.closeSubpath()
            x += step
        }
        return path
    }
}

/// One line of explanation in a confirmation sheet: an icon, then wrapping text.
struct SheetNote: View {
    let icon: String
    let text: String
    @Environment(\.palette) private var palette
    init(_ icon: String, _ text: String) { self.icon = icon; self.text = text }
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.system(size: 12)).foregroundStyle(palette.ink2).frame(width: 18)
            Text(text).font(.system(size: 12)).foregroundStyle(palette.ink2).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Frosted surface used by sheets, popovers and the link field.
struct Glass: ViewModifier {
    var radius: CGFloat
    @Environment(\.palette) private var palette
    func body(content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.white.opacity(palette.dark ? 0.12 : 0.5), lineWidth: 0.5))
    }
}
extension View {
    func glass(_ radius: CGFloat) -> some View { modifier(Glass(radius: radius)) }
}

// MARK: Floating pills

/// The one look for everything that floats over the library: notices and
/// the selection bar share height, radius, width and shadow, sit centred
/// at the bottom of the library column and stack instead of overlapping.
enum FloatingPill {
    static let height: CGFloat = 54
    static let maxWidth: CGFloat = 520
    static let spacing: CGFloat = 10
    static let bottomInset: CGFloat = 28
    static let transition = AnyTransition.move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.96, anchor: .bottom))
}

extension View {
    func floatingPill() -> some View {
        self
            .padding(.leading, 20).padding(.trailing, 10)
            .frame(minHeight: FloatingPill.height)
            .glass(FloatingPill.height / 2)
            .shadow(color: .black.opacity(0.25), radius: 24, y: 10)
            .frame(maxWidth: FloatingPill.maxWidth)
    }
}
