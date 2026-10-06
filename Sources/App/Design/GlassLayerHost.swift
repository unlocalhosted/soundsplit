import AppKit
import QuartzCore
import SwiftUI

/// Steady-state renderer for an animating Glass icon: the same cached layer images and the same
/// compositing as `GlassCompositor`, but as Core Animation layers that update themselves from the
/// shared `GlassClock`. A frame is a few dozen layer property writes, with no SwiftUI body
/// evaluation; compositing happens in the render server on the GPU. Used for live level and loops
/// on list-size icons; discrete events and large icons keep the SwiftUI + Metal path.
struct GlassLayerHost: NSViewRepresentable {
    let motion: GlassMotion
    let icon: Icon
    let images: [String: [GlassStage: CGImage]]
    let size: CGFloat
    let scale: CGFloat
    let reduceTransparency: Bool

    /// Every property we drive changes instantly; the motion system owns timing.
    static let noActions: [String: any CAAction] = Dictionary(uniqueKeysWithValues:
        ["opacity", "transform", "locations", "startPoint", "endPoint", "colors", "contents", "bounds", "position", "frame", "sublayers", "mask"].map { ($0, NSNull()) })

    static let debug = ProcessInfo.processInfo.environment["GLASS_CLOCK_DEBUG"] != nil

    func makeNSView(context: Context) -> HostView { HostView() }

    func updateNSView(_ view: HostView, context: Context) {
        view.configure(motion: motion, icon: icon, images: images, size: size, scale: scale, reduceTransparency: reduceTransparency)
    }

    final class HostView: NSView {
        private let root = CALayer()
        private var partLayers: [String: PartLayers] = [:]
        private var builtFor: (icon: Icon, size: CGFloat, scale: CGFloat)?
        private weak var motion: GlassMotion?
        private var parts: [GlassPart] = []
        private var size: CGFloat = 0
        private var reduceTransparency = false

        override init(frame: NSRect) {
            super.init(frame: frame)
            root.isGeometryFlipped = true
            root.masksToBounds = false
            root.actions = GlassLayerHost.noActions
            layer = root          // layer-hosting: AppKit leaves the tree to us
            wantsLayer = true
        }
        required init?(coder: NSCoder) { fatalError("unused") }
        override var isFlipped: Bool { true }

        func configure(motion: GlassMotion, icon: Icon, images: [String: [GlassStage: CGImage]], size: CGFloat, scale: CGFloat, reduceTransparency: Bool) {
            self.motion = motion
            self.size = size
            self.reduceTransparency = reduceTransparency
            parts = icon.glass?.parts ?? []
            if builtFor?.icon != icon || builtFor?.size != size || builtFor?.scale != scale {
                root.sublayers?.forEach { $0.removeFromSuperlayer() }
                partLayers = [:]
                let bounds = CGRect(x: 0, y: 0, width: size, height: size)
                root.frame = bounds
                for part in parts {
                    let p = PartLayers(part: part, images: images[part.id] ?? [:], bounds: bounds, scale: scale)
                    root.addSublayer(p.container)
                    partLayers[part.id] = p
                }
                builtFor = (icon, size, scale)
                if GlassLayerHost.debug { FileHandle.standardError.write(Data("host built \(icon.rawValue) \(size)\n".utf8)) }
            }
            GlassClock.shared.addHandler(self) { [weak self] now in self?.render(at: now) }
            render(at: Date.timeIntervalSinceReferenceDate)   // not GlassClock.now: reading it here would subscribe SwiftUI to every tick
        }

        /// One frame. Updates ride the run loop's implicit transaction, so every icon on a tick
        /// lands in the same commit; implicit animations are off via each layer's `actions`.
        private func render(at now: Double) {
            guard let motion, window != nil else { return }
            let pose = motion.pose(at: motion.isActive ? now : .greatestFiniteMagnitude)
            let mapper = GlassPoseMapper(icon: motion.icon, pose: pose)
            let frost = reduceTransparency ? max(pose.frost, 0.7) : pose.frost
            let k = size / IconGrid.size
            for part in parts { partLayers[part.id]?.apply(mapper.state(for: part, frost: frost, k: k), size: size) }
        }
    }

