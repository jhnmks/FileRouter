import AppKit
import FileRouterPlatform
import UniformTypeIdentifiers

@MainActor
final class IconCache {
    private var apps: [String: NSImage] = [:]
    private var menuApps: [String: NSImage] = [:]
    private var files: [String: NSImage] = [:]

    /// File icons follow the default app, so they're dropped after an apply or undo.
    func clearFileIcons() { files = [:] }

    func app(_ ref: AppRef) -> NSImage {
        if let i = apps[ref.id] { return i }
        let i = NSWorkspace.shared.icon(forFile: ref.url.path)
        apps[ref.id] = i
        return i
    }

    /// Menus draw images at their own size, so give them a 16 pt copy.
    func menuIcon(_ ref: AppRef) -> NSImage {
        if let i = menuApps[ref.id] { return i }
        let i = (app(ref).copy() as? NSImage) ?? NSImage()
        i.size = NSSize(width: 16, height: 16)
        menuApps[ref.id] = i
        return i
    }

    /// The icon Finder shows for a file with this extension, drawn once into a bitmap.
    /// Some type icons come back blank (lazily loaded or missing artwork); those get a plain text icon.
    func file(uti: String?, ext: String) -> NSImage {
        let key = "ext:\(ext)|\(uti ?? "")"
        if let i = files[key] { return i }
        let type = uti.flatMap { UTType($0) } ?? (ext.isEmpty ? .data : UTType(filenameExtension: ext)) ?? .data
        var candidates: [NSImage] = []
        if let probe = try? Probes.url(for: ext) { candidates.append(NSWorkspace.shared.icon(forFile: probe.path)) }
        candidates.append(NSWorkspace.shared.icon(for: type))
        candidates.append(NSWorkspace.shared.icon(for: type.conforms(to: .text) ? .plainText : .data))
        let image = candidates.lazy.compactMap { Self.rendered($0) }.first ?? candidates.last!
        files[key] = image
        return image
    }

    /// Draws `image` at 64 px and returns the bitmap, or nil if almost nothing was drawn.
    private static func rendered(_ image: NSImage) -> NSImage? {
        let px = 64
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()

        var visible = 0
        for y in stride(from: 0, to: px, by: 2) {
            for x in stride(from: 0, to: px, by: 2) where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 {
                visible += 1
            }
        }
        guard visible > (px / 2) * (px / 2) / 10 else { return nil }  // under 10% covered: treat as blank
        let out = NSImage(size: NSSize(width: 32, height: 32))
        out.addRepresentation(rep)
        return out
    }
}
