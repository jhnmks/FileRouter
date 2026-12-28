import AppKit
import FileRouterCore
import FileRouterPlatform
import SwiftUI

/// Finder › Services › "Always Open This Kind With…": pick the app for this file's kind, then review.
struct QuickChooseSheet: View {
    @Environment(AppModel.self) private var model
    private let appState = State<String?>(initialValue: nil)
    private let groupState = State<String>(initialValue: "code")

    var body: some View {
        if let target = model.quickTarget {
            content(target)
        } else {
            Color.clear.onAppear { model.closeFlow() }
        }
    }

    private func content(_ target: QuickTarget) -> some View {
        let kind = target.ext.isEmpty ? "files without an extension" : ".\(target.ext) files"
        let options = AppDirectory.candidates(forExtensions: [target.ext])
        let current = model.actual[target.ext] ?? LaunchServicesControl.defaultAppBundleID(forFile: target.url)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: target.url.path))
                    .resizable().frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Always Open \(kind.prefix(1).uppercased() + kind.dropFirst()) With…").font(.title3.weight(.semibold))
                    Text(target.url.lastPathComponent).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    if let current {
                        HStack(spacing: 4) {
                            Text("Opens in").foregroundStyle(.secondary)
                            AppBadge(bundleID: current)
                        }
                        .font(.caption)
                    }
                }
                Spacer()
            }
            .padding(20)

            if let refusal = target.refusal {
                Label(refusal, systemImage: "hand.raised.fill")
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Form {
                    Picker("Open with", selection: appState.projectedValue) {
                        Text("Choose an App").tag(String?.none)
                        Divider()
                        ForEach(options) { app in
                            Label { Text(app.name) } icon: { Image(nsImage: model.icons.menuIcon(app)) }
                                .tag(Optional(app.bundleID))
                        }
                    }
                    if let groupID = target.groupID, let group = Catalog.group(groupID) {
                        LabeledContent("Category", value: group.title)
                    } else {
                        Picker("Add to category", selection: groupState.projectedValue) {
                            ForEach(Catalog.groups.filter { !$0.isReadOnly && !$0.isNoExtension }) { g in
                                Text(g.title).tag(g.id)
                            }
                        }
                    }
                }
                .formStyle(.grouped)
                let siblings = target.ext.isEmpty ? [] : Linking.siblings(of: target.ext, in: model.draft, keyFor: TypeResolver.key(for:))
                if !siblings.isEmpty {
                    Label("Also changes \(siblings.map { "." + $0 }.joined(separator: " ")): macOS treats them as the same kind.", systemImage: "link")
                        .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 20)
                }
                if let warning = Catalog.warnings[target.ext] {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange).padding(.horizontal, 20)
                }
            }

            Spacer(minLength: 12)
            Divider()
            HStack {
                Spacer()
                Button("Cancel") {
                    model.quickTarget = nil
                    model.closeFlow()
                }
                .keyboardShortcut(.cancelAction)
                if target.refusal == nil {
                    Button("Review and Apply…") {
                        guard let app = appState.wrappedValue else { return }
                        model.confirmQuickChoose(app: app, addTo: target.groupID == nil ? groupState.wrappedValue : nil)
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(appState.wrappedValue == nil)
                }
            }
            .padding(16)
        }
        .frame(width: 520)
        .frame(minHeight: 320)
    }
}
