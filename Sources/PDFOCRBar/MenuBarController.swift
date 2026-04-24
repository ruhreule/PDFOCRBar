import AppKit
import UniformTypeIdentifiers

@MainActor
final class MenuBarController {

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var isProcessing = false

    init() {
        setupButton()
        statusItem.menu = makeMenu()
    }

    // MARK: - Setup

    private func setupButton() {
        guard let button = statusItem.button else { return }
        setIcon("doc.text.magnifyingglass")

        // Transparent overlay on top of the button.
        // Receives drag events; mouse clicks fall through to the button
        // via AppKit's responder chain so the menu still opens normally.
        let dropView = DropReceivingView(frame: button.bounds)
        dropView.autoresizingMask = [.width, .height]
        dropView.onDrop      = { [weak self] url in self?.process(url) }
        dropView.onHighlight = { [weak self] on in self?.statusItem.button?.highlight(on) }
        button.addSubview(dropView)
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()

        let open = NSMenuItem(title: "PDF öffnen…", action: #selector(pickFiles), keyEquivalent: "o")
        open.target = self
        menu.addItem(open)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(
            title: "Beenden",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        ))
        return menu
    }

    // MARK: - Entry point (called from drop overlay and application(_:open:))

    func process(_ url: URL) {
        Task { await runOCR(inputURL: url) }
    }

    // MARK: - OCR + Save

    private func runOCR(inputURL: URL) async {
        guard !isProcessing else {
            AppNotifier.post(title: "Bitte warten", body: "Eine OCR läuft bereits.")
            return
        }
        isProcessing = true
        setIcon("arrow.clockwise.circle")
        AppNotifier.post(title: "OCR gestartet", body: inputURL.lastPathComponent)

        do {
            let data = try await OCREngine.shared.process(url: inputURL)
            try save(data, suggestedName: inputURL)
        } catch {
            AppNotifier.post(title: "OCR fehlgeschlagen", body: error.localizedDescription)
        }

        isProcessing = false
        setIcon("doc.text.magnifyingglass")
    }

    // NSSavePanel gives the app a security-scoped URL it can actually write to —
    // the only sandbox-safe way to create new files outside the app container.
    private func save(_ pdfData: Data, suggestedName inputURL: URL) throws {
        let stem = inputURL.deletingPathExtension().lastPathComponent

        let panel = NSSavePanel()
        panel.allowedContentTypes  = [.pdf]
        panel.nameFieldStringValue = stem + "_searchable.pdf"
        panel.directoryURL         = inputURL.deletingLastPathComponent()
        panel.prompt               = "Speichern"

        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let outputURL = panel.url else { return }

        try pdfData.write(to: outputURL)
        AppNotifier.post(title: "Gespeichert ✓", body: outputURL.lastPathComponent)
    }

    // MARK: - File picker

    @objc private func pickFiles() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes  = [.pdf]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        panel.urls.forEach { process($0) }
    }

    // MARK: - Icon state

    private func setIcon(_ symbolName: String) {
        let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
        img?.isTemplate = true
        statusItem.button?.image = img
    }

}
