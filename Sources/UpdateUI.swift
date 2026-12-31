import SwiftUI
import AppKit

enum UpdatePromptChoice {
    case yes, no, later
}

enum UpdateMessageStyle {
    case success, info, warning, error
}

/// Observable state rendered by the update progress panel.
final class UpdateProgressModel: ObservableObject {
    @Published var stage: String
    @Published var detail: String
    @Published var fraction: Double?

    init(stage: String, detail: String, fraction: Double? = nil) {
        self.stage = stage
        self.detail = detail
        self.fraction = fraction
    }
}

// MARK: - Shared styling

private extension View {
    func updateDialogCard(width: CGFloat) -> some View {
        self
            .frame(width: width, alignment: .leading)
            .background(UpdateDialogBackground())
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.20), Color.white.opacity(0.06)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            )
            .environment(\.colorScheme, .dark)
    }
}

private struct UpdateDialogBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.072, green: 0.102, blue: 0.182),
                    Color(red: 0.040, green: 0.058, blue: 0.108)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            Circle()
                .fill(Color.accentBlue.opacity(0.17))
                .frame(width: 280, height: 280)
                .blur(radius: 80)
                .offset(x: -140, y: -170)
            Circle()
                .fill(Color.accentIndigo.opacity(0.11))
                .frame(width: 220, height: 220)
                .blur(radius: 70)
                .offset(x: 165, y: 175)
        }
    }
}

private struct UpdateAppIcon: View {
    var size: CGFloat = 56

    var body: some View {
        Group {
            if let icon = NSApp.applicationIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                        .fill(LinearGradient(colors: [.accentBlue, .accentIndigo], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.system(size: size * 0.46, weight: .semibold))
                        .foregroundColor(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .shadow(color: Color.black.opacity(0.38), radius: 10, x: 0, y: 5)
    }
}

private enum DialogButtonKind {
    case primary, secondary, quiet
}

private struct DialogPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.86 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct DialogButton: View {
    let title: String
    let kind: DialogButtonKind
    var minWidth: CGFloat = 78
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .foregroundColor(foreground)
                .frame(minWidth: minWidth)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(background)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(stroke, lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(DialogPressStyle())
        .onHover { hovering = $0 }
    }

    private var foreground: Color {
        switch kind {
        case .primary: return .white
        case .secondary: return Color.white.opacity(hovering ? 1.0 : 0.90)
        case .quiet: return Color.white.opacity(hovering ? 0.86 : 0.56)
        }
    }

    @ViewBuilder private var background: some View {
        switch kind {
        case .primary:
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.35, green: 0.62, blue: 1.0),
                            Color(red: 0.33, green: 0.31, blue: 0.94)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .shadow(color: Color.accentBlue.opacity(hovering ? 0.55 : 0.34), radius: hovering ? 12 : 8, x: 0, y: 3)
        case .secondary:
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(hovering ? 0.14 : 0.075))
        case .quiet:
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(hovering ? 0.07 : 0.0))
        }
    }

    private var stroke: Color {
        switch kind {
        case .primary: return Color.white.opacity(0.24)
        case .secondary: return Color.white.opacity(hovering ? 0.20 : 0.12)
        case .quiet: return Color.white.opacity(hovering ? 0.08 : 0.0)
        }
    }
}

// MARK: - Update prompt

struct UpdatePromptView: View {
    let release: UpdateRelease
    let currentVersion: String
    let onChoose: (UpdatePromptChoice) -> Void

