import AppKit
import SwiftUI

@main
struct DroidBridgeApplication: App {
    @StateObject private var viewModel = AppViewModel()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    var body: some Scene {
        WindowGroup("DroidBridge") {
            ContentView(viewModel: viewModel)
        }
        .defaultSize(width: 1080, height: 660)
        .commands {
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

                Divider()

                Button("Select All in Active Pane") {
                    viewModel.selectAllInFocusedPane()
                }
                .keyboardShortcut("a", modifiers: .command)
                .disabled(!canSelectAll)
            }
        }

        Settings {
            SettingsRootWrapper(viewModel: viewModel)
        }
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
