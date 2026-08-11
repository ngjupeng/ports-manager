import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    private var statusItem: NSStatusItem!
    private let model = PortsModel()
    private var panel: NSPanel!
    private var hosting: NSHostingView<PanelView>!
    private var globalMonitor: Any?
    private var localMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
            button.image = NSImage(systemSymbolName: "server.rack",
                                   accessibilityDescription: "Ports Manager")?
                .withSymbolConfiguration(config)
            button.image?.isTemplate = true
            button.imagePosition = .imageLeading
            button.action = #selector(togglePanel)
            button.target = self
        }

        buildPanel()
        model.start()

        Timer.scheduledTimer(withTimeInterval: 6.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateBadge() }
        }
        updateBadge()
    }

    // MARK: - panel

    /// A borderless non-activating panel rather than an NSPopover: the popover
    /// positions itself relative to the status button and kept landing in the
    /// wrong place. Here the origin is computed explicitly from the status
    /// item's frame in screen coordinates, so placement is deterministic.
    private func buildPanel() {
        hosting = NSHostingView(rootView: PanelView(model: model,
                                                    onQuit: { NSApp.terminate(nil) }))

        panel = NSPanel(contentRect: .zero,
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered,
                        defer: false)
        panel.contentView = hosting
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar          // above ordinary windows, below menus
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        hosting.wantsLayer = true
        hosting.layer?.cornerRadius = 10
        hosting.layer?.masksToBounds = true
        hosting.layer?.borderWidth = 1
        hosting.layer?.borderColor = NSColor.separatorColor.cgColor
    }

    @objc private func togglePanel() {
        panel.isVisible ? closePanel() : openPanel()
    }

    private func openPanel() {
        model.refresh()

        // Size to content first, so the origin below uses the real height.
        let size = hosting.fittingSize
        panel.setContentSize(size)

        guard let button = statusItem.button,
              let buttonWindow = button.window else { return }
        let anchor = buttonWindow.frame            // status item, screen coords
        let screen = buttonWindow.screen ?? NSScreen.main

        var x = anchor.midX - size.width / 2
        let y = anchor.minY - size.height - 6      // hang just under the menu bar

        if let visible = screen?.visibleFrame {
            x = min(max(visible.minX + 8, x), visible.maxX - size.width - 8)
        }
        panel.setFrameOrigin(NSPoint(x: x, y: y))
        panel.orderFrontRegardless()

        installDismissMonitors()
    }

    private func closePanel() {
        panel.orderOut(nil)
        removeDismissMonitors()
    }

    // MARK: - dismissal

    private func installDismissMonitors() {
        removeDismissMonitors()

        // Clicks in other applications.
        globalMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                Task { @MainActor in self?.closePanel() }
            }

        // Escape, and clicks in our own windows that are not the panel.
        localMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
                guard let self else { return event }
                if event.type == .keyDown {
                    if event.keyCode == 53 {            // esc
                        Task { @MainActor in self.closePanel() }
                        return nil
                    }
                    return event
                }
                if event.window !== self.panel, event.window !== self.statusItem.button?.window {
                    Task { @MainActor in self.closePanel() }
                }
                return event
            }
    }

    private func removeDismissMonitors() {
        if let m = globalMonitor { NSEvent.removeMonitor(m); globalMonitor = nil }
        if let m = localMonitor { NSEvent.removeMonitor(m); localMonitor = nil }
    }

    private func updateBadge() {
        let count = model.visibleCount
        statusItem.button?.title = count > 0 ? " \(count)" : ""
    }
}
