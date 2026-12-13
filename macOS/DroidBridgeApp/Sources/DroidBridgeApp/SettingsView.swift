import SwiftUI

public struct SettingsView: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.dbPalette) private var palette
    @Environment(\.dismiss) private var dismiss

    private let isModalSheet: Bool

    public init(viewModel: AppViewModel, isModalSheet: Bool = false) {
        self.viewModel = viewModel
        self.isModalSheet = isModalSheet
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.lg) {
            HStack {
                VStack(alignment: .leading, spacing: DroidBridgeSpacing.xxs) {
                    Text("Settings")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(palette.primaryText)
                    Text("Customize how DroidBridge appears on this Mac.")
                        .font(.callout)
                        .foregroundStyle(palette.secondaryText)
                }
                Spacer()
                if isModalSheet {
                    Button("Done") {
                        dismiss()
                    }
                    .buttonStyle(DroidBridgePrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                }
            }

            VStack(alignment: .leading, spacing: DroidBridgeSpacing.sm) {
                Text("Appearance")
                    .font(.headline)
                    .foregroundStyle(palette.primaryText)

                Picker("Appearance", selection: Binding(
                    get: { viewModel.appearancePreference },
                    set: { viewModel.setAppearancePreference($0) }
                )) {
                    ForEach(AppearancePreference.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Appearance mode")

                Text("Dark is DroidBridge's flagship theme. System follows your macOS appearance setting.")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
            }
            .padding(DroidBridgeSpacing.md)
            .background(
                RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                    .fill(palette.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                    .stroke(palette.border, lineWidth: 1)
            )

            Spacer(minLength: 0)

            HStack {
                Text("DroidBridge")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.secondaryText)
                Spacer()
                Text("USB File Transfer")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
            }
        }
        .padding(DroidBridgeSpacing.lg)
        .frame(width: 420, height: isModalSheet ? 250 : 210)
        .background(palette.background)
        .tint(palette.primaryAccent)
    }
}
