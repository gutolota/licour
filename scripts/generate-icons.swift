import AppKit
import Foundation
import SwiftUI

@main
struct GenerateIcons {
    @MainActor
    static func main() {
        let args = CommandLine.arguments
        guard args.count >= 2 else {
            fputs("Usage: generate-icons <repo-root>\n", stderr)
            exit(1)
        }
        let rootURL = URL(fileURLWithPath: args[1], isDirectory: true)
        let docsDir = rootURL.appendingPathComponent("docs", isDirectory: true)
        let appIconDir = rootURL.appendingPathComponent("LicourApp/Resources/Assets.xcassets/AppIcon.appiconset", isDirectory: true)
        let logoSetDir = rootURL.appendingPathComponent("LicourApp/Resources/Assets.xcassets/LicourLogo.imageset", isDirectory: true)

        let fm = FileManager.default
        try? fm.createDirectory(at: docsDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: appIconDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: logoSetDir, withIntermediateDirectories: true)

        // 1. Export 1024x1024 HIG squircle icons (824x824 centered inside 1024x1024 canvas with subtle shadow)
        let iconVariants: [(variant: LicourLogoVariant, tint: Color, docsName: String, suffix: String)] = [
            (.iconLight, .blue, "licour-icon-light.png", ""),
            (.iconDark, .blue, "licour-icon-dark.png", "_dark"),
            (.iconTinted, .white, "licour-icon-tinted.png", "_tinted")
        ]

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

        for item in iconVariants {
            let masterView = makeHIGIconView(variant: item.variant, tint: item.tint, canvasSize: 1024)
            let docsURL = docsDir.appendingPathComponent(item.docsName, isDirectory: false)
            renderPNG(view: masterView, pixelSize: 1024, to: docsURL)

            if item.suffix == "_dark" {
                let compatURL = docsDir.appendingPathComponent("licour-icon.png", isDirectory: false)
                try? fm.removeItem(at: compatURL)
                try? fm.copyItem(at: docsURL, to: compatURL)
            }

            for spec in sizes {
                let px = spec.pointSize * spec.scale
                let scaledView = makeHIGIconView(variant: item.variant, tint: item.tint, canvasSize: CGFloat(px))
                let filename = "icon_\(spec.label)\(item.suffix).png"
                renderPNG(view: scaledView, pixelSize: px, to: appIconDir.appendingPathComponent(filename, isDirectory: false))
            }
        }

        // 2. Export monochrome template glyph for LicourLogo.imageset
        let template1x = LicourLogoView(variant: .monochrome, tint: .black, showContainer: false)
            .frame(width: 64, height: 64)
        let template2x = LicourLogoView(variant: .monochrome, tint: .black, showContainer: false)
            .frame(width: 128, height: 128)
        renderPNG(view: template1x, pixelSize: 64, to: logoSetDir.appendingPathComponent("licour-logo.png", isDirectory: false))
        renderPNG(view: template2x, pixelSize: 128, to: logoSetDir.appendingPathComponent("licour-logo@2x.png", isDirectory: false))

        print("Generated Light, Dark, and Tinted macOS AppIcons + template LicourLogo.")
    }

    @MainActor
    private static func makeHIGIconView(variant: LicourLogoVariant, tint: Color, canvasSize: CGFloat) -> some View {
        let squircleSize = canvasSize * (824.0 / 1024.0)
        return ZStack {
            Color.clear
            LicourLogoView(variant: variant, tint: tint, showContainer: true)
                .frame(width: squircleSize, height: squircleSize)
                .shadow(
                    color: Color.black.opacity(variant == .iconLight ? 0.20 : 0.42),
                    radius: canvasSize * 0.022,
                    x: 0,
                    y: canvasSize * 0.014
                )
        }
        .frame(width: canvasSize, height: canvasSize)
    }

    @MainActor
    private static func renderPNG<V: View>(view: V, pixelSize: Int, to url: URL) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1.0
        renderer.proposedSize = ProposedViewSize(width: CGFloat(pixelSize), height: CGFloat(pixelSize))
        guard let cgImage = renderer.cgImage else {
            fputs("Failed to render \(url.lastPathComponent)\n", stderr)
            exit(1)
        }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        rep.size = NSSize(width: pixelSize, height: pixelSize)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            fputs("Failed to encode PNG \(url.lastPathComponent)\n", stderr)
            exit(1)
        }
        try? data.write(to: url, options: .atomic)
    }
}