    private var notes: String {
        release.notes.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 14) {
                UpdateAppIcon(size: 56)
                VStack(alignment: .leading, spacing: 5) {
                    Text("A New Update Is Available")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundColor(.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Text("v\(release.version)")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundColor(.accentGreen)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.accentGreen.opacity(0.14)))
                            .overlay(Capsule().stroke(Color.accentGreen.opacity(0.36), lineWidth: 1))
                        Text("You have \(currentVersion)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.textSecondary)
                    }
                }
                Spacer(minLength: 0)
            }

            Text("Download?")
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundColor(.textPrimary)
                .padding(.top, 18)

            Text("VPN Rotator \(release.version) is available — you have \(currentVersion).")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)

            if !notes.isEmpty {
                notesBox
                    .padding(.top, 14)
            }

            HStack(spacing: 8) {
                DialogButton(title: "Later", kind: .quiet, minWidth: 64) {
                    onChoose(.later)
                }
                .keyboardShortcut(.cancelAction)

                Spacer(minLength: 0)

                DialogButton(title: "No", kind: .secondary) {
                    onChoose(.no)
                }

                DialogButton(title: "Yes", kind: .primary, minWidth: 88) {
                    onChoose(.yes)
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 20)
        }
        .padding(24)
        .updateDialogCard(width: 430)
    }

    private var notesText: some View {
        Text(notes)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundColor(Color.white.opacity(0.78))
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var notesBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("WHAT'S NEW")
                .font(.system(size: 9, weight: .bold))
                .tracking(0.9)
                .foregroundColor(.textTertiary)
            if notes.count > 380 {
                ScrollView(.vertical, showsIndicators: true) {
                    notesText
                        .padding(.trailing, 4)
                }
                .frame(height: 108)
            } else {
                notesText
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }
}

// MARK: - Progress panel

struct UpdateProgressView: View {
    @ObservedObject var model: UpdateProgressModel
    let fromVersion: String
    let toVersion: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                UpdateAppIcon(size: 50)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Updating VPN Rotator")
                        .font(.system(size: 19, weight: .bold, design: .rounded))
                        .foregroundColor(.textPrimary)
                    HStack(spacing: 6) {
                        Text(fromVersion)
                            .foregroundColor(.textSecondary)
                        Image(systemName: "arrow.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.textTertiary)
                        Text(toVersion)
                            .foregroundColor(.accentGreen)
                            .fontWeight(.bold)
                    }
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                }
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Text(model.stage)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    if let fraction = model.fraction {
                        Text("\(Int((min(max(fraction, 0), 1) * 100).rounded()))%")
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(.accentBlue)
                    }
                }
                UpdateProgressBar(fraction: model.fraction)
                Text(model.detail)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
            )
            .padding(.top, 18)

            HStack(spacing: 6) {
                Image(systemName: "checkmark.shield")
                    .font(.system(size: 10, weight: .semibold))
                Text("VPN Rotator will relaunch automatically when the update is ready.")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundColor(.textTertiary)
            .padding(.top, 12)
        }
        .padding(22)
        .updateDialogCard(width: 430)
    }
}

private struct UpdateProgressBar: View {
    let fraction: Double?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.08))
                if let fraction = fraction {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.35, green: 0.62, blue: 1.0),
                                    Color(red: 0.46, green: 0.42, blue: 0.98)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(6, geo.size.width * CGFloat(min(max(fraction, 0), 1))))
                        .animation(.easeInOut(duration: 0.25), value: fraction)
                } else {
                    IndeterminateProgressBar(width: geo.size.width)
                }
            }
        }
        .frame(height: 6)
    }
}

private struct IndeterminateProgressBar: View {
    let width: CGFloat
    @State private var animate = false

