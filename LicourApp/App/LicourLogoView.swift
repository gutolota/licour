import AppKit
import SwiftUI

public enum LicourLogoVariant: Sendable, Equatable {
    case adaptive
    case monochrome
    case iconLight
    case iconDark
    case iconTinted
}

/// Multi-layered 3D "Apple Liquid Glass" procedural emblem for L.I.C.O.U.R.
/// (Layer for Integrated Compatibility Over Unified Runtimes).
/// Adapts across Light Mode, Dark Mode, macOS Accent Colors, Tinted icons, and Monochrome templates.
public struct LicourLogoView: View {
    public var variant: LicourLogoVariant
    public var tint: Color
    public var showContainer: Bool

    @Environment(\.colorScheme) private var colorScheme

    public init(
        variant: LicourLogoVariant = .adaptive,
        tint: Color = .accentColor,
        showContainer: Bool = true
    ) {
        self.variant = variant
        self.tint = tint
        self.showContainer = showContainer
    }

    private var effectiveDark: Bool {
        switch variant {
        case .iconDark, .iconTinted:
            return true
        case .iconLight:
            return false
        case .adaptive, .monochrome:
            return colorScheme == .dark
        }
    }

    private var isTinted: Bool {
        variant == .iconTinted
    }

    private static func loadStudioImage(named name: String) -> NSImage? {
        if let bundleURL = Bundle.main.resourceURL?
            .appendingPathComponent("StudioIcons/\(name).png", isDirectory: false),
           let image = NSImage(contentsOf: bundleURL) {
            return image
        }
        return nil
    }

    private var studioImageName: String {
        if isTinted {
            return "studio-tinted"
        }
        return effectiveDark ? "studio-dark" : "studio-light"
    }

