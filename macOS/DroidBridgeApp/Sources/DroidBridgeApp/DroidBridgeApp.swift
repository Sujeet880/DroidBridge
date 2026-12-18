import AppKit
import SwiftUI

@main
struct DroidBridgeApplication: App {
    @StateObject private var viewModel = AppViewModel()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let iconImage = NSImage(contentsOf: iconURL) {
            NSApplication.shared.applicationIconImage = iconImage
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    var body: some Scene {
        WindowGroup("DroidBridge") {
            ContentView(viewModel: viewModel)
        }
        .defaultSize(width: 1080, height: 660)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Folder…") {
                    viewModel.promptNewFolder()
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(!viewModel.canCreateFolderInFocusedPane)

                Button("Rename…") {
                    viewModel.promptRenameSelected()
                }
                .disabled(!viewModel.canRenameFocusedSelection)

                Button("Get Info") {
                    viewModel.showInfoForFocusedSelection()
                }
                .keyboardShortcut("i", modifiers: .command)
                .disabled(!viewModel.canGetInfoFocusedSelection)

                Divider()

                Button("Delete…") {
                    if let firstResponder = NSApp.keyWindow?.firstResponder, firstResponder is NSText {
                        return
                    }
                    viewModel.promptDeleteSelected()
                }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(!viewModel.canDeleteFocusedSelection)
            }

            CommandGroup(replacing: .pasteboard) {
                Button("Copy") {
                    if let firstResponder = NSApp.keyWindow?.firstResponder, firstResponder is NSText {
                        NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
                    } else {
                        viewModel.copySelectedItemsInFocusedPane()
                    }
                }
                .keyboardShortcut("c", modifiers: .command)
                .disabled(!isTextFieldFocused && !viewModel.canCopyFocusedSelection)

                Button("Paste") {
                    if let firstResponder = NSApp.keyWindow?.firstResponder, firstResponder is NSText {
                        NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
                    } else {
                        Task { await viewModel.pasteInFocusedPane() }
                    }
                }
                .keyboardShortcut("v", modifiers: .command)
                .disabled(!isTextFieldFocused && !viewModel.canPaste(into: viewModel.focusedPane))

                Divider()

                Button("Select All") {
                    if let firstResponder = NSApp.keyWindow?.firstResponder, firstResponder is NSText {
                        NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                    } else {
                        viewModel.selectAllInFocusedPane()
                    }
                }
                .keyboardShortcut("a", modifiers: .command)
                .disabled(!isTextFieldFocused && !canSelectAll)
            }

            CommandMenu("Navigate") {
                Button("Back") {
                    Task { await viewModel.navigateBackInFocusedPane() }
                }
                .keyboardShortcut(.leftArrow, modifiers: .command)
                .disabled(!canGoBack)

                Button("Forward") {
                    Task { await viewModel.navigateForwardInFocusedPane() }
                }
                .keyboardShortcut(.rightArrow, modifiers: .command)
                .disabled(!canGoForward)

                Button("Parent Folder") {
                    Task { await viewModel.navigateUpInFocusedPane() }
                }
                .keyboardShortcut(.upArrow, modifiers: .command)
                .disabled(!canGoUp)

                Divider()

                Button("Refresh Active Pane") {
                    Task { await viewModel.refreshFocusedPane() }
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(viewModel.transferPhase.isActive)
            }
        }

        Settings {
            SettingsRootWrapper(viewModel: viewModel)
        }

        MenuBarExtra("DroidBridge", systemImage: "arrow.left.arrow.right.circle") {
            MenuBarStatusView(viewModel: viewModel)
        }
    }

    private var isTextFieldFocused: Bool {
        let app: NSApplication? = NSApp
        return app?.keyWindow?.firstResponder is NSText
    }

    private var canGoBack: Bool {
        switch viewModel.focusedPane {
        case .mac:
            return viewModel.canGoLocalBack
        case .android:
            return viewModel.canGoRemoteBack
        }
    }

    private var canGoForward: Bool {
        switch viewModel.focusedPane {
        case .mac:
            return viewModel.canGoLocalForward
        case .android:
            return viewModel.canGoRemoteForward
        }
    }

    private var canGoUp: Bool {
        switch viewModel.focusedPane {
        case .mac:
            return viewModel.canGoLocalUp
        case .android:
            return viewModel.canGoRemoteUp
        }
    }

    private var canSelectAll: Bool {
        switch viewModel.focusedPane {
        case .mac:
            return !viewModel.localItems.isEmpty
        case .android:
            return viewModel.connectionStatus.isReady && !viewModel.remoteItems.isEmpty
        }
    }
}

private struct SettingsRootWrapper: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = DroidBridgePalette.forColorScheme(colorScheme)
        SettingsView(viewModel: viewModel, isModalSheet: false)
            .environment(\.dbPalette, palette)
            .preferredColorScheme(viewModel.appearancePreference.preferredColorScheme)
    }
}

private struct MenuBarStatusView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject private var wifiManager: WiFiManager

    init(viewModel: AppViewModel) {
        self.viewModel = viewModel
        self.wifiManager = viewModel.wifiManager
    }

    var body: some View {
        Text(statusSummary)
        if !wifiManager.activeWiFiTransfers.isEmpty || viewModel.transferPhase.isActive {
            Text("Transfer in progress")
        }
        Divider()
        Button("Open DroidBridge") {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
        }
        Button("Check Connection Now") {
            Task { await viewModel.checkConnectionNow() }
        }
        .disabled(wifiManager.isCheckingConnection)
        Divider()
        Button("Quit DroidBridge") {
            NSApplication.shared.terminate(nil)
        }
    }

    private var statusSummary: String {
        if viewModel.isUSBConnected {
            return "USB: Connected"
        }
        if let peer = wifiManager.trustedDevices.first {
            switch wifiManager.peerConnectionState(for: peer.pairId) {
            case .connected:
                return "\(peer.name): Connected"
            case .temporarilyUnavailable:
                return "\(peer.name): Reconnecting…"
            case .unavailable:
                return "\(peer.name): Unavailable"
            case .authRejected:
                return "\(peer.name): Authentication Rejected"
            case .disconnected, .notPaired:
                return "\(peer.name): Offline"
            }
        }
        return wifiManager.isEnabled ? "Wi-Fi: Ready to Pair" : "Disconnected"
    }
}
