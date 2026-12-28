import Foundation

/// Headings that groups are listed under, in window order.
public enum CatalogSection: String, Sendable, CaseIterable {
    case textAndCode = "Text & Code"
    case documents = "Documents"
    case media = "Media"
    case design = "Design"
    case archives = "Archives & Installers"
}

/// A set of file extensions that usually share one app.
public struct TypeGroup: Sendable, Hashable, Identifiable {
    public let id: String
    public let section: CatalogSection
    public let title: String
    public let summary: String
    /// SF Symbol name, for the window.
    public let symbol: String
    public let extensions: [String]
    /// Shown so the user can see what opens these files, but FileRouter never changes them.
    public let isReadOnly: Bool

    public init(
        id: String, section: CatalogSection = .textAndCode, title: String, summary: String, symbol: String,
        extensions: [String], isReadOnly: Bool = false
    ) {
        self.id = id
        self.section = section
        self.title = title
        self.summary = summary
        self.symbol = symbol
        self.extensions = extensions
        self.isReadOnly = isReadOnly
    }

    public var isNoExtension: Bool { id == Catalog.noExtensionID }
}

public enum Catalog {
    public static let noExtensionID = "no-extension"

    public static let groups: [TypeGroup] = [
        TypeGroup(
            id: "text", title: "Plain Text", summary: "Notes, logs and other plain text",
            symbol: "doc.plaintext", extensions: ["txt", "text", "log"]),
        TypeGroup(
            id: "markdown", title: "Markdown", summary: "Markdown and other lightweight markup",
            symbol: "textformat", extensions: ["md", "markdown", "mdx", "rst", "adoc", "org"]),
        TypeGroup(
            id: "code", title: "Source Code", summary: "Programming languages and stylesheets",
            symbol: "chevron.left.forwardslash.chevron.right",
            extensions: [
                "py", "pyw", "js", "mjs", "cjs", "ts", "jsx", "tsx", "java", "kt", "kts", "scala", "groovy",
                "c", "h", "cpp", "cc", "cxx", "hpp", "hh", "m", "mm", "cs", "go", "rs", "swift", "rb",
                "php", "pl", "lua", "dart", "zig", "nim", "ex", "hs", "clj", "elm", "sql", "css", "scss",
                "sass", "less", "vue", "svelte",
            ]),
        TypeGroup(
            id: "scripts", title: "Shell Scripts", summary: "Shell and automation scripts",
            symbol: "terminal", extensions: ["sh", "bash", "zsh", "fish", "ksh", "ps1"]),
        TypeGroup(
            id: "config", title: "Config & Data", summary: "Settings, infrastructure and structured data",
            symbol: "gearshape.2",
            extensions: [
                "json", "jsonc", "json5", "yaml", "yml", "toml", "ini", "cfg", "conf", "env", "properties",
                "xml", "tf", "tfvars", "hcl", "nomad", "nix", "lock",
            ]),
        TypeGroup(
            id: noExtensionID, title: "Files Without Extension", summary: "LICENSE, Makefile, .zshrc and similar",
            symbol: "doc.badge.ellipsis", extensions: []),

        TypeGroup(
            id: "pdf", section: .documents, title: "PDF", summary: "Portable documents",
            symbol: "doc.text.fill", extensions: ["pdf"]),
        TypeGroup(
            id: "documents", section: .documents, title: "Word Processing", summary: "Word, Pages and rich text",
            symbol: "doc.richtext", extensions: ["docx", "doc", "docm", "dotx", "rtf", "odt", "pages"]),
        TypeGroup(
            id: "spreadsheets", section: .documents, title: "Spreadsheets", summary: "Excel, Numbers and tables",
            symbol: "tablecells", extensions: ["xlsx", "xls", "xlsm", "xltx", "ods", "numbers", "csv", "tsv"]),
        TypeGroup(
            id: "presentations", section: .documents, title: "Presentations", summary: "PowerPoint and Keynote",
            symbol: "rectangle.on.rectangle.angled", extensions: ["pptx", "ppt", "pptm", "potx", "odp", "key"]),
        TypeGroup(
            id: "ebooks", section: .documents, title: "E-books & Comics", summary: "EPUB, Kindle and comic archives",
            symbol: "book.closed", extensions: ["epub", "mobi", "azw", "azw3", "fb2", "djvu", "cbz", "cbr"]),

        TypeGroup(
            id: "images", section: .media, title: "Images", summary: "Photos and graphics",
            symbol: "photo",
            extensions: ["jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "avif", "tiff", "tif", "bmp", "svg"]),
        TypeGroup(
            id: "video", section: .media, title: "Video", summary: "Movies and screen recordings",
            symbol: "film",
            extensions: ["mp4", "m4v", "mov", "mkv", "webm", "avi", "wmv", "flv", "mpg", "mpeg", "m2ts"]),
        TypeGroup(
            id: "audio", section: .media, title: "Audio", summary: "Music and recordings",
            symbol: "music.note",
            extensions: ["mp3", "m4a", "aac", "wav", "aiff", "aif", "flac", "ogg", "opus", "wma"]),
        TypeGroup(
            id: "raw", section: .media, title: "Camera RAW", summary: "Unprocessed photos from cameras and phones",
            symbol: "camera.aperture",
            extensions: ["dng", "cr2", "cr3", "nef", "arw", "orf", "rw2", "raf", "pef", "srw"]),
        TypeGroup(
            id: "subtitles", section: .media, title: "Subtitles", summary: "Captions for videos",
            symbol: "captions.bubble", extensions: ["srt", "vtt", "ass", "ssa"]),

        TypeGroup(
            id: "fonts", section: .design, title: "Fonts", summary: "Typefaces to preview or install",
            symbol: "textformat.characters", extensions: ["ttf", "otf", "ttc", "dfont", "woff", "woff2"]),
        TypeGroup(
            id: "design", section: .design, title: "3D & Design", summary: "Design files and 3D models",
            symbol: "cube",
            extensions: [
                "psd", "ai", "sketch", "fig", "xd", "afdesign", "afphoto", "stl", "obj", "3mf", "usdz", "glb",
                "gltf", "fbx", "blend", "step", "stp",
            ]),

        TypeGroup(
            id: "archives", section: .archives, title: "Archives", summary: "Compressed files",
            symbol: "archivebox", extensions: ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "zst"]),
        TypeGroup(
            id: "installers", section: .archives, title: "Disk Images & Installers",
            summary: "Shown for reference. FileRouter doesn't change these.",
            symbol: "externaldrive", extensions: ["dmg", "iso", "img", "sparseimage", "pkg", "mpkg"],
            isReadOnly: true),
    ]

    /// Allowed, but the extension is shared with a different kind of file (video, keys, binaries)
    /// that would follow the same app. Shared with other *text* formats doesn't count: an editor opens those fine.
    public static let warnings: [String: String] = [
        "ts": ".ts is also MPEG video. FileRouter Helper checks each file: video goes to your Video app, TypeScript to this app.",
        "key": ".key is also used for private key files. Those would open in this app too.",
        "obj": ".obj is also used for compiled object files. Those would open in this app too.",
        "pem": ".pem certificates would no longer open in Keychain Access.",
        "r": ".r is also used for old resource files. Those would open in this app too.",
        "exs": ".exs is also a Logic sampler instrument. Those would open in this app too.",

    ]

    // Extension lists catch types macOS doesn't know on this Mac (dyn.*). Known types are also
    // checked by what they are (TypeGuard in FileRouterPlatform), because many extensions can
    // lead to one type.
    private static let browserTypes: Set<String> = [
        "html", "htm", "shtml", "shtm", "xhtml", "xht", "xhtm", "webloc", "url", "inetloc", "fileloc",
    ]
    private static let runnableTypes: Set<String> = [
        "app", "command", "tool", "workflow", "pkg", "mpkg", "dmg", "iso", "img", "sparseimage", "sparsebundle",
        "cdr", "terminal", "scpt", "scptd", "applescript", "action", "prefpane", "kext", "appex", "saver", "jar",
        "mobileconfig", "dylib", "exe", "msi", "bundle", "plugin", "framework",
    ]


    /// Extensions FileRouter never touches, with the reason shown to the user.
    public static func forbiddenReason(_ ext: String) -> String? {
        if browserTypes.contains(ext) { return "Web pages are tied to your default browser. FileRouter leaves them alone." }
        if runnableTypes.contains(ext) { return "This type runs or installs something. FileRouter leaves it alone." }
        return nil
    }

    public static func group(_ id: String) -> TypeGroup? { groups.first { $0.id == id } }

    /// Extensions macOS uses for two different kinds of file. FileRouter Helper looks inside each
    /// file and sends it to the app of the matching category (roadmap task 4).
    public struct SmartRoute: Sendable, Hashable {
        /// Category whose app opens text files (and whose app chooses the route).
        public let textGroup: String
        /// Category whose app opens video files.
        public let videoGroup: String
    }

    public static let smartRoutes: [String: SmartRoute] = ["ts": SmartRoute(textGroup: "code", videoGroup: "video")]

    public enum ExtensionCheck: Sendable, Equatable {
        case ok(String)
        case empty
        case invalid
        case forbidden(String)
        case alreadyListed(groupTitle: String)
    }

    /// Validates an extension the user wants to add.
    public static func check(_ raw: String, config: RouterConfig) -> ExtensionCheck {
        var trimmed = raw.trimmingCharacters(in: .whitespaces)
        while trimmed.hasPrefix(".") { trimmed.removeFirst() }
        if trimmed.isEmpty { return .empty }
        guard let ext = RouterConfig.normalizeExtension(trimmed) else { return .invalid }
        if let reason = forbiddenReason(ext) { return .forbidden(reason) }
        for g in groups where config.extensions(of: g).contains(ext) {
            return .alreadyListed(groupTitle: g.title)
        }
        return .ok(ext)
    }
}