    public var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                if variant == .monochrome {
                    monochromeCanvas
                } else if showContainer, let studioImage = Self.loadStudioImage(named: studioImageName) {
                    let shape = RoundedRectangle(cornerRadius: side * 0.225, style: .continuous)
                    ZStack {
                        Image(nsImage: studioImage)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fill)
                            .frame(width: side, height: side)
                            .scaleEffect(1.16)
                            .offset(y: side * 0.042)

                        if isTinted {
                            Rectangle()
                                .fill(tint.opacity(0.68))
                                .blendMode(.color)
                            Rectangle()
                                .fill(tint.opacity(0.22))
                                .blendMode(.screen)
                        }
                    }
                    .frame(width: side, height: side)
                    .clipShape(shape)
                    .overlay(
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [
                                    .white.opacity(effectiveDark ? 0.30 : 0.85),
                                    (isTinted ? tint : .white).opacity(effectiveDark ? 0.18 : 0.28),
                                    .white.opacity(0.08)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: max(0.9, side * 0.010)
                        )
                    )
                } else {
                    if showContainer {
                        containerView(side: side)
                    }
                    liquidGlassCanvas
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityLabel("L.I.C.O.U.R. Logo")
    }

    // MARK: - Studio Container

    @ViewBuilder
    private func containerView(side: CGFloat) -> some View {
        let radius = side * 0.225
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        if isTinted {
            ZStack {
                shape.fill(
                    RadialGradient(
                        colors: [
                            Color(red: 0.14, green: 0.18, blue: 0.26),
                            Color(red: 0.06, green: 0.08, blue: 0.13),
                            Color(red: 0.03, green: 0.04, blue: 0.07)
                        ],
                        center: UnitPoint(x: 0.50, y: 0.40),
                        startRadius: side * 0.05,
                        endRadius: side * 0.72
                    )
                )
                shape.fill(tint.opacity(0.24))
                shape.fill(
                    RadialGradient(
                        colors: [tint.opacity(0.32), .clear],
                        center: UnitPoint(x: 0.50, y: 0.44),
                        startRadius: 0,
                        endRadius: side * 0.46
                    )
                )
                shape.strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.42), tint.opacity(0.38), .white.opacity(0.12)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: max(1, side * 0.011)
                )
            }
        } else if effectiveDark {
            ZStack {
                shape.fill(
                    RadialGradient(
                        colors: [
                            Color(red: 0.05, green: 0.13, blue: 0.23),
                            Color(red: 0.025, green: 0.065, blue: 0.13),
                            Color(red: 0.015, green: 0.03, blue: 0.065)
                        ],
                        center: UnitPoint(x: 0.50, y: 0.40),
                        startRadius: side * 0.04,
                        endRadius: side * 0.74
                    )
                )
                shape.fill(
                    RadialGradient(
                        colors: [tint.opacity(0.12), .clear],
                        center: UnitPoint(x: 0.50, y: 0.80),
                        startRadius: 0,
                        endRadius: side * 0.42
                    )
                )
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            .white.opacity(0.28),
                            Color(red: 0.45, green: 0.75, blue: 1.0).opacity(0.16),
                            .white.opacity(0.06)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: max(0.9, side * 0.010)
                )
            }
        } else {
            ZStack {
                shape.fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.985, green: 0.992, blue: 1.0),
                            Color(red: 0.925, green: 0.953, blue: 0.988),
                            Color(red: 0.875, green: 0.918, blue: 0.972)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                shape.fill(
                    RadialGradient(
                        colors: [tint.opacity(0.10), .clear],
                        center: UnitPoint(x: 0.50, y: 0.46),
                        startRadius: 0,
                        endRadius: side * 0.55
                    )
                )
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            .white.opacity(0.95),
                            Color(red: 0.68, green: 0.78, blue: 0.90).opacity(0.45)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: max(0.9, side * 0.011)
                )
            }
        }
    }

    // MARK: - 3D Liquid Glass Canvas

    private var liquidGlassCanvas: some View {
        Canvas { context, size in
            let w = min(size.width, size.height)
            let ox = (size.width - w) * 0.5
            let oy = (size.height - w) * 0.5
            let highDetail = w >= 48

            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: ox + x * w, y: oy + y * w)
            }

            func rect(_ x: CGFloat, _ y: CGFloat, _ rw: CGFloat, _ rh: CGFloat) -> CGRect {
                CGRect(x: ox + x * w, y: oy + y * w, width: rw * w, height: rh * w)
            }

            let isDark = effectiveDark
            let isAdaptive = (variant == .adaptive)
            let accentPrimary: Color = isTinted
                ? tint
                : Color(red: 0.06, green: 0.68, blue: 0.98)
            let accentDeep: Color = isTinted
                ? tint.opacity(0.88)
                : Color(red: 0.03, green: 0.21, blue: 0.78)
            let accentBright: Color = isTinted
                ? .white.opacity(0.88)
                : Color(red: 0.44, green: 0.92, blue: 1.0)

            // Key proportions matching studio crystal martini render
            let cx: CGFloat = 0.50
            let rimY: CGFloat = 0.252
            let rimRx: CGFloat = 0.242
            let rimRy: CGFloat = 0.035

            let liqY: CGFloat = 0.304
            let liqRx: CGFloat = 0.204
            let liqRy: CGFloat = 0.028

            let bowlApexY: CGFloat = 0.520
            let footY: CGFloat = 0.798
            let footRx: CGFloat = 0.146
            let footRy: CGFloat = 0.031

            // 1. Caustic floor glow & ambient bowl halo
            drawCausticsAndHalo(
                context: &context,
                w: w,
                p: p,
                rect: rect,
                cx: cx,
                footY: footY,
                footRx: footRx,
                footRy: footRy,
                isDark: isDark,
                accentPrimary: isAdaptive ? tint : accentPrimary,
                accentBright: isAdaptive ? tint.opacity(0.85) : accentBright,
                highDetail: highDetail
            )

            // 2. 3D Crystal Foot with concentric rings + caustic center bead
            drawCrystalFoot(
                context: &context,
                w: w,
                p: p,
                rect: rect,
                cx: cx,
                footY: footY,
                footRx: footRx,
                footRy: footRy,
                isDark: isDark,
                accentPrimary: accentPrimary,
                accentBright: accentBright,
                highDetail: highDetail
            )

            // 3. Sculpted Tapered 3D Stem with multi-stop cylindrical refraction
            drawCrystalStem(
                context: &context,
                w: w,
                p: p,
                cx: cx,
                bowlApexY: bowlApexY,
                footY: footY,
                isDark: isDark,
                accentPrimary: accentPrimary,
                accentBright: accentBright,
                highDetail: highDetail
            )

            // 4. Back Rim & Translucent Glass Bowl Wall Thickness
            let outerBowl = outerBowlPath(p: p, cx: cx, rimY: rimY, rimRx: rimRx, bowlApexY: bowlApexY)
            drawBackBowlAndRim(
                context: &context,
                w: w,
                p: p,
                rect: rect,
                outerBowl: outerBowl,
                cx: cx,
                rimY: rimY,
                rimRx: rimRx,
                rimRy: rimRy,
                isDark: isDark,
                accentBright: accentBright
            )

            // 5. Inset Volumetric 3D Liqueur + Mint Surface Reflection + 3D Meniscus
            drawLiqueurVolume(
                context: &context,
                w: w,
                p: p,
                rect: rect,
                cx: cx,
                liqY: liqY,
                liqRx: liqRx,
                liqRy: liqRy,
                bowlApexY: bowlApexY,
                isDark: isDark,
                isTinted: isTinted,
                isAdaptive: isAdaptive,
                tint: tint,
                accentPrimary: accentPrimary,
                accentDeep: accentDeep,
                accentBright: accentBright,
                highDetail: highDetail
            )

            // 6. Three Serrated Botanical 3D Mint Leaves (with veins & dew when w >= 48)
            drawMintCluster(
                context: &context,
                w: w,
                p: p,
                rect: rect,
                isDark: isDark,
                isTinted: isTinted,
                tint: tint,
                highDetail: highDetail
            )

            // 7. Front Crystal Glass Reflections, Specular Bands & Double-Lip Front Rim
            drawFrontGlassSpecular(
                context: &context,
                w: w,
                p: p,
                rect: rect,
                outerBowl: outerBowl,
                cx: cx,
                rimY: rimY,
                rimRx: rimRx,
                rimRy: rimRy,
                bowlApexY: bowlApexY,
                isDark: isDark,
                accentBright: accentBright,
                highDetail: highDetail
            )
        }
    }

    // MARK: - Layer Helpers

    private func drawCausticsAndHalo(
        context: inout GraphicsContext,
        w: CGFloat,
        p: (CGFloat, CGFloat) -> CGPoint,
        rect: (CGFloat, CGFloat, CGFloat, CGFloat) -> CGRect,
        cx: CGFloat,
        footY: CGFloat,
        footRx: CGFloat,
        footRy: CGFloat,
        isDark: Bool,
        accentPrimary: Color,
        accentBright: Color,
        highDetail: Bool
    ) {
        if highDetail {
            // Soft ambient halo behind crystal bowl
            context.drawLayer { layer in
                layer.addFilter(.blur(radius: w * 0.065))
                let haloRect = rect(cx - 0.25, 0.25, 0.50, 0.30)
                layer.fill(
                    Path(ellipseIn: haloRect),
                    with: .radialGradient(
                        Gradient(colors: [
                            accentPrimary.opacity(isDark ? 0.30 : 0.18),
                            accentBright.opacity(isDark ? 0.12 : 0.06),
                            .clear
                        ]),
                        center: p(cx, 0.40),
                        startRadius: 0,
                        endRadius: w * 0.25
                    )
                )
            }

            // Caustic light rays spread across studio floor beneath crystal foot
            context.drawLayer { layer in
                layer.addFilter(.blur(radius: w * 0.022))

                let floorGlow = rect(cx - footRx * 1.48, footY - 0.015, footRx * 2.96, 0.105)
                layer.fill(
                    Path(ellipseIn: floorGlow),
                    with: .radialGradient(
                        Gradient(colors: [
                            accentPrimary.opacity(isDark ? 0.45 : 0.30),
                            accentBright.opacity(isDark ? 0.18 : 0.12),
                            .clear
                        ]),
                        center: p(cx, footY + 0.02),
                        startRadius: 0,
                        endRadius: w * 0.22
                    )
                )

                // Angled caustic rays right & left like light refracted through the crystal foot
                var rightRay = Path()
                rightRay.move(to: p(cx + 0.02, footY + 0.004))
                rightRay.addLine(to: p(cx + 0.25, footY + 0.030))
                rightRay.addLine(to: p(cx + 0.22, footY + 0.072))
                rightRay.closeSubpath()
                layer.fill(rightRay, with: .color(accentPrimary.opacity(isDark ? 0.24 : 0.16)))

                var leftRay = Path()
                leftRay.move(to: p(cx - 0.02, footY + 0.004))
                leftRay.addLine(to: p(cx - 0.23, footY + 0.028))
                leftRay.addLine(to: p(cx - 0.20, footY + 0.062))
                leftRay.closeSubpath()
                layer.fill(leftRay, with: .color(accentPrimary.opacity(isDark ? 0.18 : 0.12)))

                // Stem pedestal floor reflection directly downward
                let stemReflect = rect(cx - 0.036, footY + 0.020, 0.072, 0.088)
                layer.fill(
                    Path(ellipseIn: stemReflect),
                    with: .linearGradient(
                        Gradient(colors: [
                            .white.opacity(isDark ? 0.12 : 0.18),
                            accentPrimary.opacity(0.08),
                            .clear
                        ]),
                        startPoint: p(cx, footY + 0.02),
                        endPoint: p(cx, footY + 0.11)
                    )
                )
            }
        }

        // Crisp grounded contact shadow beneath glass foot
        let shadowRect = rect(cx - footRx * 1.03, footY - footRy * 0.55 + 0.011, footRx * 2.06, footRy * 2.15)
        context.fill(
            Path(ellipseIn: shadowRect),
            with: .radialGradient(
                Gradient(colors: [
                    Color.black.opacity(isDark ? 0.55 : 0.24),
                    Color.black.opacity(isDark ? 0.20 : 0.08),
                    .clear
                ]),
                center: p(cx, footY + 0.010),
                startRadius: 0,
                endRadius: footRx * w * 1.05
            )
        )
    }

    private func drawCrystalFoot(
        context: inout GraphicsContext,
        w: CGFloat,
        p: (CGFloat, CGFloat) -> CGPoint,
        rect: (CGFloat, CGFloat, CGFloat, CGFloat) -> CGRect,
        cx: CGFloat,
        footY: CGFloat,
        footRx: CGFloat,
        footRy: CGFloat,
        isDark: Bool,
        accentPrimary: Color,
        accentBright: Color,
        highDetail: Bool
    ) {
        // 3D outer glass bevel thickness skirt (lower offset disk)
        let bevelRect = rect(cx - footRx, footY - footRy + 0.008, footRx * 2, footRy * 2)
        context.fill(
            Path(ellipseIn: bevelRect),
            with: .linearGradient(
                Gradient(colors: [
                    isDark ? Color.white.opacity(0.24) : Color(red: 0.45, green: 0.58, blue: 0.74).opacity(0.45),
                    isDark ? accentPrimary.opacity(0.32) : Color(red: 0.25, green: 0.42, blue: 0.65).opacity(0.35),
                    isDark ? Color.white.opacity(0.45) : Color.white.opacity(0.85)
                ]),
                startPoint: p(cx - footRx, footY),
                endPoint: p(cx + footRx, footY + 0.01)
            )
        )

        // Top disk of crystal foot
        let topRect = rect(cx - footRx, footY - footRy, footRx * 2, footRy * 2)
        context.fill(
            Path(ellipseIn: topRect),
            with: .radialGradient(
                Gradient(colors: [
                    accentBright.opacity(isDark ? 0.34 : 0.28),
                    isDark ? Color.white.opacity(0.14) : Color(red: 0.68, green: 0.80, blue: 0.94).opacity(0.34),
                    isDark ? Color(red: 0.10, green: 0.20, blue: 0.34).opacity(0.65) : Color(red: 0.50, green: 0.64, blue: 0.82).opacity(0.30)
                ]),
                center: p(cx, footY - 0.004),
                startRadius: 0,
                endRadius: footRx * w
            )
        )

        // Bright beveled front outer edge
        var frontEdge = Path()
        frontEdge.addArc(
            center: p(cx, footY + 0.002),
            radius: 1,
            startAngle: .degrees(8),
            endAngle: .degrees(172),
            clockwise: false
        )
        let scaledFrontEdge = frontEdge.applying(
            CGAffineTransform(translationX: -p(cx, footY + 0.002).x, y: -p(cx, footY + 0.002).y)
                .scaledBy(x: footRx * w, y: footRy * w)
                .translatedBy(x: p(cx, footY + 0.002).x, y: p(cx, footY + 0.002).y)
        )
        context.stroke(
            scaledFrontEdge,
            with: .linearGradient(
                Gradient(colors: [
                    .white.opacity(0.25),
                    .white.opacity(isDark ? 0.92 : 0.98),
                    accentBright.opacity(0.65),
                    .white.opacity(0.25)
                ]),
                startPoint: p(cx - footRx, footY),
                endPoint: p(cx + footRx, footY)
            ),
            style: StrokeStyle(lineWidth: max(1.1, w * 0.0075), lineCap: .round)
        )

        // Subtle outer crystal circumference
        context.stroke(
            Path(ellipseIn: topRect),
            with: .color(isDark ? .white.opacity(0.45) : Color(red: 0.35, green: 0.48, blue: 0.65).opacity(0.55)),
            lineWidth: max(0.75, w * 0.0042)
        )

        // Concentric inner refraction rings (characteristic crystal foot ripples)
        let ringFactors: [(CGFloat, Double)] = [(0.82, 0.38), (0.62, 0.30), (0.42, 0.44)]
        for (factor, alpha) in ringFactors {
            let rRect = rect(
                cx - footRx * factor,
                footY - footRy * factor * 0.92,
                footRx * 2 * factor,
                footRy * 2 * factor * 0.92
            )
            context.stroke(
                Path(ellipseIn: rRect),
                with: .linearGradient(
                    Gradient(colors: [
                        .white.opacity(alpha * (isDark ? 1.0 : 0.85)),
                        accentBright.opacity(alpha * 0.70),
                        isDark ? .black.opacity(0.35) : Color(red: 0.32, green: 0.46, blue: 0.64).opacity(0.35),
                        .white.opacity(alpha * 0.9)
                    ]),
                    startPoint: p(cx - footRx * factor, footY),
                    endPoint: p(cx + footRx * factor, footY)
                ),
                lineWidth: max(0.6, w * (highDetail ? 0.0045 : 0.006))
            )
        }

        // Signature blue-cyan caustic bead at the foot hub
        let beadRect = rect(cx - 0.025, footY - 0.0085, 0.050, 0.017)
        context.fill(
            Path(ellipseIn: beadRect),
            with: .radialGradient(
                Gradient(colors: [
                    accentBright.opacity(0.95),
                    accentPrimary.opacity(0.88),
                    accentPrimary.opacity(0.10)
                ]),
                center: p(cx, footY),
                startRadius: 0,
                endRadius: w * 0.026
            )
        )
    }

    private func drawCrystalStem(
        context: inout GraphicsContext,
        w: CGFloat,
        p: (CGFloat, CGFloat) -> CGPoint,
        cx: CGFloat,
        bowlApexY: CGFloat,
        footY: CGFloat,
        isDark: Bool,
        accentPrimary: Color,
        accentBright: Color,
        highDetail: Bool
    ) {
        var stem = Path()
        // Sculpted hourglass-to-flared crystal stem silhouette
        stem.move(to: p(cx - 0.036, bowlApexY - 0.006))
        stem.addCurve(
            to: p(cx - 0.017, 0.618),
            control1: p(cx - 0.020, 0.548),
            control2: p(cx - 0.016, 0.576)
        )
        stem.addCurve(
            to: p(cx - 0.070, footY - 0.002),
            control1: p(cx - 0.017, 0.705),
            control2: p(cx - 0.024, 0.775)
        )
        stem.addQuadCurve(
            to: p(cx + 0.070, footY - 0.002),
            control: p(cx, footY + 0.014)
        )
        stem.addCurve(
            to: p(cx + 0.017, 0.618),
            control1: p(cx + 0.024, 0.775),
            control2: p(cx + 0.017, 0.705)
        )
        stem.addCurve(
            to: p(cx + 0.036, bowlApexY - 0.006),
            control1: p(cx + 0.016, 0.576),
            control2: p(cx + 0.020, 0.548)
        )
        stem.closeSubpath()

        // Multi-stop cylindrical refraction inside clipped stem
        context.drawLayer { layer in
            layer.clip(to: stem)

            layer.fill(
                stem,
                with: .linearGradient(
                    Gradient(stops: [
                        .init(color: isDark ? .white.opacity(0.65) : .white.opacity(0.95), location: 0.00),
                        .init(color: isDark ? Color(red: 0.35, green: 0.52, blue: 0.72).opacity(0.32) : Color(red: 0.52, green: 0.66, blue: 0.84).opacity(0.45), location: 0.18),
                        .init(color: isDark ? Color(red: 0.04, green: 0.09, blue: 0.17).opacity(0.88) : Color(red: 0.30, green: 0.43, blue: 0.60).opacity(0.40), location: 0.42),
                        .init(color: accentBright.opacity(isDark ? 0.52 : 0.45), location: 0.54),
                        .init(color: isDark ? Color(red: 0.06, green: 0.14, blue: 0.25).opacity(0.82) : Color(red: 0.44, green: 0.58, blue: 0.75).opacity(0.32), location: 0.76),
                        .init(color: isDark ? .white.opacity(0.75) : .white.opacity(0.95), location: 1.00)
                    ]),
                    startPoint: p(cx - 0.025, 0.62),
                    endPoint: p(cx + 0.025, 0.62)
                )
            )

            // Cyan tint refracted down from bowl into upper collar and base flare
            layer.fill(
                stem,
                with: .linearGradient(
                    Gradient(colors: [
                        accentPrimary.opacity(isDark ? 0.55 : 0.38),
                        .clear,
                        .clear,
                        accentPrimary.opacity(isDark ? 0.32 : 0.22)
                    ]),
                    startPoint: p(cx, bowlApexY),
                    endPoint: p(cx, footY)
                )
            )

            // Crisp internal specular light rod slightly left of axis
            var lightRod = Path()
            lightRod.move(to: p(cx - 0.007, bowlApexY + 0.015))
            lightRod.addCurve(
                to: p(cx - 0.006, 0.635),
                control1: p(cx - 0.005, 0.560),
                control2: p(cx - 0.005, 0.600)
            )
            lightRod.addCurve(
                to: p(cx - 0.014, footY - 0.010),
                control1: p(cx - 0.006, 0.710),
                control2: p(cx - 0.009, 0.760)
            )
            layer.stroke(
                lightRod,
                with: .color(.white.opacity(isDark ? 0.68 : 0.90)),
                style: StrokeStyle(lineWidth: max(0.8, w * 0.0048), lineCap: .round)
            )

            // Signature luminous white/cyan glass collar bead right under the bowl apex
            if highDetail {
                let collarRect = CGRect(
                    x: p(cx - 0.023, bowlApexY + 0.003).x,
                    y: p(cx, bowlApexY + 0.003).y,
                    width: w * 0.046,
                    height: w * 0.016
                )
                layer.fill(
                    Path(ellipseIn: collarRect),
                    with: .radialGradient(
                        Gradient(colors: [
                            .white.opacity(0.95),
                            accentBright.opacity(0.55),
                            .clear
                        ]),
                        center: p(cx, bowlApexY + 0.011),
                        startRadius: 0,
                        endRadius: w * 0.024
                    )
                )
            }
        }

        // Sharp outer silhouette edges on stem
        context.stroke(
            stem,
            with: .linearGradient(
                Gradient(colors: [
                    .white.opacity(isDark ? 0.55 : 0.70),
                    isDark ? Color.white.opacity(0.28) : Color(red: 0.35, green: 0.50, blue: 0.68).opacity(0.55),
                    .white.opacity(isDark ? 0.65 : 0.85)
                ]),
                startPoint: p(cx - 0.03, 0.62),
                endPoint: p(cx + 0.03, 0.62)
            ),
            lineWidth: max(0.8, w * 0.0045)
        )
    }

    private func outerBowlPath(
        p: (CGFloat, CGFloat) -> CGPoint,
        cx: CGFloat,
        rimY: CGFloat,
        rimRx: CGFloat,
        bowlApexY: CGFloat
    ) -> Path {
        var path = Path()
        path.move(to: p(cx - rimRx, rimY + 0.002))
        path.addCurve(
            to: p(cx - 0.036, bowlApexY - 0.008),
            control1: p(cx - rimRx * 0.90, rimY + 0.068),
            control2: p(cx - 0.095, 0.432)
        )
        path.addQuadCurve(
            to: p(cx + 0.036, bowlApexY - 0.008),
            control: p(cx, bowlApexY + 0.017)
        )
        path.addCurve(
            to: p(cx + rimRx, rimY + 0.002),
            control1: p(cx + 0.095, 0.432),
            control2: p(cx + rimRx * 0.90, rimY + 0.068)
        )
        path.closeSubpath()
        return path
    }

    private func drawBackBowlAndRim(
        context: inout GraphicsContext,
        w: CGFloat,
        p: (CGFloat, CGFloat) -> CGPoint,
        rect: (CGFloat, CGFloat, CGFloat, CGFloat) -> CGRect,
        outerBowl: Path,
        cx: CGFloat,
        rimY: CGFloat,
        rimRx: CGFloat,
        rimRy: CGFloat,
        isDark: Bool,
        accentBright: Color
    ) {
        // Translucent crystal back wall tint
        context.fill(
            outerBowl,
            with: .linearGradient(
                Gradient(colors: [
                    isDark ? .white.opacity(0.11) : Color(red: 0.82, green: 0.90, blue: 0.98).opacity(0.38),
                    isDark ? Color(red: 0.25, green: 0.55, blue: 0.85).opacity(0.12) : Color(red: 0.62, green: 0.78, blue: 0.94).opacity(0.24),
                    isDark ? .white.opacity(0.16) : .white.opacity(0.45)
                ]),
                startPoint: p(cx - rimRx, rimY),
                endPoint: p(cx + rimRx, rimY)
            )
        )

        // Back glass rim band (upper arc behind mint & liquid)
        let rimRect = rect(cx - rimRx, rimY - rimRy, rimRx * 2, rimRy * 2)
        context.fill(
            Path(ellipseIn: rimRect),
            with: .linearGradient(
                Gradient(colors: [
                    isDark ? .white.opacity(0.12) : .white.opacity(0.45),
                    isDark ? Color(red: 0.18, green: 0.35, blue: 0.55).opacity(0.14) : Color(red: 0.68, green: 0.82, blue: 0.96).opacity(0.22),
                    isDark ? .white.opacity(0.16) : .white.opacity(0.48)
                ]),
                startPoint: p(cx, rimY - rimRy),
                endPoint: p(cx, rimY + rimRy)
            )
        )

        // Back rim specular arch
        var backRim = Path()
        backRim.move(to: p(cx - rimRx, rimY))
        backRim.addCurve(
            to: p(cx + rimRx, rimY),
            control1: p(cx - rimRx * 0.56, rimY - rimRy * 1.32),
            control2: p(cx + rimRx * 0.56, rimY - rimRy * 1.32)
        )
        context.stroke(
            backRim,
            with: .linearGradient(
                Gradient(colors: [
                    .white.opacity(isDark ? 0.82 : 0.92),
                    isDark ? Color.white.opacity(0.36) : Color(red: 0.42, green: 0.58, blue: 0.78).opacity(0.65),
                    .white.opacity(isDark ? 0.86 : 0.92)
                ]),
                startPoint: p(cx - rimRx, rimY),
                endPoint: p(cx + rimRx, rimY)
            ),
            style: StrokeStyle(lineWidth: max(0.9, w * 0.0062), lineCap: .round)
        )

        // Subtle inner rim thickness ring
        let innerRimRect = rect(cx - rimRx * 0.955, rimY - rimRy * 0.82, rimRx * 1.91, rimRy * 1.64)
        context.stroke(
            Path(ellipseIn: innerRimRect),
            with: .color(accentBright.opacity(isDark ? 0.25 : 0.30)),
            lineWidth: max(0.6, w * 0.0032)
        )
    }

    private func drawLiqueurVolume(
        context: inout GraphicsContext,
        w: CGFloat,
        p: (CGFloat, CGFloat) -> CGPoint,
        rect: (CGFloat, CGFloat, CGFloat, CGFloat) -> CGRect,
        cx: CGFloat,
        liqY: CGFloat,
        liqRx: CGFloat,
        liqRy: CGFloat,
        bowlApexY: CGFloat,
        isDark: Bool,
        isTinted: Bool,
        isAdaptive: Bool,
        tint: Color,
        accentPrimary: Color,
        accentDeep: Color,
        accentBright: Color,
        highDetail: Bool
    ) {
        // Inset liquid body preserving visible outer crystal wall thickness
        var liqBody = Path()
        liqBody.move(to: p(cx - liqRx, liqY))
        liqBody.addCurve(
            to: p(cx - 0.023, bowlApexY - 0.024),
            control1: p(cx - liqRx * 0.86, liqY + 0.068),
            control2: p(cx - 0.080, 0.435)
        )
        liqBody.addQuadCurve(
            to: p(cx + 0.023, bowlApexY - 0.024),
            control: p(cx, bowlApexY - 0.006)
        )
        liqBody.addCurve(
            to: p(cx + liqRx, liqY),
            control1: p(cx + 0.080, 0.435),
            control2: p(cx + liqRx * 0.86, liqY + 0.068)
        )
        liqBody.addCurve(
            to: p(cx - liqRx, liqY),
            control1: p(cx + liqRx * 0.56, liqY - liqRy * 1.32),
            control2: p(cx - liqRx * 0.56, liqY - liqRy * 1.32)
        )
        liqBody.closeSubpath()

        context.drawLayer { layer in
            layer.clip(to: liqBody)

            // 1. Base volumetric sapphire-to-electric-cyan liquid gradient
            layer.fill(
                liqBody,
                with: .linearGradient(
                    Gradient(stops: [
                        .init(color: accentBright.opacity(isDark ? 0.90 : 0.85), location: 0.00),
                        .init(color: accentPrimary, location: 0.34),
                        .init(color: isTinted ? accentDeep : Color(red: 0.03, green: 0.31, blue: 0.85), location: 0.72),
                        .init(color: isTinted ? tint.opacity(0.95) : Color(red: 0.02, green: 0.13, blue: 0.58), location: 1.00)
                    ]),
                    startPoint: p(cx + 0.09, liqY + 0.01),
                    endPoint: p(cx - 0.02, bowlApexY - 0.01)
                )
            )

            // If .adaptive has a custom macOS accent color, softly harmonize the liqueur hue
            if isAdaptive {
                layer.fill(
                    liqBody,
                    with: .linearGradient(
                        Gradient(colors: [
                            tint.opacity(0.42),
                            tint.opacity(0.24),
                            tint.opacity(0.55)
                        ]),
                        startPoint: p(cx, liqY),
                        endPoint: p(cx, bowlApexY)
                    )
                )
            }

            // 2. Radiant right-shoulder cyan refraction bloom
            let rightBloom = rect(cx - 0.04, liqY - 0.01, 0.27, 0.19)
            layer.fill(
                Path(ellipseIn: rightBloom),
                with: .radialGradient(
                    Gradient(stops: [
                        .init(color: (isAdaptive ? tint.opacity(0.55) : accentBright.opacity(isDark ? 0.78 : 0.68)), location: 0.0),
                        .init(color: accentBright.opacity(0.32), location: 0.45),
                        .init(color: .clear, location: 1.0)
                    ]),
                    center: p(cx + 0.095, liqY + 0.075),
                    startRadius: 0,
                    endRadius: w * 0.135
                )
            )

            // 3. Smooth deep sapphire V-apex pool (wide soft gradient, zero hard ring edge)
            layer.fill(
                liqBody,
                with: .radialGradient(
                    Gradient(stops: [
                        .init(color: (isTinted ? Color.black.opacity(0.32) : Color(red: 0.01, green: 0.09, blue: 0.52).opacity(0.78)), location: 0.0),
                        .init(color: (isTinted ? Color.black.opacity(0.14) : Color(red: 0.02, green: 0.16, blue: 0.64).opacity(0.42)), location: 0.42),
                        .init(color: .clear, location: 1.0)
                    ]),
                    center: p(cx, 0.465),
                    startRadius: 0,
                    endRadius: w * 0.145
                )
            )

            // 4. Submerged mint reflection on the liquid surface right under the leaves
            if !isTinted {
                let mintRefl = rect(0.312, liqY - 0.008, 0.132, 0.048)
                layer.fill(
                    Path(ellipseIn: mintRefl),
                    with: .radialGradient(
                        Gradient(colors: [
                            Color(red: 0.16, green: 0.72, blue: 0.46).opacity(0.50),
                            Color(red: 0.10, green: 0.55, blue: 0.58).opacity(0.20),
                            .clear
                        ]),
                        center: p(0.378, liqY + 0.014),
                        startRadius: 0,
                        endRadius: w * 0.068
                    )
                )
            }
        }

        // Top 3D meniscus ellipse (translucent deep cyan water surface instead of opaque white)
        let liqSurfaceRect = rect(cx - liqRx, liqY - liqRy, liqRx * 2, liqRy * 2)
        context.fill(
            Path(ellipseIn: liqSurfaceRect),
            with: .linearGradient(
                Gradient(stops: [
                    .init(color: (isDark ? Color(red: 0.05, green: 0.30, blue: 0.56).opacity(0.65) : Color(red: 0.38, green: 0.78, blue: 0.96).opacity(0.60)), location: 0.0),
                    .init(color: accentBright.opacity(isDark ? 0.58 : 0.62), location: 0.48),
                    .init(color: .white.opacity(isDark ? 0.32 : 0.44), location: 0.68),
                    .init(color: accentPrimary.opacity(0.75), location: 1.0)
                ]),
                startPoint: p(cx, liqY - liqRy),
                endPoint: p(cx, liqY + liqRy)
            )
        )

        // Bright meniscus front & back surface tension rings
        context.stroke(
            Path(ellipseIn: liqSurfaceRect),
            with: .linearGradient(
                Gradient(colors: [
                    .white.opacity(0.45),
                    accentBright.opacity(0.95),
                    .white.opacity(0.72),
                    accentBright.opacity(0.90),
                    .white.opacity(0.42)
                ]),
                startPoint: p(cx - liqRx, liqY),
                endPoint: p(cx + liqRx, liqY)
            ),
            lineWidth: max(0.85, w * 0.0050)
        )

        // Subtle inner liquid ripple highlight on right surface
        if highDetail {
            var ripple = Path()
            ripple.move(to: p(cx - 0.04, liqY + 0.008))
            ripple.addQuadCurve(
                to: p(cx + liqRx * 0.80, liqY + 0.005),
                control: p(cx + liqRx * 0.38, liqY + 0.017)
            )
            context.stroke(
                ripple,
                with: .color(.white.opacity(0.48)),
                style: StrokeStyle(lineWidth: max(0.6, w * 0.0030), lineCap: .round)
            )
        }
    }

    private func drawMintCluster(
        context: inout GraphicsContext,
        w: CGFloat,
        p: (CGFloat, CGFloat) -> CGPoint,
        rect: (CGFloat, CGFloat, CGFloat, CGFloat) -> CGRect,
        isDark: Bool,
        isTinted: Bool,
        tint: Color,
        highDetail: Bool
    ) {
        let leafDark = isTinted
            ? tint.opacity(0.72)
            : Color(red: 0.14, green: 0.46, blue: 0.18)
        let leafMid = isTinted
            ? tint.opacity(0.88)
            : Color(red: 0.26, green: 0.68, blue: 0.24)
        let leafBright = isTinted
            ? Color.white.opacity(0.76)
            : Color(red: 0.56, green: 0.87, blue: 0.34)
        let veinColor = isTinted
            ? Color.white.opacity(0.45)
            : Color(red: 0.78, green: 0.96, blue: 0.62).opacity(0.68)

        // Three botanical mint leaves anchored around the upper-left rim
        struct LeafSpec {
            let base: (CGFloat, CGFloat)
            let tip: (CGFloat, CGFloat)
            let halfWidth: CGFloat
            let serrations: Int
            let curvature: CGFloat
        }

        let leaves: [LeafSpec] = [
            // Back-left tall upright leaf
            LeafSpec(base: (0.406, 0.280), tip: (0.336, 0.168), halfWidth: 0.044, serrations: 7, curvature: -0.008),
            // Back-right serrated leaf angled upward-right
            LeafSpec(base: (0.414, 0.280), tip: (0.482, 0.172), halfWidth: 0.042, serrations: 7, curvature: 0.010),
            // Foreground left leaf leaning gently across the rim
            LeafSpec(base: (0.412, 0.286), tip: (0.312, 0.252), halfWidth: 0.034, serrations: 6, curvature: 0.007)
        ]

        // Soft cast shadow behind leaves onto glass & liquid
        if highDetail {
            context.drawLayer { shadowLayer in
                shadowLayer.addFilter(.blur(radius: w * 0.010))
                let sRect = rect(0.320, 0.240, 0.145, 0.060)
                shadowLayer.fill(
                    Path(ellipseIn: sRect),
                    with: .color(.black.opacity(isDark ? 0.36 : 0.22))
                )
            }
        }

        for (index, spec) in leaves.enumerated() {
            let basePt = p(spec.base.0, spec.base.1)
            let tipPt = p(spec.tip.0, spec.tip.1)
            let leafPath = serratedLeafPath(
                base: basePt,
                tip: tipPt,
                halfWidth: spec.halfWidth * w,
                serrations: spec.serrations,
                curvature: spec.curvature * w
            )

            context.drawLayer { layer in
                layer.clip(to: leafPath)

                // Sunlit left-to-emerald-shadow gradient
                layer.fill(
                    leafPath,
                    with: .linearGradient(
                        Gradient(colors: [
                            leafBright,
                            leafMid,
                            leafDark
                        ]),
                        startPoint: index == 1 ? tipPt : CGPoint(x: tipPt.x - w * 0.02, y: tipPt.y),
                        endPoint: basePt
                    )
                )

                // Subtle submerged teal refraction on base of foreground leaf
                if index == 2 && !isTinted {
                    let subRect = rect(0.365, 0.268, 0.065, 0.035)
                    layer.fill(
                        Path(ellipseIn: subRect),
                        with: .color(Color(red: 0.06, green: 0.45, blue: 0.56).opacity(0.32))
                    )
                }

                // Botanical midrib + angled lateral veins when w >= 48
                if highDetail {
                    let dx = tipPt.x - basePt.x
                    let dy = tipPt.y - basePt.y
                    let len = max(1, hypot(dx, dy))
                    let nx = -dy / len
                    let ny = dx / len

                    var midrib = Path()
                    midrib.move(to: basePt)
                    let midControl = CGPoint(
                        x: (basePt.x + tipPt.x) * 0.5 + nx * spec.curvature * w,
                        y: (basePt.y + tipPt.y) * 0.5 + ny * spec.curvature * w
                    )
                    midrib.addQuadCurve(to: tipPt, control: midControl)
                    layer.stroke(
                        midrib,
                        with: .color(veinColor),
                        style: StrokeStyle(lineWidth: max(0.8, w * 0.0036), lineCap: .round)
                    )

                    // Lateral veins radiating along midrib
                    var veins = Path()
                    for step in 1...5 {
                        let t = CGFloat(step) / 6.2
                        let omt = 1 - t
                        let spine = CGPoint(
                            x: omt * omt * basePt.x + 2 * omt * t * midControl.x + t * t * tipPt.x,
                            y: omt * omt * basePt.y + 2 * omt * t * midControl.y + t * t * tipPt.y
                        )
                        let span = spec.halfWidth * w * sin(t * .pi) * 0.88
                        let forwardX = (dx / len) * span * 0.55
                        let forwardY = (dy / len) * span * 0.55

                        veins.move(to: spine)
                        veins.addLine(to: CGPoint(x: spine.x + nx * span + forwardX, y: spine.y + ny * span + forwardY))
                        veins.move(to: spine)
                        veins.addLine(to: CGPoint(x: spine.x - nx * span + forwardX, y: spine.y - ny * span + forwardY))
                    }
                    layer.stroke(
                        veins,
                        with: .color(veinColor.opacity(0.65)),
                        style: StrokeStyle(lineWidth: max(0.6, w * 0.0022), lineCap: .round)
                    )
                }
            }

            // Crisp botanical leaf edge highlight
            context.stroke(
                leafPath,
                with: .linearGradient(
                    Gradient(colors: [
                        leafBright.opacity(0.85),
                        leafDark.opacity(0.75)
                    ]),
                    startPoint: tipPt,
                    endPoint: basePt
                ),
                lineWidth: max(0.6, w * 0.0026)
            )
        }

        // Tiny glistening water dew droplets on top leaves when w >= 48
        if highDetail {
            let droplets: [(CGFloat, CGFloat, CGFloat)] = [
                (0.362, 0.214, 0.0046),
                (0.376, 0.232, 0.0034),
                (0.438, 0.205, 0.0042),
                (0.452, 0.222, 0.0030),
                (0.368, 0.264, 0.0036)
            ]
            for (dx, dy, dr) in droplets {
                let dropRect = rect(dx - dr, dy - dr, dr * 2, dr * 2)
                context.fill(
                    Path(ellipseIn: dropRect),
                    with: .radialGradient(
                        Gradient(colors: [
                            .white.opacity(0.95),
                            leafBright.opacity(0.45),
                            .black.opacity(0.28)
                        ]),
                        center: p(dx - dr * 0.28, dy - dr * 0.28),
                        startRadius: 0,
                        endRadius: dr * w
                    )
                )
            }
        }
    }

    private func serratedLeafPath(
        base: CGPoint,
        tip: CGPoint,
        halfWidth: CGFloat,
        serrations: Int,
        curvature: CGFloat
    ) -> Path {
        let dx = tip.x - base.x
        let dy = tip.y - base.y
        let len = max(1, hypot(dx, dy))
        let ux = dx / len
        let uy = dy / len
        let nx = -uy
        let ny = ux

        func spinePoint(_ t: CGFloat) -> CGPoint {
            let omt = 1 - t
            let ctrl = CGPoint(x: (base.x + tip.x) * 0.5 + nx * curvature, y: (base.y + tip.y) * 0.5 + ny * curvature)
            return CGPoint(
                x: omt * omt * base.x + 2 * omt * t * ctrl.x + t * t * tip.x,
                y: omt * omt * base.y + 2 * omt * t * ctrl.y + t * t * tip.y
            )
        }

        func envelope(_ t: CGFloat) -> CGFloat {
            // Classic ovate-elliptical mint leaf taper
            sin(pow(t, 0.78) * .pi) * (1.0 - 0.14 * t)
        }

        var path = Path()
        path.move(to: base)

        let steps = max(4, serrations)
        for i in 1...steps {
            let t0 = CGFloat(i - 1) / CGFloat(steps)
            let t1 = CGFloat(i) / CGFloat(steps)
            let tMid = (t0 + t1) * 0.56

            let sMid = spinePoint(tMid)
            let wTooth = halfWidth * envelope(tMid) * (i < steps ? 1.05 : 0.62)
            let pTooth = CGPoint(x: sMid.x + nx * wTooth + ux * halfWidth * 0.10, y: sMid.y + ny * wTooth + uy * halfWidth * 0.10)

            let sNext = spinePoint(t1)
            let wNotch = halfWidth * envelope(t1) * (i < steps ? 0.91 : 0.0)
            let pNotch = CGPoint(x: sNext.x + nx * wNotch, y: sNext.y + ny * wNotch)

            let sCurve = spinePoint((t0 + tMid) * 0.5)
            let wCurve = halfWidth * envelope((t0 + tMid) * 0.5) * 1.08
            let pCtrl = CGPoint(x: sCurve.x + nx * wCurve, y: sCurve.y + ny * wCurve)

            path.addQuadCurve(to: pTooth, control: pCtrl)
            path.addLine(to: pNotch)
        }

        path.addLine(to: tip)

        for i in stride(from: steps, through: 1, by: -1) {
            let t1 = CGFloat(i) / CGFloat(steps)
            let t0 = CGFloat(i - 1) / CGFloat(steps)
            let tMid = (t0 + t1) * 0.56

            let sMid = spinePoint(tMid)
            let wTooth = halfWidth * envelope(tMid) * (i < steps ? 1.05 : 0.62)
            let pTooth = CGPoint(x: sMid.x - nx * wTooth + ux * halfWidth * 0.10, y: sMid.y - ny * wTooth + uy * halfWidth * 0.10)

            let sPrev = spinePoint(t0)
            let wNotch = halfWidth * envelope(t0) * (i > 1 ? 0.91 : 0.0)
            let pNotch = CGPoint(x: sPrev.x - nx * wNotch, y: sPrev.y - ny * wNotch)

            let sCurve = spinePoint((t1 + tMid) * 0.5)
            let wCurve = halfWidth * envelope((t1 + tMid) * 0.5) * 1.08
            let pCtrl = CGPoint(x: sCurve.x - nx * wCurve, y: sCurve.y - ny * wCurve)

            path.addQuadCurve(to: pTooth, control: pCtrl)
            path.addLine(to: pNotch)
        }

        path.closeSubpath()
        return path
    }

    private func drawFrontGlassSpecular(
        context: inout GraphicsContext,
        w: CGFloat,
        p: (CGFloat, CGFloat) -> CGPoint,
        rect: (CGFloat, CGFloat, CGFloat, CGFloat) -> CGRect,
        outerBowl: Path,
        cx: CGFloat,
        rimY: CGFloat,
        rimRx: CGFloat,
        rimRy: CGFloat,
        bowlApexY: CGFloat,
        isDark: Bool,
        accentBright: Color,
        highDetail: Bool
    ) {
        // Specular diagonal glass reflections clipped to bowl
        context.drawLayer { layer in
            layer.clip(to: outerBowl)

            // Left crystal wall internal reflection streak
            var leftHighlight = Path()
            leftHighlight.move(to: p(cx - rimRx * 0.86, rimY + 0.024))
            leftHighlight.addCurve(
                to: p(cx - 0.038, bowlApexY - 0.018),
                control1: p(cx - rimRx * 0.68, 0.360),
                control2: p(cx - 0.092, 0.448)
            )
            leftHighlight.addLine(to: p(cx - 0.052, bowlApexY - 0.020))
            leftHighlight.addCurve(
                to: p(cx - rimRx * 0.94, rimY + 0.018),
                control1: p(cx - 0.114, 0.440),
                control2: p(cx - rimRx * 0.77, 0.354)
            )
            leftHighlight.closeSubpath()
            layer.fill(
                leftHighlight,
                with: .linearGradient(
                    Gradient(colors: [
                        .white.opacity(isDark ? 0.34 : 0.56),
                        .white.opacity(isDark ? 0.14 : 0.24),
                        accentBright.opacity(0.18)
                    ]),
                    startPoint: p(cx - rimRx, rimY),
                    endPoint: p(cx - 0.04, bowlApexY)
                )
            )

            // Right crystal wall crisp studio glint streak
            var rightHighlight = Path()
            rightHighlight.move(to: p(cx + rimRx * 0.88, rimY + 0.022))
            rightHighlight.addCurve(
                to: p(cx + 0.038, bowlApexY - 0.018),
                control1: p(cx + rimRx * 0.70, 0.362),
                control2: p(cx + 0.095, 0.448)
            )
            rightHighlight.addLine(to: p(cx + 0.047, bowlApexY - 0.020))
            rightHighlight.addCurve(
                to: p(cx + rimRx * 0.94, rimY + 0.016),
                control1: p(cx + 0.110, 0.442),
                control2: p(cx + rimRx * 0.77, 0.355)
            )
            rightHighlight.closeSubpath()
            layer.fill(
                rightHighlight,
                with: .linearGradient(
                    Gradient(colors: [
                        .white.opacity(isDark ? 0.42 : 0.65),
                        .white.opacity(isDark ? 0.18 : 0.30),
                        .white.opacity(0.05)
                    ]),
                    startPoint: p(cx + rimRx, rimY),
                    endPoint: p(cx + 0.04, bowlApexY)
                )
            )

            // Front glass sheen curving softly downward from the rim
            if highDetail {
                var centerSheen = Path()
                centerSheen.move(to: p(cx - 0.09, rimY + 0.032))
                centerSheen.addCurve(
                    to: p(cx + 0.01, bowlApexY - 0.025),
                    control1: p(cx - 0.05, 0.380),
                    control2: p(cx - 0.02, 0.445)
                )
                centerSheen.addLine(to: p(cx + 0.025, bowlApexY - 0.025))
                centerSheen.addCurve(
                    to: p(cx - 0.04, rimY + 0.034),
                    control1: p(cx + 0.005, 0.445),
                    control2: p(cx - 0.015, 0.380)
                )
                centerSheen.closeSubpath()
                layer.fill(
                    centerSheen,
                    with: .linearGradient(
                        Gradient(colors: [
                            .white.opacity(isDark ? 0.10 : 0.18),
                            .white.opacity(0.03),
                            .clear
                        ]),
                        startPoint: p(cx, rimY + 0.03),
                        endPoint: p(cx, bowlApexY)
                    )
                )
            }
        }

        // Crisp outer V-bowl glass wall outline (creates clean crystal separation from dark/light backdrop)
        context.stroke(
            outerBowl,
            with: .linearGradient(
                Gradient(colors: [
                    .white.opacity(isDark ? 0.78 : 0.90),
                    isDark ? accentBright.opacity(0.55) : Color(red: 0.36, green: 0.54, blue: 0.76).opacity(0.68),
                    .white.opacity(isDark ? 0.85 : 0.92)
                ]),
                startPoint: p(cx - rimRx, rimY),
                endPoint: p(cx + rimRx, rimY)
            ),
            lineWidth: max(0.85, w * 0.0056)
        )

        // Front lower arc of crystal top rim drawn OVER the submerged leaf base
        var frontOuterRim = Path()
        frontOuterRim.move(to: p(cx - rimRx, rimY))
        frontOuterRim.addCurve(
            to: p(cx + rimRx, rimY),
            control1: p(cx - rimRx * 0.56, rimY + rimRy * 1.32),
            control2: p(cx + rimRx * 0.56, rimY + rimRy * 1.32)
        )
        context.stroke(
            frontOuterRim,
            with: .linearGradient(
                Gradient(colors: [
                    .white.opacity(isDark ? 0.95 : 0.98),
                    accentBright.opacity(isDark ? 0.65 : 0.55),
                    .white.opacity(isDark ? 0.92 : 0.98),
                    accentBright.opacity(isDark ? 0.72 : 0.58),
                    .white.opacity(isDark ? 0.96 : 0.98)
                ]),
                startPoint: p(cx - rimRx, rimY),
                endPoint: p(cx + rimRx, rimY)
            ),
            style: StrokeStyle(lineWidth: max(1.0, w * 0.0072), lineCap: .round)
        )

        // Inner thickness edge along front lip (double-lip crystal rim depth)
        var frontInnerRim = Path()
        let innerRx = rimRx * 0.958
        let innerRy = rimRy * 0.82
        frontInnerRim.move(to: p(cx - innerRx, rimY + 0.002))
        frontInnerRim.addCurve(
            to: p(cx + innerRx, rimY + 0.002),
            control1: p(cx - innerRx * 0.56, rimY + innerRy * 1.32),
            control2: p(cx + innerRx * 0.56, rimY + innerRy * 1.32)
        )
        context.stroke(
            frontInnerRim,
            with: .color(isDark ? .white.opacity(0.45) : Color(red: 0.42, green: 0.58, blue: 0.78).opacity(0.50)),
            style: StrokeStyle(lineWidth: max(0.6, w * 0.0032), lineCap: .round)
        )

        // Soft subtle specular edge glints along crystal lip curvature
        if highDetail {
            for sign in [-1.0 as CGFloat, 1.0] {
                var lipGlint = Path()
                let x0 = cx + sign * (rimRx * 0.92)
                let x1 = cx + sign * (rimRx * 0.65)
                let y0 = rimY + 0.011
                let y1 = rimY + 0.027
                lipGlint.move(to: p(x0, y0))
                lipGlint.addQuadCurve(
                    to: p(x1, y1),
                    control: p(cx + sign * (rimRx * 0.80), rimY + 0.022)
                )
                context.stroke(
                    lipGlint,
                    with: .color(.white.opacity(0.68)),
                    style: StrokeStyle(lineWidth: max(0.7, w * 0.0042), lineCap: .round)
                )
            }
        }
    }

    // MARK: - Monochrome Template Canvas

    private var monochromeCanvas: some View {
        Canvas { context, size in
            let w = min(size.width, size.height)
            let ox = (size.width - w) * 0.5
            let oy = (size.height - w) * 0.5

            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: ox + x * w, y: oy + y * w)
            }

            func rect(_ x: CGFloat, _ y: CGFloat, _ rw: CGFloat, _ rh: CGFloat) -> CGRect {
                CGRect(x: ox + x * w, y: oy + y * w, width: rw * w, height: rh * w)
            }

            let cx: CGFloat = 0.50
            let rimY: CGFloat = 0.252
            let rimRx: CGFloat = 0.242
            let rimRy: CGFloat = 0.035
            let bowlApexY: CGFloat = 0.520
            let footY: CGFloat = 0.798
            let footRx: CGFloat = 0.146
            let footRy: CGFloat = 0.031

            // Outer glass silhouette stroke
            let bowl = outerBowlPath(p: p, cx: cx, rimY: rimY, rimRx: rimRx, bowlApexY: bowlApexY)
            context.stroke(
                bowl,
                with: .foreground,
                style: StrokeStyle(lineWidth: max(1.4, w * 0.022), lineJoin: .round)
            )
            context.stroke(
                Path(ellipseIn: rect(cx - rimRx, rimY - rimRy, rimRx * 2, rimRy * 2)),
                with: .foreground,
                lineWidth: max(1.2, w * 0.018)
            )

            // Liquid cone inside bowl
            var liq = Path()
            liq.move(to: p(cx - 0.184, 0.312))
            liq.addCurve(
                to: p(cx - 0.022, bowlApexY - 0.028),
                control1: p(cx - 0.140, 0.390),
                control2: p(cx - 0.075, 0.442)
            )
            liq.addQuadCurve(to: p(cx + 0.022, bowlApexY - 0.028), control: p(cx, bowlApexY - 0.012))
            liq.addCurve(
                to: p(cx + 0.184, 0.312),
                control1: p(cx + 0.075, 0.442),
                control2: p(cx + 0.140, 0.390)
            )
            liq.closeSubpath()
            context.fill(liq, with: .foreground)

            // Stem + Base
            var stem = Path()
            stem.move(to: p(cx - 0.022, bowlApexY))
            stem.addCurve(to: p(cx - 0.015, 0.62), control1: p(cx - 0.015, 0.55), control2: p(cx - 0.015, 0.58))
            stem.addCurve(to: p(cx - 0.060, footY - 0.005), control1: p(cx - 0.015, 0.71), control2: p(cx - 0.025, 0.77))
            stem.addLine(to: p(cx + 0.060, footY - 0.005))
            stem.addCurve(to: p(cx + 0.015, 0.62), control1: p(cx + 0.025, 0.77), control2: p(cx + 0.015, 0.71))
            stem.addCurve(to: p(cx + 0.022, bowlApexY), control1: p(cx + 0.015, 0.58), control2: p(cx + 0.015, 0.55))
            stem.closeSubpath()
            context.fill(stem, with: .foreground)

            context.stroke(
                Path(ellipseIn: rect(cx - footRx, footY - footRy, footRx * 2, footRy * 2)),
                with: .foreground,
                lineWidth: max(1.4, w * 0.022)
            )

            // 3 mint leaves
            let leafPairs: [((CGFloat, CGFloat), (CGFloat, CGFloat), CGFloat)] = [
                ((0.404, 0.278), (0.326, 0.170), 0.034),
                ((0.414, 0.278), (0.476, 0.168), 0.034),
                ((0.412, 0.285), (0.318, 0.258), 0.026)
            ]
            for (b, t, hw) in leafPairs {
                let leaf = serratedLeafPath(base: p(b.0, b.1), tip: p(t.0, t.1), halfWidth: hw * w, serrations: 6, curvature: 0)
                context.fill(leaf, with: .foreground)
            }
        }
    }
}

