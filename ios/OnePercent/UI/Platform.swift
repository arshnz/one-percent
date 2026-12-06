import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// The seam between the iPhone and the Mac. The app is one codebase: the views
// are written once, and the handful of things that differ by platform — the
// clipboard, images, sharing, navigation-bar chrome, window sizing — go
// through here so the feature code doesn't have to care which it's on.

extension View {
    /// iPhone: a compact inline title. Mac: windows title themselves.
    @ViewBuilder func inlineTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    /// iPhone: hide the navigation bar on screens that draw their own header.
    @ViewBuilder func hidePhoneNavBar() -> some View {
        #if os(iOS)
        toolbar(.hidden, for: .navigationBar)
        #else
        self
        #endif
    }

    /// Mac: the screens were laid out for a phone, so keep them to a readable
    /// column in the middle of a wide window rather than stretched edge to edge.
    @ViewBuilder func macColumn(_ width: CGFloat = 760) -> some View {
        #if os(macOS)
        frame(maxWidth: width).frame(maxWidth: .infinity).background(Theme.bg)
        #else
        self
        #endif
    }

    /// Content only the iPhone shows — mostly in-page headers, which the Mac
    /// puts in the window's title bar instead.
    @ViewBuilder func phoneOnly() -> some View {
        #if os(iOS)
        self
        #endif
    }

    /// A section switcher: inline on the iPhone, centred in the toolbar on the
    /// Mac, where a window keeps its controls.
    @ViewBuilder func macToolbarPicker<P: View>(@ViewBuilder _ picker: () -> P) -> some View {
        #if os(macOS)
        let p = picker()
        toolbar { ToolbarItem(placement: .principal) { p.pickerStyle(.segmented).labelsHidden().fixedSize() } }
        #else
        self
        #endif
    }

    /// Mac: sheets size to their content, which for a Form is too small to use.
    @ViewBuilder func macSheet(width: CGFloat, height: CGFloat) -> some View {
        #if os(macOS)
        frame(minWidth: width, idealWidth: width, minHeight: height, idealHeight: height)
            .formStyle(.grouped)
        #else
        self
        #endif
    }
}

enum Clipboard {
    static var string: String? {
        get {
            #if os(iOS)
            UIPasteboard.general.string
            #else
            NSPasteboard.general.string(forType: .string)
            #endif
        }
        set {
            #if os(iOS)
            UIPasteboard.general.string = newValue
            #else
            NSPasteboard.general.clearContents()
            if let newValue { NSPasteboard.general.setString(newValue, forType: .string) }
            #endif
        }
    }
}

#if os(iOS)
/// The system share sheet.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
#else
/// The Mac has no share sheet to present modally; offer the share menu, and
/// for a file a plain Save… as well.
struct ShareSheet: View {
    let items: [Any]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                if let url = item as? URL {
                    Text(url.lastPathComponent).font(.ui(13, weight: .medium))
                    HStack {
                        Button("Save…") { save(url) }.keyboardShortcut(.defaultAction)
                        ShareLink(item: url)
                    }
                } else if let text = item as? String {
                    HStack {
                        Button("Copy") { Clipboard.string = text; dismiss() }.keyboardShortcut(.defaultAction)
                        ShareLink(item: text)
                    }
                }
            }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(20)
        .frame(minWidth: 360)
    }

    private func save(_ url: URL) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = url.lastPathComponent
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        try? FileManager.default.removeItem(at: dest)
        try? FileManager.default.copyItem(at: url, to: dest)
        dismiss()
    }
}

/// The menu bar: new habit, settings, and a shortcut to each section.
struct MacCommands: Commands {
    let router: AppRouter

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Habit") { router.architect = ArchitectSeed() }
                .keyboardShortcut("n")
            Button("Start a Sprint…") { router.showNewSprint = true }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { router.showSettings = true }
                .keyboardShortcut(",")
        }
        CommandMenu("Go") {
            Button("Today") { router.tab = .today }.keyboardShortcut("1")
            Button("Compass") { router.tab = .compass }.keyboardShortcut("2")
            Button("Learn") { router.tab = .learn }.keyboardShortcut("3")
            Button("Momentum") { router.tab = .momentum }.keyboardShortcut("4")
            Button("Body") { router.tab = .body }.keyboardShortcut("5")
        }
    }
}
#endif