    /// One part's layer stack, in the same order the Canvas compositor draws it.
    @MainActor final class PartLayers {
        let container = CALayer()
        private var stages: [GlassStage: CALayer] = [:]
        private let tintMask = CAGradientLayer()
        private let sweep = CAGradientLayer()
        private let isShadow: Bool
        private let shadowCenterX: CGFloat

        init(part: GlassPart, images: [GlassStage: CGImage], bounds: CGRect, scale: CGFloat) {
            container.anchorPoint = .zero
            container.frame = bounds
            container.actions = GlassLayerHost.noActions
            tintMask.actions = GlassLayerHost.noActions
            sweep.actions = GlassLayerHost.noActions
            isShadow = images[.shadow] != nil
            let box = part.layers.first?.gridPath.boundingRect ?? .zero
            shadowCenterX = box.midX * bounds.width / IconGrid.size
            let order: [GlassStage] = isShadow ? [.shadow, .shadowFar, .caustic] : [.base, .seen, .seenFrost, .tint, .milk, .clip, .top]
            for stage in order {
                guard let image = images[stage] else { continue }
                let l = CALayer()
                l.actions = GlassLayerHost.noActions
                l.frame = bounds
                l.contents = image
                l.contentsScale = scale
                l.contentsGravity = .resize
                if stage == .clip {
                    // The clip image only masks the sweep highlight.
                    sweep.frame = bounds
                    sweep.startPoint = CGPoint(x: 0, y: 0.5); sweep.endPoint = CGPoint(x: 1, y: 0.5)
                    sweep.mask = l
                    sweep.opacity = 0
                    container.addSublayer(sweep)
                    continue
                }
                if stage == .tint {
                    tintMask.frame = bounds
                    tintMask.colors = [NSColor.white.cgColor, NSColor.white.withAlphaComponent(0).cgColor]
                    l.mask = tintMask
                }
                stages[stage] = l
                container.addSublayer(l)
            }
        }

        func apply(_ s: GlassPartState, size: CGFloat) {
            func set(_ stage: GlassStage, _ opacity: Double) { stages[stage]?.opacity = Float(max(0, min(1, opacity))) }
            if isShadow {
                let k = size / IconGrid.size
                let soft = min(1, max(0, (s.shadowBlur / max(k, 0.001) - 0.75) / 1.25))
                container.setAffineTransform(CGAffineTransform(translationX: shadowCenterX, y: 0).scaledBy(x: s.shadowScaleX, y: 1).translatedBy(x: -shadowCenterX, y: 0))
                set(.shadow, s.shadowOpacity * (1 - soft))
                set(.shadowFar, s.shadowOpacity * soft)
                set(.caustic, min(1, s.caustic) * (1 - soft))
                return
            }
            container.setAffineTransform(s.transform)
            container.opacity = Float(max(0, min(1, s.opacity)))
            let f = min(1, max(0, s.frost))
            set(.seen, s.seenOpacity * (1 - f))
            set(.seenFrost, s.seenOpacity * f)
            set(.tint, s.tint)
            set(.milk, s.frost)
            // Backlight fill from the source side.
            let p = min(1, max(0, s.fill)), e = min(1, max(p + 0.0001, s.fill + 0.12))
            tintMask.locations = [NSNumber(value: p), NSNumber(value: e)]
            let x0 = 1.0 / 24, x1 = 23.0 / 24
            tintMask.startPoint = CGPoint(x: s.fillFromTrailing ? x1 : x0, y: 0.5)
            tintMask.endPoint = CGPoint(x: s.fillFromTrailing ? x0 : x1, y: 0.5)
            // The lock's only loop: the highlight drifting across the frost.
            if s.sweep >= 0 {
                let ph = s.sweep, eased = ph < 0.5 ? 4 * ph * ph * ph : 1 - pow(-2 * ph + 2, 3) / 2
                let a = 0.55 * sin(.pi * ph), c = 0.22 + 0.56 * eased
                sweep.colors = [NSColor(white: 1, alpha: 0).cgColor, NSColor(white: 1, alpha: a).cgColor, NSColor(white: 1, alpha: 0).cgColor]
                sweep.locations = [NSNumber(value: c - 0.12), NSNumber(value: c), NSNumber(value: c + 0.1)]
                sweep.opacity = 1
            } else {
                sweep.opacity = 0
            }
        }
    }
}