// MARK: - Adaptive & HIG Showcase View

struct LicourLogoShowcaseView: View {
    var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 6) {
                Text("L.I.C.O.U.R.")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                Text("Layer for Integrated Compatibility Over Unified Runtimes")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 26) {
                showcaseCard(title: "Light", subtitle: "macOS Light Appearance") {
                    LicourLogoView(variant: .iconLight)
                        .frame(width: 156, height: 156)
                }

                showcaseCard(title: "Dark", subtitle: "macOS Dark Appearance") {
                    LicourLogoView(variant: .iconDark)
                        .frame(width: 156, height: 156)
                }

                showcaseCard(title: "Tinted", subtitle: "macOS Liquid Glass Tint") {
                    LicourLogoView(variant: .iconTinted, tint: .cyan)
                        .frame(width: 156, height: 156)
                }
            }

            Divider()

            HStack(spacing: 26) {
                accentBadge(name: "Blue (Default)", tint: .blue)
                accentBadge(name: "Purple", tint: .purple)
                accentBadge(name: "Pink", tint: .pink)
                accentBadge(name: "Green", tint: .green)
                accentBadge(name: "Amber", tint: .orange)

                VStack(spacing: 8) {
                    LicourLogoView(variant: .monochrome, showContainer: false)
                        .frame(width: 48, height: 48)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 12).fill(.quaternary.opacity(0.5)))
                    Text("Template")
                        .font(.caption.weight(.medium))
                }
            }
        }
        .padding(32)
        .frame(width: 980, height: 560)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func showcaseCard<Content: View>(title: LocalizedStringKey, subtitle: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 10) {
            content()
                .shadow(color: .black.opacity(0.24), radius: 14, y: 7)
            Text(title)
                .font(.headline)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.quaternary.opacity(0.35))
        )
    }

    private func accentBadge(name: LocalizedStringKey, tint: Color) -> some View {
        VStack(spacing: 8) {
            LicourLogoView(variant: .adaptive, tint: tint)
                .frame(width: 64, height: 64)
                .shadow(color: tint.opacity(0.28), radius: 8, y: 4)
            Text(name)
                .font(.caption.weight(.medium))
        }
    }
}
