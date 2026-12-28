import FileRouterCore
import Foundation
import UniformTypeIdentifiers

/// Decides whether FileRouter may set a type, by what macOS says the type *is*, not only by its
/// extension. Several extensions can lead to one type (.shtm is public.html), so an extension list
/// alone isn't enough.
public enum TypeGuard {
    private static let browserMessage = "Web pages and links are tied to your default browser. FileRouter leaves them alone."
    private static let runMessage = "This type runs, installs or mounts something. FileRouter leaves it alone."


    /// Types FileRouter never sets, and every type that conforms to them.
    private static let blocked: [(UTType, String)] = {
        var list: [(UTType, String)] = [
            (.html, browserMessage), (.internetLocation, browserMessage),
            (.application, runMessage), (.applicationBundle, runMessage), (.unixExecutable, runMessage),
            (.diskImage, runMessage),
        ]
        let byName: [(String, String)] = [
            ("public.xhtml", browserMessage),  // doesn't conform to public.html
            ("com.microsoft.internet-shortcut", browserMessage),
            ("com.apple.installer-package-archive", runMessage),
            ("com.apple.mobileconfig", runMessage),
            ("com.apple.terminal.shell-script", runMessage),  // .command and .tool run in Terminal
            ("com.apple.applescript.script", runMessage),
            ("com.apple.terminal.settings", runMessage),
            ("com.sun.java-archive", runMessage),
            ("com.microsoft.windows-executable", runMessage),
        ]
        list += byName.compactMap { id, why in UTType(id).map { ($0, why) } }
        return list
    }()

    /// Why `type` may not be set, or nil. `ext` is the extension that led to it, if any.
    public static func reason(forType type: UTType, ext: String?) -> String? {
        // Programs (apps, Unix programs and libraries, .jar, .exe) and files that run on a double-click
        // (.command, .tool, AppleScript) are in `blocked`. Any other script type may be set (owner
        // decision D5). macOS also calls macro-enabled Office files "executable", so that alone
        // isn't a reason to block.
        for (root, why) in blocked where type.conforms(to: root) { return why }
        return nil
    }

    /// Why an extension may not be set, or nil.
    public static func reason(forExtension raw: String) -> String? {
        guard let ext = RouterConfig.normalizeExtension(raw) else { return "Not a valid extension." }
        if let why = Catalog.forbiddenReason(ext) { return why }
        guard let type = UTType(filenameExtension: ext) else { return nil }
        if type == .data { return "macOS treats .\(ext) as plain data. Use Files Without Extension instead." }
        return reason(forType: type, ext: ext)
    }

    /// Last check before writing. Releases that put back earlier entries are always allowed;
    /// this is for entries FileRouter itself creates.
    public static func reason(forKey key: HandlerKey, writing bundleID: String) -> String? {
        let toHelper = bundleID.caseInsensitiveCompare(Identity.helperBundleID) == .orderedSame
        if key == Desired.noExtensionKey {
            return toHelper ? nil : "Files without an extension may only go to FileRouter Helper."
        }
        if toHelper {
            let smart = Catalog.smartRoutes.keys.contains { TypeResolver.key(for: $0) == key }
            return smart ? nil : "Only files without an extension and .ts go to FileRouter Helper."
        }
        switch key {
        case .tag(let tag, let cls) where cls == LSKeys.filenameExtension:
            return reason(forExtension: tag)
        case .tag:
            return "FileRouter only sets file extensions."
        case .contentType(let id):
            guard let type = UTType(id) else { return "Unknown type \(id)." }
            if type == .data || type == .item || type == .content { return "FileRouter doesn't set \(id)." }
            return reason(forType: type, ext: nil)
        }
    }
}
