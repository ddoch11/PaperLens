import SwiftUI
import AppKit
import PaperLensCore

@main
struct PaperLensApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = AppStore.shared

    /// Before macOS reads which language its own menus are in.
    init() { AppSettings.load().applyLanguage() }

    var body: some Scene {
        WindowGroup("PaperLens") {
            ContentView()
                .environmentObject(store)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1360, height: 900)
        .commands { AppCommands(store: store) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched as a bare executable (swift run) rather than from a .app bundle.
        NSApp.setActivationPolicy(.regular)
        AppStore.shared.applyTheme()
        // Started by the `paperlens` command: stay behind what the person is doing, and ask nothing.
        if !CommandInbox.launchedByCommand {
            NSApp.activate(ignoringOtherApps: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { UpdateChecker.start() }
            if ProcessInfo.processInfo.environment["PAPERLENS_UI_PROBE"] == nil { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { DockIcon.refreshIfChanged() } }
        }
        CommandInbox.shared.start()
        keepShortcutsCurrent()
        DebugHooks.start()
    }

    /// SwiftUI only looks at `.disabled` of a menu item when its menu opens. Until then a shortcut finds the state
    /// from launch, when no paper was selected, and does nothing (⌘F, ⇧⌘E, ...). So: look before every ⌘ key.
    private func keepShortcutsCurrent() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.modifierFlags.contains(.command) {
                for menu in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] { menu.delegate?.menuNeedsUpdate?(menu) }
            }
            return event
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) { AppStore.shared.refreshModels() }

    func applicationWillTerminate(_ notification: Notification) {
        CommandInbox.shared.stop()
        AppStore.shared.accounts.cancelAll()
        AppStore.shared.films.cancel()
        AppStore.shared.savePlaces()
        UpdateChecker.installOnQuit()
    }

    /// A summary video goes on without a window; a click on the Dock icon brings one back.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { AppStore.shared.films.job == nil }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let job = AppStore.shared.films.job, ProcessInfo.processInfo.environment["PAPERLENS_UI_PROBE"] == nil else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = L("A summary video is being made")
        alert.informativeText = L("\(job.title)\n\nIf you quit now, it has to be made again from the start.")
        alert.addButton(withTitle: L("Keep making it"))
        alert.addButton(withTitle: L("Quit anyway"))
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            for url in urls { AppStore.shared.addPaper(url.isFileURL ? url.path : url.absoluteString) }
        }
    }
}

struct AppCommands: Commands {
    @ObservedObject var store: AppStore

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button(L("Check for Updates... (now \(UpdateChecker.versionLabel))")) { UpdateChecker.check(userInitiated: true) }
            Button(L("Show Setup Again...")) { store.showSetup = true }
        }
        CommandGroup(replacing: .appSettings) {
            Button(L("Settings...")) { store.openSettings() }
                .keyboardShortcut(",", modifiers: .command)
        }
        CommandGroup(replacing: .newItem) {
            Button(L("Add Paper...")) { store.showAddSheet = true }
                .keyboardShortcut("n", modifiers: .command)
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button(L("Find...")) { store.openFind() }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(store.selectedID == nil)
            Button(L("Find Next")) { store.find(backwards: false) }
                .keyboardShortcut("g", modifiers: .command)
                .disabled(store.findQuery.isEmpty)
            Button(L("Find Previous")) { store.find(backwards: true) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(store.findQuery.isEmpty)
            Button(L("Find in All Papers...")) { store.openSearch() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
        }
        CommandMenu(L("Read")) {
            Button(store.sidebarVisible ? L("Hide Library") : L("Show Library")) { store.sidebarVisible.toggle() }
                .keyboardShortcut("s", modifiers: [.command, .control])
            Button(L("Notes and Agent")) { store.togglePanel() }
                .keyboardShortcut("0", modifiers: [.command, .option])
            Button(store.readerMode == .compare ? L("Translation Only") : L("Compare with Original")) { store.toggleMode() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Button(store.pdfPanelVisible ? L("Close PDF Panel") : L("PDF Panel")) { store.pdfPanelVisible.toggle() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(store.selectedPDFURL == nil)
            Button(L("Compare Translated PDF")) { store.setMode(.layoutPDF) }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(!store.selectedHasLayout)
            Divider()
            // Again at the same place takes the line away.
            Button(L("Read up to Here")) { store.bookmarkHere() }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(store.selectedID == nil)
            Button(L("Go to Where I Left Off")) { store.goToBookmark() }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(store.selectedID.flatMap { store.bookmarks[$0] } == nil)
            Divider()
            Button(L("Larger Text")) { store.adjustFontSize(1) }
                .keyboardShortcut("=", modifiers: .command)
            Button(L("Smaller Text")) { store.adjustFontSize(-1) }
                .keyboardShortcut("-", modifiers: .command)
        }
        CommandMenu(L("Paper")) {
            Button(L("Start or Continue Translation")) { store.translateSelected() }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(store.selectedID == nil)
            Button(L("Cancel translation")) { store.cancelSelected() }
                .disabled(store.selectedID == nil || !store.isTranslatingSelected)
            Button(L("Retry Failed Paragraphs")) { store.retryFailedSelected() }
                .disabled(store.selectedID == nil)
            Button(L("Turn Wrong PDF Headings Back into Text")) { store.repairHeadingsSelected() }
                .disabled(store.selectedID == nil || store.isTranslatingSelected || !store.selectedIsStructuredPDF)
            Button(L("Cut Out PDF Figures and Tables")) { store.extractFiguresSelected() }
                .disabled(store.selectedID == nil || store.isTranslatingSelected || !store.selectedIsStructuredPDF)
            Button(store.selectedHasLayout ? L("Read PDF Again (Translates Only What Changed)") : L("Read Web Page Again (Translates Only What Changed)")) { store.rereadSelected() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(store.selectedID == nil || !store.selectedIsWeb && !store.selectedHasLayout || store.isTranslatingSelected)
            Button(L("Make Translated PDF Again")) { store.renderSelected() }
                .disabled(store.selectedID == nil || !store.selectedHasLayout)
            Button(L("Repair PDF Formulas (LLM)")) { store.restoreMathSelected() }
                .disabled(store.selectedID == nil || store.isTranslatingSelected || !store.selectedIsPDFSource)
            Button(L("Translate Again...")) { store.retranslateSelected() }
                .keyboardShortcut("t", modifiers: [.command, .shift, .option])
                .disabled(store.selectedID == nil || store.isTranslatingSelected)
            Divider()
            Button(store.saveLabel) { store.saveSelected() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(store.selectedID == nil || store.settings.keepFiles == "app")
            if store.showsFilm {
                Button(L("Summary video")) { store.toggleFilm() }
                    .disabled(store.selectedID == nil)
            }
            Button(L("Show in Finder")) { store.revealSelected() }
                .disabled(store.selectedID == nil)
        }
    }
}
