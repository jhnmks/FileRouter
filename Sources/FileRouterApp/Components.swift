import FileRouterCore
import FileRouterPlatform
import SwiftUI

extension TypeGroup {
    var tint: Color {
        switch id {
        case "text": .gray
        case "markdown": .indigo
        case "code": .blue
        case "scripts": Color(white: 0.28)
        case "config": .brown
        case Catalog.noExtensionID: .teal
        case "pdf": .red
        case "documents": .cyan
        case "spreadsheets": .green
        case "presentations": .orange
        case "ebooks": .yellow
        case "images": .mint
        case "video": .purple
        case "audio": .pink
        case "raw": Color(red: 0.20, green: 0.45, blue: 0.70)
        case "subtitles": Color(red: 0.45, green: 0.35, blue: 0.75)
        case "fonts": Color(red: 0.75, green: 0.25, blue: 0.35)
        case "design": Color(red: 0.95, green: 0.45, blue: 0.25)
        case "archives": Color(red: 0.62, green: 0.50, blue: 0.36)
        case "installers": Color(white: 0.55)
        default: .accentColor
        }
    }
}

/// Coloured rounded square with a white symbol, like System Settings.
struct IconTile: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(tint.gradient, in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// App icon and name; "macOS Default" with a gear when nil.
struct AppBadge: View {
    @Environment(AppModel.self) private var model
    let bundleID: String?
    var placeholder = "macOS Default"

    var body: some View {
        HStack(spacing: 6) {
            if let bundleID, let app = model.app(for: bundleID) {
                Image(nsImage: model.icons.app(app)).resizable().frame(width: 18, height: 18)
                Text(app.name)
            } else if let bundleID {
                Image(systemName: "questionmark.app.dashed").foregroundStyle(.secondary)
                Text(bundleID)
            } else {
                Image(systemName: "gearshape").foregroundStyle(.secondary)
                Text(placeholder).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
    }
}

/// Pop-up menu of apps with their icons.
struct AppPicker: View {
    @Environment(AppModel.self) private var model
    let selection: Binding<AppChoice>
    let options: [AppRef]
    /// Shown as the first item for single formats ("Same as Group (Zed)").
    var inheritLabel: String?

    var body: some View {
        Picker(selection: selection) {
            if let inheritLabel {
                Text(inheritLabel).tag(AppChoice.inherit)
                Text("Not Set (macOS Decides)").tag(AppChoice.unset)
            } else {
                Text("Not Set").tag(AppChoice.unset)
            }
            Divider()
            ForEach(options) { app in
                Label {
                    Text(app.name)
                } icon: {
                    Image(nsImage: model.icons.menuIcon(app))
                }
                .tag(AppChoice.app(app.bundleID))
            }
            Divider()
            Text("Other…").tag(AppChoice.other)
        } label: {
            EmptyView()
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .fixedSize()
    }
}

/// One app in a group's "opens in" row: icon, name, and how many formats it opens.
struct UsageBadge: View {
    @Environment(AppModel.self) private var model
    let usage: AppModel.AppUsage
    let total: Int

    var body: some View {
        HStack(spacing: 4) {
            if let id = usage.bundleID, let app = model.app(for: id) {
                Image(nsImage: model.icons.app(app)).resizable().frame(width: 14, height: 14)
                Text(app.name)
            } else if let id = usage.bundleID {
                Image(systemName: "questionmark.app.dashed")
                Text(id)
            } else {
                Image(systemName: "circle.slash")
                Text("No App")
            }
            if total > 1 {
                Text("\(usage.count)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .lineLimit(1)
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(.quaternary.opacity(0.6), in: Capsule())
        .foregroundStyle(usage.bundleID == nil ? .secondary : .primary)
        .help(help)
    }

    private var help: String {
        let exts = usage.extensions.map { $0.isEmpty ? "no extension" : ".\($0)" }.joined(separator: " ")
        return usage.bundleID == nil ? "No app opens: \(exts)" : "\(model.name(for: usage.bundleID)) opens: \(exts)"
    }
}

/// Every app currently used by a group, as badges that wrap onto more lines when needed.
struct UsageBadges: View {
    @Environment(AppModel.self) private var model
    let item: GroupItem

    var body: some View {
        let usage = model.usage(item)
        let total = usage.reduce(0) { $0 + $1.count }
        FlowLayout(spacing: 5) {
            ForEach(usage) { UsageBadge(usage: $0, total: total) }
        }
    }
}

/// Lays children out left to right, wrapping to a new line when the row is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if needed > width, !row.indices.isEmpty {
                rows.append(row)
                row = Row()
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

/// Header used by every sheet.
struct SheetHeader: View {
    let symbol: String
    let tint: Color
    let title: String
    let subtitle: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(tint)
                .frame(width: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title3.weight(.semibold))
                Text(subtitle).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
    }
}

struct Pill: View {
    let text: String
    var tint: Color = .secondary

    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(tint.opacity(0.12), in: Capsule())
    }
}
