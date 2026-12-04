import AppKit
import SwiftUI

struct RulesView: View {
    @ObservedObject var model: MelatoninModel

    private let lavender = Color(red: 0.42, green: 0.34, blue: 0.75)

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 48, height: 48)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(Copy.builtInDisplay.text)
                        .font(.title2.weight(.semibold))
                    Label(model.message, systemImage: model.dimmed ? "moon.fill" : "circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(Copy.brightnessRules.text)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text(Copy.restoreWhenNoRule.text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    VStack(spacing: 0) {
                        ruleRow(
                            icon: "laptopcomputer",
                            title: Copy.lidClose.text,
                            detail: model.activity.lid ? Copy.active.text : Copy.lidPrerequisite.text,
                            isActive: model.activity.lid,
                            enabled: Binding(get: { model.rules.lidEnabled }, set: model.setLidEnabled)
                        ) { EmptyView() }

                        ForEach(model.rules.external) { rule in
                            Divider().padding(.leading, 48)
                            ruleRow(
                                icon: "display",
                                title: rule.display.label,
                                detail: displayStatus(rule),
                                isActive: model.activity.external.contains(rule.id),
                                enabled: Binding(
                                    get: { model.rules.external.first(where: { $0.id == rule.id })?.isEnabled == true },
                                    set: { model.setDisplayRuleEnabled(rule.id, to: $0) }
                                )
                            ) {
                                Button {
                                    model.removeDisplayRule(rule.id)
                                } label: {
                                    Image(systemName: "minus.circle")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(Copy.removeDisplayRule.with(rule.display.label))
                                .help(Copy.removeRule.text)
                            }
                        }
                    }
                    .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 12))

                    VStack(alignment: .leading, spacing: 8) {
                        Text(Copy.addExternalDisplay.text)
                            .font(.subheadline.weight(.semibold))
                        if model.unconfiguredDisplays.isEmpty {
                            Text(Copy.connectDisplayFirst.text)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(model.unconfiguredDisplays) { display in
                            HStack(spacing: 12) {
                                Label(model.displayLabel(display), systemImage: "display")
                                    .layoutPriority(1)
                                Spacer()
                                Button(Copy.add.text) { model.addDisplay(display) }
                                    .accessibilityLabel(Copy.addDisplay.with(model.displayLabel(display)))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(.quaternary.opacity(0.22), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }
            Divider()
            Toggle(Copy.launchAtLogin.text, isOn: Binding(get: { model.loginEnabled }, set: model.setLoginEnabled))
                .toggleStyle(.checkbox)
        }
        .padding(24)
        .frame(minWidth: 480, minHeight: 420)
        .tint(lavender)
    }

    private func displayStatus(_ rule: ExternalDisplayRule) -> String {
        if model.activity.external.contains(rule.id) { return Copy.connectedActive.text }
        return rule.display.isConnected(in: model.connected) ? Copy.connected.text : Copy.disconnected.text
    }

    private func ruleRow<Actions: View>(
        icon: String,
        title: String,
        detail: String,
        isActive: Bool,
        enabled: Binding<Bool>,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .frame(width: 24)
                .foregroundStyle(isActive ? lavender : .secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.body.weight(.medium))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .layoutPriority(1)
            Spacer(minLength: 8)
            Toggle(title, isOn: enabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .accessibilityLabel(title)
            actions()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
    }
}