    var body: some View {
        let segment = max(44, width * 0.38)
        Capsule()
            .fill(
                LinearGradient(
                    colors: [
                        Color(red: 0.35, green: 0.62, blue: 1.0).opacity(0.0),
                        Color(red: 0.40, green: 0.56, blue: 1.0),
                        Color(red: 0.46, green: 0.42, blue: 0.98).opacity(0.0)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .frame(width: segment, height: 6)
            .offset(x: animate ? width : -segment)
            .onAppear {
                withAnimation(.easeInOut(duration: 1.15).repeatForever(autoreverses: false)) {
                    animate = true
                }
            }
    }
}

// MARK: - Message dialog

struct UpdateMessageView: View {
    let title: String
    let message: String
    let style: UpdateMessageStyle
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 14) {
                ZStack {
                    Circle()
                        .fill(tint.opacity(0.16))
                        .frame(width: 46, height: 46)
                    Circle()
                        .stroke(tint.opacity(0.45), lineWidth: 1)
                        .frame(width: 46, height: 46)
                    Image(systemName: symbol)
                        .font(.system(size: 19, weight: .bold))
                        .foregroundColor(tint)
                }
                Text(title)
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                    .foregroundColor(.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }

            Text(message)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(.textSecondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)

            HStack {
                Spacer(minLength: 0)
                DialogButton(title: "OK", kind: .primary, minWidth: 92) {
                    onDismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 18)
        }
        .padding(24)
        .updateDialogCard(width: 430)
    }

    private var tint: Color {
        switch style {
        case .success: return .accentGreen
        case .info: return .accentBlue
        case .warning: return .accentAmber
        case .error: return .accentRed
        }
    }

    private var symbol: String {
        switch style {
        case .success: return "checkmark"
        case .info: return "info"
        case .warning: return "exclamationmark"
        case .error: return "xmark"
        }
    }
}

// MARK: - Window presenter

final class UpdatePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class UpdateDialogPresenter {
    static let shared = UpdateDialogPresenter()

    private var progressPanel: UpdatePanel?
    private var progressModel: UpdateProgressModel?

    private init() {}

    func prompt(release: UpdateRelease, current: String) -> UpdatePromptChoice {
        NSApp.activate(ignoringOtherApps: true)
        var choice: UpdatePromptChoice = .later
        let view = UpdatePromptView(release: release, currentVersion: current) { selected in
            choice = selected
            NSApp.stopModal(withCode: .OK)
        }
        let panel = makePanel(view: view, width: 430)
        panel.level = .modalPanel
        panel.makeKeyAndOrderFront(nil)
        NSApp.runModal(for: panel)
        panel.orderOut(nil)
        return choice
    }

    func showMessage(title: String, message: String, style: UpdateMessageStyle) {
        NSApp.activate(ignoringOtherApps: true)
        let view = UpdateMessageView(title: title, message: message, style: style) {
            NSApp.stopModal(withCode: .OK)
        }
        let panel = makePanel(view: view, width: 430)
        panel.level = .modalPanel
        panel.makeKeyAndOrderFront(nil)
        NSApp.runModal(for: panel)
        panel.orderOut(nil)
    }

    @discardableResult
    func showProgress(release: UpdateRelease, current: String) -> UpdateProgressModel {
        dismissProgress()
        NSApp.activate(ignoringOtherApps: true)
        let model = UpdateProgressModel(
            stage: "Preparing the update…",
            detail: "Starting download of VPN Rotator \(release.version)."
        )
        let view = UpdateProgressView(model: model, fromVersion: current, toVersion: release.version)
        let panel = makePanel(view: view, width: 430)
        panel.level = .floating
        panel.makeKeyAndOrderFront(nil)
        progressPanel = panel
        progressModel = model
        return model
    }

    func dismissProgress() {
        progressPanel?.orderOut(nil)
        progressPanel = nil
        progressModel = nil
    }

    private func makePanel<V: View>(view: V, width: CGFloat) -> UpdatePanel {
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: 200)
        hosting.layoutSubtreeIfNeeded()
        var size = hosting.fittingSize
        if size.width < width { size.width = width }
        if size.height < 120 { size.height = 200 }

        let panel = UpdatePanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = hosting
        panel.setContentSize(size)

        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.layoutSubtreeIfNeeded()

        let screen = NSApp.keyWindow?.screen ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            let origin = NSPoint(
                x: visible.midX - size.width / 2,
                y: visible.midY - size.height / 2
            )
            panel.setFrameOrigin(origin)
        } else {
            panel.center()
        }
        return panel
    }
}
