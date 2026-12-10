import AppKit
import CoreImage
import LicourCore
import SwiftUI

private let artworkColorContext = CIContext()

/// Adds decorative artwork without changing the card's controls or system button tint.
struct GameArtworkCard<Content: View>: View {
    let appID: Int
    let steamDirectory: URL?
    let service: GameArtworkService
    @ViewBuilder let content: Content

    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    // Use the State property-wrapper type explicitly for CLT builds without SwiftUIMacros.
    private var artwork = State(initialValue: Decoration())

    private struct Decoration {
        var header: NSImage?
        var hero: NSImage?
        var accent: Color = .accentColor
    }

    private var header: NSImage? { artwork.wrappedValue.header }
    private var hero: NSImage? { artwork.wrappedValue.hero }
    private var accent: Color { artwork.wrappedValue.accent }

    init(appID: Int, steamDirectory: URL?, service: GameArtworkService, @ViewBuilder content: () -> Content) {
        self.appID = appID
        self.steamDirectory = steamDirectory
        self.service = service
        self.content = content()
    }

    private struct Source: Equatable {
        let appID: Int
        let steamDirectory: URL?
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                thumbnail
                content
            }
            VStack(alignment: .leading, spacing: 12) {
                thumbnail
                content
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: 12)
                .fill(.background)
                .overlay {
                    if colorSchemeContrast != .increased {
                        GeometryReader { proxy in
                            ZStack {
                                if let hero {
                                    Image(nsImage: hero)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: proxy.size.width, height: proxy.size.height)
                                        .blur(radius: 24)
                                        .opacity(0.16)
                                }
                                LinearGradient(colors: [accent.opacity(0.18), .clear],
                                               startPoint: .leading, endPoint: .trailing)
                            }
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary) }
                .accessibilityHidden(true)
        }
        .task(id: Source(appID: appID, steamDirectory: steamDirectory)) {
            artwork.wrappedValue = Decoration()
            async let headerURL = try? service.artwork(appID: appID, kind: .header, steamDirectory: steamDirectory)
            async let heroURL = try? service.artwork(appID: appID, kind: .hero, steamDirectory: steamDirectory)
            let loadedHeader = (await headerURL).flatMap(NSImage.init(contentsOf:))
            guard !Task.isCancelled else { return }
            artwork.wrappedValue.header = loadedHeader
            let loadedHero = (await heroURL).flatMap(NSImage.init(contentsOf:))
            guard !Task.isCancelled else { return }
            let accent = (loadedHero ?? loadedHeader).flatMap(Self.averageColor) ?? .accentColor
            artwork.wrappedValue = Decoration(header: loadedHeader, hero: loadedHero, accent: accent)
        }
    }

    private var thumbnail: some View {
        ZStack {
            Rectangle().fill(accent.opacity(colorSchemeContrast == .increased ? 0.1 : 0.2))
            if let header {
                Image(nsImage: header).resizable().scaledToFit()
            } else {
                Image(systemName: "gamecontroller").font(.title2).foregroundStyle(.secondary)
            }
        }
        .frame(width: 184, height: 86)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
    }

    private static func averageColor(_ image: NSImage) -> Color? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let input = CIImage(cgImage: cgImage)
        guard let output = CIFilter(name: "CIAreaAverage", parameters: [
            kCIInputImageKey: input, kCIInputExtentKey: CIVector(cgRect: input.extent)
        ])?.outputImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        artworkColorContext.render(output, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return Color(red: Double(pixel[0]) / 255, green: Double(pixel[1]) / 255, blue: Double(pixel[2]) / 255)
    }
}
