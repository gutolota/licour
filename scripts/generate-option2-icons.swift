import AppKit
import Foundation
import SwiftUI

struct StudioSquircleIconView: View {
    let image: NSImage
    let isLight: Bool
    let tintColor: Color?
    let canvasSize: CGFloat
    let scale: CGFloat
    let offsetYRatio: CGFloat

    init(
        image: NSImage,
        isLight: Bool,
        tintColor: Color? = nil,
        canvasSize: CGFloat,
        scale: CGFloat = 1.16,
        offsetYRatio: CGFloat = 0.042
    ) {
        self.image = image
        self.isLight = isLight
        self.tintColor = tintColor
        self.canvasSize = canvasSize
        self.scale = scale
        self.offsetYRatio = offsetYRatio
    }

    var body: some View {
        let squircleSize = canvasSize * (824.0 / 1024.0)
        let cornerRadius = squircleSize * 0.225
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        ZStack {
            Color.clear

            ZStack {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: squircleSize, height: squircleSize)
                    .scaleEffect(scale)
                    .offset(y: squircleSize * offsetYRatio)

                if let tint = tintColor {
                    Rectangle()
                        .fill(tint.opacity(0.68))
                        .blendMode(.color)
                    Rectangle()
                        .fill(tint.opacity(0.22))
                        .blendMode(.screen)
                }
            }
            .frame(width: squircleSize, height: squircleSize)
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            .white.opacity(isLight ? 0.85 : 0.30),
                            (tintColor ?? .white).opacity(isLight ? 0.28 : 0.18),
                            .white.opacity(0.08)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: max(1.0, squircleSize * 0.010)
                )
            )
            .shadow(
                color: Color.black.opacity(isLight ? 0.20 : 0.44),
                radius: canvasSize * 0.022,
                x: 0,
                y: canvasSize * 0.014
            )
        }
        .frame(width: canvasSize, height: canvasSize)
    }
}

struct Option2ShowcaseView: View {
    let darkImage: NSImage
    let lightImage: NSImage
    let tintedImage: NSImage

    var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 6) {
                Text("L.I.C.O.U.R. — Opção 2 (Studio 3D Render + Apple HIG Squircle)")
                    .font(.system(size: 25, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("Layer for Integrated Compatibility Over Unified Runtimes")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.68))
            }

            HStack(spacing: 26) {
                showcaseCard(title: "Claro (Studio 3D Light)", subtitle: "macOS Light Appearance") {
                    StudioSquircleIconView(
                        image: lightImage,
                        isLight: true,
                        canvasSize: 194,
                        scale: 1.16,
                        offsetYRatio: 0.042
                    )
                    .frame(width: 156, height: 156)
                }

                showcaseCard(title: "Escuro (Arte 3D Original)", subtitle: "macOS Dark Appearance") {
                    StudioSquircleIconView(
                        image: darkImage,
                        isLight: false,
                        canvasSize: 194,
                        scale: 1.16,
                        offsetYRatio: 0.042
                    )
                    .frame(width: 156, height: 156)
                }

                showcaseCard(title: "Tinted (Vidro 3D Monocromático)", subtitle: "macOS Liquid Glass Tint") {
                    StudioSquircleIconView(
                        image: tintedImage,
                        isLight: false,
                        canvasSize: 194,
                        scale: 1.16,
                        offsetYRatio: 0.042
                    )
                    .frame(width: 156, height: 156)
                }
            }

            Divider()
                .overlay(Color.white.opacity(0.14))

            HStack(spacing: 24) {
                tintedBadge(name: "Tinted Azul", tint: .blue)
                tintedBadge(name: "Tinted Roxo", tint: .purple)
                tintedBadge(name: "Tinted Rosa", tint: .pink)
                tintedBadge(name: "Tinted Verde", tint: .green)
                tintedBadge(name: "Tinted Âmbar", tint: .orange)

                VStack(spacing: 8) {
                    LicourLogoView(variant: .monochrome, showContainer: false)
                        .foregroundStyle(.white)
                        .frame(width: 48, height: 48)
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.white.opacity(0.08))
                        )
                    Text("Template")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.86))
                }
            }
        }
        .padding(32)
        .frame(width: 980, height: 560)
        .background(Color(red: 0.14, green: 0.14, blue: 0.15))
        .preferredColorScheme(.dark)
    }

    private func showcaseCard<Content: View>(
        title: String,
        subtitle: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(spacing: 10) {
            content()
            Text(title)
                .font(.headline)
                .foregroundStyle(.white)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.65))
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.white.opacity(0.06))
        )
    }

    private func tintedBadge(name: String, tint: Color) -> some View {
        VStack(spacing: 8) {
            StudioSquircleIconView(
                image: tintedImage,
                isLight: false,
                tintColor: tint,
                canvasSize: 79.5,
                scale: 1.16,
                offsetYRatio: 0.042
            )
            .frame(width: 64, height: 64)
            Text(name)
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.86))
        }
    }
}

