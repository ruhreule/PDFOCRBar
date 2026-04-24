import AppKit

// Transparent overlay on top of NSStatusBarButton.
// Receives drag-and-drop events; mouse clicks fall through to the button
// via AppKit's responder chain so the menu still opens normally.
final class DropReceivingView: NSView {

    var onDrop: ((URL) -> Void)?
    var onHighlight: ((Bool) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - NSDraggingDestination

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard pdf(from: sender) != nil else { return [] }
        onHighlight?(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        pdf(from: sender) != nil ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        // Dispatch to avoid reentrant drag IPC messages while the system
        // finalises the leave-application handshake.
        DispatchQueue.main.async { [weak self] in
            self?.onHighlight?(false)
        }
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        // Read the URL while the sender is still valid (synchronous).
        guard let url = pdf(from: sender) else { return false }

        // After a successful drop the system unhighlights the button itself;
        // calling highlight(false) here would send a status-bar IPC message
        // while the drag IPC (kDragIPCCompleted / kDragIPCLeaveApplication) is
        // still in flight, causing the reentrant-message warning.
        DispatchQueue.main.async { [weak self] in
            self?.onDrop?(url)
        }
        return true
    }

    // MARK: - Private

    private func pdf(from info: NSDraggingInfo) -> URL? {
        (info.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL])?
            .first { $0.pathExtension.lowercased() == "pdf" }
    }
}
