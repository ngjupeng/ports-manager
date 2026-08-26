import AppKit
import SwiftUI

/// The window behind the "+" in the panel header. Its whole job is to turn
/// "something is running on my VM" into a forward without anyone having to
/// remember a port number.
@MainActor
final class ForwardEditor: NSObject, NSWindowDelegate {
    static let shared = ForwardEditor()

    /// The panel floats at `.statusBar` level, so it would otherwise sit on
    /// top of this window and force an outside click before you could type.
    static let shouldClosePanel = Notification.Name("PortsManager.closePanel")

    private var window: NSWindow?

    func open(editing forward: Forward? = nil) {
        NotificationCenter.default.post(name: Self.shouldClosePanel, object: nil)

        if let window {
            window.close()
            self.window = nil
        }

        let view = ForwardEditorView(
            existing: forward,
            onCancel: { [weak self] in self?.close() },
            onSave: { [weak self] saved in
                if forward == nil { TunnelManager.shared.add(saved) }
                else { TunnelManager.shared.update(saved) }
                self?.close()
            })

        let hosting = NSHostingView(rootView: view)
        hosting.frame.size = hosting.fittingSize

        let window = NSWindow(contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
                              styleMask: [.titled, .closable],
                              backing: .buffered,
                              defer: false)
        window.title = forward == nil ? "Forward a remote port" : "Edit forward"
        window.contentView = hosting
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.center()

        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func close() {
        window?.close()
        window = nil
    }

    func windowWillClose(_ notification: Notification) { window = nil }
}

struct ForwardEditorView: View {
    let existing: Forward?
    let onCancel: () -> Void
    let onSave: (Forward) -> Void

    @State private var hosts: [SSHConfig.Host] = SSHConfig.hosts()
    @State private var host: String
    @State private var customHost: String
    @State private var usingCustomHost: Bool
    @State private var label: String
    @State private var remotePort: String
    @State private var localPort: String
    @State private var autoStart: Bool

    @State private var scanning = false
    @State private var listeners: [RemotePorts.Listener] = []
    @State private var message: String?
    @State private var messageIsError = false

    init(existing: Forward?, onCancel: @escaping () -> Void, onSave: @escaping (Forward) -> Void) {
        self.existing = existing
        self.onCancel = onCancel
        self.onSave = onSave

        let configured = SSHConfig.hosts()
        let startingHost = existing?.host ?? configured.first?.alias ?? ""
        let known = configured.contains { $0.alias == startingHost }

        _host = State(initialValue: known ? startingHost : (configured.first?.alias ?? ""))
        _customHost = State(initialValue: known ? "" : startingHost)
        _usingCustomHost = State(initialValue: !known)
        _label = State(initialValue: existing?.label ?? "")
        _remotePort = State(initialValue: existing.map { String($0.remotePort) } ?? "")
        _localPort = State(initialValue: existing.map { String($0.localPort) } ?? "")
        _autoStart = State(initialValue: existing?.autoStart ?? true)
    }

    private var effectiveHost: String {
        (usingCustomHost ? customHost : host).trimmingCharacters(in: .whitespaces)
    }

