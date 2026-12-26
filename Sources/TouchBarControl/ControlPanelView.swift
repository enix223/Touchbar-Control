import SwiftUI

/// The popover content shown when the menu-bar sun is clicked.
struct ControlPanelView: View {
    @ObservedObject var model: TouchBarModel

    private let presets = [60, 75, 90, 100]
    private let accent = Color.orange

    private var snapshot: TouchBarSnapshot { model.snapshot }

    /// While fixed, the slider shows the enforced target. In automatic mode it
    /// follows whatever macOS is currently applying to the Touch Bar.
    private var displayedPercent: Double {
        if model.holdEnabled { return model.targetPercent }
        guard snapshot.available else { return model.targetPercent }
        let live = (snapshot.brightness * 100).rounded()
        return live > 0 ? AppSettings.clampPercent(live) : model.targetPercent
    }

    private var headlineText: String {
        if !snapshot.available { return "—" }
        if !model.holdEnabled && snapshot.dimmingStep >= 4 { return L10n.t("Idle") }
        return "\(Int(displayedPercent.rounded()))%"
    }

    private var nitsText: String {
        guard snapshot.available else { return L10n.t("No display") }
        return L10n.format("%ld nits", Int(snapshot.nits.rounded()))
    }

    private var stateText: String {
        snapshot.stateLabel
    }

    private var headerSubtitle: String {
        guard snapshot.available else { return L10n.t("Touch Bar not detected") }
        if model.holdEnabled {
            return L10n.format("Fixed at %ld%% by TouchBar Control", Int(model.targetPercent.rounded()))
        }
        return L10n.t(snapshot.autoBrightness ? "Managed by macOS" : "Manual brightness")
    }

    private var modeLabel: String {
        guard snapshot.available else { return L10n.t("Unavailable") }
        if model.holdEnabled { return L10n.t("Fixed") }
        return L10n.t(snapshot.autoBrightness ? "Automatic" : "Manual")
    }

    private var modeColor: Color {
        guard snapshot.available else { return .secondary }
        return model.holdEnabled ? accent : .secondary
    }

    private var sliderBinding: Binding<Double> {
        Binding(
            get: { displayedPercent },
            set: { model.setTargetPercent($0) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.bottom, 14)

            brightnessBlock

            Divider()
                .padding(.vertical, 12)

            VStack(alignment: .leading, spacing: 11) {
                ToggleRow(
                    title: L10n.t("Keep brightness fixed"),
                    subtitle: L10n.t("Ignores ambient light and re-applies after sleep or wake."),
                    isOn: Binding(
                        get: { model.holdEnabled },
                        set: { model.setHold($0) }
                    )
                )

                ToggleRow(
                    title: L10n.t("Prevent idle flicker"),
                    subtitle: L10n.t("Keeps the Touch Bar out of the low-power idle step that makes it glow or flash."),
                    isOn: Binding(
                        get: { model.preventIdleFlicker },
                        set: { model.setPreventIdleFlicker($0) }
                    )
                )
            }

            Divider()
                .padding(.vertical, 12)

            launchAtLoginRow

            footer
                .padding(.top, 14)
        }
        .padding(16)
        .frame(width: 344)
        .onAppear { model.refreshNow() }
    }

    // MARK: - Sections

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.orange, Color.yellow.opacity(0.92)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 32, height: 32)
                Image(systemName: "sun.max.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .opacity(snapshot.available ? 1 : 0.45)

            VStack(alignment: .leading, spacing: 1) {
                Text(L10n.t("Touch Bar"))
                    .font(.system(size: 15, weight: .semibold))
                Text(headerSubtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Text(modeLabel)
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(modeColor.opacity(0.16)))
                .foregroundStyle(modeColor)
        }
    }

    private var brightnessBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(headlineText)
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text(nitsText)
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                    Text(stateText)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "sun.min.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                Slider(value: sliderBinding, in: AppSettings.minPercent...AppSettings.maxPercent, step: 1)
                    .tint(accent)
                    .accessibilityLabel(L10n.t("Touch Bar brightness"))
                    .accessibilityValue(L10n.format("%ld percent", Int(displayedPercent.rounded())))

                Image(systemName: "sun.max.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
            }

            HStack(spacing: 8) {
                ForEach(presets, id: \.self) { preset in
                    PresetChip(
                        title: "\(preset)%",
                        accessibilityTitle: L10n.format("%ld%% brightness", preset),
                        selected: model.holdEnabled && abs(model.targetPercent - Double(preset)) < 0.5
                    ) {
                        model.setTargetPercent(Double(preset))
                    }
                }
            }

            if model.holdEnabled && model.targetPercent < AppSettings.lowBrightnessWarningPercent {
                Label(L10n.t("Very low levels can still flicker on affected panels."), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }
        }
    }

    private var launchAtLoginRow: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t("Launch at Login"))
                    .font(.system(size: 13, weight: .medium))
                if let error = model.launchAtLoginError {
                    Text(error)
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                } else if model.launchAtLoginNeedsApproval {
                    Text(L10n.t("Approve in System Settings → General → Login Items."))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Toggle("", isOn: Binding(
                get: { model.launchAtLogin },
                set: { model.setLaunchAtLogin($0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(accent)
            .accessibilityLabel(L10n.t("Launch at Login"))
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button {
                model.restoreAutomatic()
            } label: {
                Label(L10n.t("Restore Automatic"), systemImage: "arrow.uturn.backward")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!model.holdEnabled && snapshot.autoBrightness)
            .help(L10n.t("Hand Touch Bar brightness back to macOS auto-brightness"))

            Spacer()

            Button(L10n.t("Quit")) {
                NSApp.terminate(nil)
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .foregroundStyle(.secondary)
            .keyboardShortcut("q", modifiers: .command)
            .help(L10n.t("Quit TouchBar Control and restore automatic brightness"))
        }
    }
}

// MARK: - Components

private struct PresetChip: View {
    let title: String
    let accessibilityTitle: String
    let selected: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(
                    Capsule().fill(
                        selected
                            ? Color.orange
                            : Color.primary.opacity(hovering ? 0.13 : 0.07)
                    )
                )
                .foregroundStyle(selected ? Color.white : Color.primary)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(accessibilityTitle)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct ToggleRow: View {
    let title: String
    let subtitle: String
    @Binding var isOn: Bool

    private let accent = Color.orange

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(accent)
                .accessibilityLabel(title)
        }
    }
}
