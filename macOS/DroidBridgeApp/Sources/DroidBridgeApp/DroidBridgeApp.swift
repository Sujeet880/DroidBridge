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
        .defaultSize(width: 980, height: 620)

        Settings {
            SettingsRootWrapper(viewModel: viewModel)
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