    private var canSave: Bool {
        !effectiveHost.isEmpty
            && (Int(remotePort).map { $0 > 0 && $0 < 65536 } ?? false)
            && (Int(localPort).map { $0 >= 1024 && $0 < 65536 } ?? false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            hostRow
            scanBlock
            portRow

            Toggle("Open this tunnel at launch", isOn: $autoStart)
                .font(.system(size: 12))

            if let message {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(messageIsError ? Style.alert : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            HStack {
                if hosts.isEmpty {
                    Text("No hosts in ~/.ssh/config")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(existing == nil ? "Add" : "Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
        }
        .padding(18)
        .frame(width: 460)
    }

    private var hostRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("HOST")
                .font(.system(size: 10, weight: .semibold))
                .kerning(0.6)
                .foregroundStyle(.tertiary)

            HStack(spacing: 8) {
                if usingCustomHost {
                    TextField("user@example.com", text: $customHost)
                        .textFieldStyle(.roundedBorder)
                } else {
                    Picker("", selection: $host) {
                        ForEach(hosts, id: \.alias) { entry in
                            Text("\(entry.alias)   \(entry.subtitle)").tag(entry.alias)
                        }
                    }
                    .labelsHidden()
                }

                Button(usingCustomHost ? "From ssh config" : "Other host\u{2026}") {
                    usingCustomHost.toggle()
                    listeners = []
                    message = nil
                }
                .font(.system(size: 11))
                .disabled(!usingCustomHost && hosts.isEmpty)
            }
        }
    }

    private var scanBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button(action: scan) {
                    Text(listeners.isEmpty ? "Scan for listening ports" : "Scan again")
                }
                .disabled(effectiveHost.isEmpty || scanning)

                if scanning {
                    ProgressView().controlSize(.small).scaleEffect(0.7)
                    Text("Asking \(effectiveHost)\u{2026}")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            if !listeners.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(listeners) { listener in
                            ListenerRow(listener: listener,
                                        selected: Int(remotePort) == listener.port) {
                                pick(listener)
                            }
                        }
                    }
                }
                .frame(height: min(CGFloat(listeners.count) * 24 + 8, 132))
                .background(Color.primary.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    private var portRow: some View {
        HStack(spacing: 12) {
            field("REMOTE PORT", text: $remotePort, width: 96, placeholder: "3000")
                .onChange(of: remotePort) { _ in suggestLocalIfEmpty() }
            Image(systemName: "arrow.right")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .padding(.top, 14)
            field("LOCAL PORT", text: $localPort, width: 96, placeholder: "5300")
            field("NAME", text: $label, width: 150, placeholder: "optional")
        }
    }

    private func field(_ title: String, text: Binding<String>,
                       width: CGFloat, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .kerning(0.6)
                .foregroundStyle(.tertiary)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .frame(width: width)
        }
    }

    // MARK: - actions

    private func scan() {
        let target = effectiveHost
        scanning = true
        message = nil
        listeners = []

        Task {
            let result = await Task.detached(priority: .userInitiated) {
                RemotePorts.discover(host: target)
            }.value
            scanning = false
            switch result {
            case .success(let found):
                listeners = found
                message = "\(found.count) listening port\(found.count == 1 ? "" : "s") on \(target)."
                messageIsError = false
            case .failure(let failure):
                message = failure.message
                messageIsError = true
            }
        }
    }

    private func pick(_ listener: RemotePorts.Listener) {
        remotePort = String(listener.port)
        if label.isEmpty, let process = listener.process { label = process }
        localPort = String(PortCheck.suggestLocal(for: listener.port, avoiding: takenLocalPorts))
    }

    private func suggestLocalIfEmpty() {
        guard localPort.isEmpty, let port = Int(remotePort), port > 0 else { return }
        localPort = String(PortCheck.suggestLocal(for: port, avoiding: takenLocalPorts))
    }

    private var takenLocalPorts: Set<Int> {
        Set(TunnelManager.shared.forwards.filter { $0.id != existing?.id }.map(\.localPort))
    }

    private func save() {
        guard let remote = Int(remotePort), let local = Int(localPort) else { return }
        if takenLocalPorts.contains(local) {
            message = "Local port \(local) is already used by another forward."
            messageIsError = true
            return
        }
        var forward = existing ?? Forward(host: effectiveHost, remotePort: remote, localPort: local)
        forward.host = effectiveHost
        forward.label = label.trimmingCharacters(in: .whitespaces)
        forward.remotePort = remote
        forward.localPort = local
        forward.autoStart = autoStart
        onSave(forward)
    }
}

private struct ListenerRow: View {
    let listener: RemotePorts.Listener
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: String(listener.port))
                .font(Style.mono(12, .medium))
                .frame(width: 56, alignment: .trailing)
            Text(listener.process ?? "\u{2013}")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            if selected {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Style.healthy)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(hovering ? Color.primary.opacity(0.08) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .onHover { hovering = $0 }
    }
}