@main
struct GenerateOption2Icons {
    @MainActor
    static func main() {
        let args = CommandLine.arguments
        guard args.count >= 6 else {
            fputs("Usage: generate-option2-icons <repo-root> <dark-raw> <light-raw> <tinted-raw> <showcase-output-png> [--apply]\n", stderr)
            exit(1)
        }

        let rootURL = URL(fileURLWithPath: args[1], isDirectory: true)
        let darkRawURL = URL(fileURLWithPath: args[2], isDirectory: false)
        let lightRawURL = URL(fileURLWithPath: args[3], isDirectory: false)
        let tintedRawURL = URL(fileURLWithPath: args[4], isDirectory: false)
        let showcaseOutURL = URL(fileURLWithPath: args[5], isDirectory: false)
        let applyToAssetCatalog = args.dropFirst(6).contains("--apply")

        let darkImage = loadImage(at: darkRawURL)
        let lightImage = loadImage(at: lightRawURL)
        let tintedImage = loadImage(at: tintedRawURL)

        let docsOption2Dir = rootURL.appendingPathComponent("docs/option2", isDirectory: true)
        let fm = FileManager.default
        try? fm.createDirectory(at: docsOption2Dir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: showcaseOutURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let variants: [(image: NSImage, isLight: Bool, filename: String, suffix: String)] = [
            (lightImage, true, "licour-option2-light.png", ""),
            (darkImage, false, "licour-option2-dark.png", "_dark"),
            (tintedImage, false, "licour-option2-tinted.png", "_tinted")
        ]

        // 1. Export 1024x1024 HIG squircle icons into docs/option2/
        for item in variants {
            let iconView = StudioSquircleIconView(
                image: item.image,
                isLight: item.isLight,
                canvasSize: 1024,
                scale: 1.16,
                offsetYRatio: 0.042
            )
            let outURL = docsOption2Dir.appendingPathComponent(item.filename, isDirectory: false)
            renderPNG(view: iconView, width: 1024, height: 1024, scale: 1.0, to: outURL)
        }

        // 2. Export 1960x1120 Retina showcase comparison image
        let showcaseView = Option2ShowcaseView(
            darkImage: darkImage,
            lightImage: lightImage,
            tintedImage: tintedImage
        )
        renderPNG(view: showcaseView, width: 980, height: 560, scale: 2.0, to: showcaseOutURL)

        // 3. Optionally replace AppIcon.appiconset + docs icons when --apply is specified
        if applyToAssetCatalog {
            let appIconDir = rootURL.appendingPathComponent("LicourApp/Resources/Assets.xcassets/AppIcon.appiconset", isDirectory: true)
            let docsDir = rootURL.appendingPathComponent("docs", isDirectory: true)
            try? fm.createDirectory(at: appIconDir, withIntermediateDirectories: true)
            try? fm.createDirectory(at: docsDir, withIntermediateDirectories: true)

            let sizes: [(pointSize: Int, scale: Int, label: String)] = [
                (16, 1, "16x16"),
                (16, 2, "16x16@2x"),
                (32, 1, "32x32"),
                (32, 2, "32x32@2x"),
                (128, 1, "128x128"),
                (128, 2, "128x128@2x"),
                (256, 1, "256x256"),
                (256, 2, "256x256@2x"),
                (512, 1, "512x512"),
                (512, 2, "512x512@2x")
            ]

            for item in variants {
                let docsName = item.isLight ? "licour-icon-light.png" : (item.suffix == "_dark" ? "licour-icon-dark.png" : "licour-icon-tinted.png")
                let srcDocs = docsOption2Dir.appendingPathComponent(item.filename, isDirectory: false)
                let dstDocs = docsDir.appendingPathComponent(docsName, isDirectory: false)
                try? fm.removeItem(at: dstDocs)
                try? fm.copyItem(at: srcDocs, to: dstDocs)

                if item.suffix == "_dark" {
                    let compatURL = docsDir.appendingPathComponent("licour-icon.png", isDirectory: false)
                    try? fm.removeItem(at: compatURL)
                    try? fm.copyItem(at: srcDocs, to: compatURL)
                }

                for spec in sizes {
                    let px = spec.pointSize * spec.scale
                    let scaledView = StudioSquircleIconView(
                        image: item.image,
                        isLight: item.isLight,
                        canvasSize: CGFloat(px),
                        scale: 1.16,
                        offsetYRatio: 0.042
                    )
                    let filename = "icon_\(spec.label)\(item.suffix).png"
                    renderPNG(
                        view: scaledView,
                        width: px,
                        height: px,
                        scale: 1.0,
                        to: appIconDir.appendingPathComponent(filename, isDirectory: false)
                    )
                }
            }
            print("Applied Option 2 studio icons to AppIcon.appiconset and docs/.")
        } else {
            print("Generated Option 2 preview squircles in docs/option2/ and showcase at \(showcaseOutURL.path).")
        }
    }

    private static func loadImage(at url: URL) -> NSImage {
        guard let image = NSImage(contentsOf: url) else {
            fputs("Failed to load image at \(url.path)\n", stderr)
            exit(1)
        }
        return image
    }

    @MainActor
    private static func renderPNG<V: View>(view: V, width: Int, height: Int, scale: CGFloat, to url: URL) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        renderer.proposedSize = ProposedViewSize(width: CGFloat(width), height: CGFloat(height))
        guard let cgImage = renderer.cgImage else {
            fputs("Failed to render \(url.lastPathComponent)\n", stderr)
            exit(1)
        }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        rep.size = NSSize(width: cgImage.width, height: cgImage.height)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            fputs("Failed to encode PNG \(url.lastPathComponent)\n", stderr)
            exit(1)
        }
        try? data.write(to: url, options: .atomic)
    }
}
