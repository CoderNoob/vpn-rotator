import SwiftUI
import AppKit

extension Color {
    static let bgTop = Color(red: 0.035, green: 0.055, blue: 0.105)
    static let bgBottom = Color(red: 0.055, green: 0.090, blue: 0.170)
    static let cardFill = Color.white.opacity(0.055)
    static let cardStroke = Color.white.opacity(0.09)
    static let accentBlue = Color(red: 0.29, green: 0.56, blue: 1.0)
    static let accentIndigo = Color(red: 0.40, green: 0.34, blue: 0.96)
    static let accentGreen = Color(red: 0.20, green: 0.86, blue: 0.56)
    static let accentRed = Color(red: 1.0, green: 0.38, blue: 0.42)
    static let accentAmber = Color(red: 1.0, green: 0.73, blue: 0.30)
    static let textPrimary = Color.white
    static let textSecondary = Color.white.opacity(0.64)
    static let textTertiary = Color.white.opacity(0.40)
}

struct ContentView: View {
    @EnvironmentObject var manager: VPNManager
    @EnvironmentObject var updates: UpdateManager

    var body: some View {
        ZStack {
            LinearGradient(colors: [.bgTop, .bgBottom], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            Circle()
                .fill(Color.accentBlue.opacity(0.16))
                .frame(width: 430, height: 430)
                .blur(radius: 100)
                .offset(y: -250)
                .allowsHitTesting(false)

            VStack(spacing: 12) {
                header
                connectCard
                if let error = manager.errorMessage {
                    errorBanner(error)
                }
                compareSection
                detailsCard
                Spacer(minLength: 0)
                footer
            }
            .padding(.horizontal, 22)
            .padding(.top, 36)
            .padding(.bottom, 16)
        }
        .frame(width: 520, height: 820)
        .preferredColorScheme(.dark)
        .task {
            await manager.start()
            updates.startAutomaticChecks()
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(LinearGradient(colors: [.accentBlue, .accentIndigo], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 40, height: 40)
                    .shadow(color: Color.accentBlue.opacity(0.45), radius: 10, x: 0, y: 4)
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundColor(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("VPN Rotator")
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                    .foregroundColor(.textPrimary)
                Text("Full-device tunnel · rotating IP & port")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            HStack(spacing: 6) {
                Image(systemName: manager.killSwitchActive ? "lock.shield.fill" : "lock.shield")
                    .font(.system(size: 11.5, weight: .semibold))
                Text(manager.killSwitchActive ? "Kill switch on" : "Kill switch off")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundColor(manager.killSwitchActive ? .accentGreen : .textSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Capsule().fill(manager.killSwitchActive ? Color.accentGreen.opacity(0.12) : Color.white.opacity(0.06)))
            .overlay(Capsule().stroke(manager.killSwitchActive ? Color.accentGreen.opacity(0.38) : Color.white.opacity(0.08), lineWidth: 1))
        }
    }

    // MARK: - Connect card

    private var headline: String {
        switch manager.phase {
        case .connected: return "Connected & protected"
        case .connecting: return "Connecting…"
        case .disconnecting: return "Disconnecting…"
        case .failed: return "Connection failed"
        case .disconnected: return "Not connected"
        }
    }

    private var ringColor: Color {
        switch manager.phase {
        case .connected: return .accentGreen
        case .connecting, .disconnecting: return .accentAmber
        case .failed: return .accentRed
        case .disconnected: return .accentBlue
        }
    }

    private var buttonColors: [Color] {
        switch manager.phase {
        case .connected:
            return [Color(red: 1.0, green: 0.42, blue: 0.42), Color(red: 0.82, green: 0.18, blue: 0.28)]
        case .connecting, .disconnecting:
            return [Color(red: 0.36, green: 0.40, blue: 0.52), Color(red: 0.24, green: 0.27, blue: 0.38)]
        default:
            return [Color(red: 0.34, green: 0.62, blue: 1.0), Color(red: 0.30, green: 0.28, blue: 0.92)]
        }
    }

    private var connectCard: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(ringColor.opacity(0.22))
                    .frame(width: 164, height: 164)
                    .blur(radius: 26)
                Circle()
                    .stroke(Color.white.opacity(0.07), lineWidth: 1)
                    .frame(width: 148, height: 148)
                Circle()
                    .stroke(ringColor.opacity(manager.phase == .connected ? 0.65 : 0.30), lineWidth: 2.5)
                    .frame(width: 148, height: 148)

                Button(action: { manager.toggle() }) {
                    ZStack {
                        Circle()
                            .fill(LinearGradient(colors: buttonColors, startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 126, height: 126)
                            .shadow(color: (manager.phase == .connected ? Color.accentRed : Color.accentBlue).opacity(0.45), radius: 16, x: 0, y: 8)
                        Circle()
                            .stroke(LinearGradient(colors: [Color.white.opacity(0.40), Color.white.opacity(0.02)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                            .frame(width: 126, height: 126)

                        if manager.busy {
                            VStack(spacing: 8) {
                                ProgressView()
                                    .progressViewStyle(.circular)
                                    .controlSize(.large)
                                    .tint(.white)
                                Text(manager.phase == .disconnecting ? "STOPPING" : "WORKING")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .tracking(1.3)
                                    .foregroundColor(.white.opacity(0.85))
                            }
                        } else {
                            VStack(spacing: 5) {
                                Image(systemName: manager.phase == .connected ? "stop.fill" : "power")
                                    .font(.system(size: 29, weight: .bold))
                                Text(manager.phase == .connected ? "Disconnect" : "Connect")
                                    .font(.system(size: 14.5, weight: .bold, design: .rounded))
                            }
                            .foregroundColor(.white)
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(manager.busy)
                .help(manager.phase == .connected ? "Disconnect and restore your original connection" : "Connect through a new IP and a never-used port")
            }
            .frame(height: 150)

            VStack(spacing: 3) {
                Text(headline)
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundColor(.textPrimary)
                Text(manager.statusText)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(height: 30, alignment: .top)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
        .padding(.bottom, 12)
        .padding(.horizontal, 16)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.cardFill))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color.cardStroke, lineWidth: 1))
    }

    // MARK: - Error banner

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.accentAmber)
                .padding(.top, 1)
            Text(message)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(Color.white.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: { manager.errorMessage = nil }) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.textSecondary)
                    .padding(2)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.accentAmber.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.accentAmber.opacity(0.30), lineWidth: 1))
    }

    // MARK: - IP comparison

    private var compareSection: some View {
        VStack(spacing: 8) {
            HStack(spacing: 9) {
                IPCard(title: "This Mac", icon: "wifi", info: manager.realInfo, tint: .accentBlue, isVPN: false, active: false)
                VStack(spacing: 4) {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(manager.phase == .connected ? .accentGreen : .textTertiary)
                    Text("VPN")
                        .font(.system(size: 8.5, weight: .bold))
                        .tracking(0.7)
                        .foregroundColor(.textTertiary)
                }
                .frame(width: 28)
                IPCard(title: "VPN connection", icon: "lock.shield.fill", info: manager.vpnInfo, tint: .accentGreen, isVPN: true, active: manager.phase == .connected)
            }
            badgeRow
                .frame(height: 18)
        }
    }

    @ViewBuilder
    private var badgeRow: some View {
        if manager.phase == .connected, let vpn = manager.vpnInfo, let real = manager.realInfo {
            HStack(spacing: 12) {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                    Text("IP changed")
                }
                .foregroundColor(.accentGreen)

                if let locationBadge = locationChangeBadge(vpn: vpn, real: real) {
                    locationBadge
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 10.5, weight: .semibold))
        } else {
            HStack(spacing: 5) {
                Image(systemName: "arrow.triangle.2.circlepath")
                Text("New IP and a never-reused port on every Connect")
                Spacer(minLength: 0)
            }
            .font(.system(size: 10.5, weight: .medium))
            .foregroundColor(.textTertiary)
        }
    }

    private func locationChangeBadge(vpn: IPInfo, real: IPInfo) -> AnyView? {
        guard !vpn.city.isEmpty, !real.city.isEmpty else { return nil }
        let sameCity = vpn.city.caseInsensitiveCompare(real.city) == .orderedSame
        let sameCountry = vpn.country.caseInsensitiveCompare(real.country) == .orderedSame
        if sameCity && sameCountry {
            return AnyView(HStack(spacing: 5) {
                Image(systemName: "mappin.circle")
                Text("Location unchanged (nearest server)")
            }
            .foregroundColor(.accentAmber))
        }
        let from = real.city
        let to = vpn.city
        return AnyView(HStack(spacing: 5) {
            Image(systemName: "location.fill")
            Text("Location: \(from) → \(to)")
        }
        .foregroundColor(.accentGreen))
    }

    // MARK: - Details

    private var detailsCard: some View {
        VStack(spacing: 0) {
            detailRow(
                icon: "server.rack",
                label: "Server",
                value: manager.activeConfigName ?? serverSummary
            )
            divider
            detailRow(
                icon: "network",
                label: "Endpoint",
                value: manager.activeEndpoint ?? "Chosen automatically",
                mono: manager.activeEndpoint != nil
            )
            divider
            detailRow(
                icon: "number",
                label: "Local UDP port",
                value: manager.activePort.map { "\($0)  ·  never reused" } ?? "Fresh random port each Connect",
                valueColor: manager.activePort == nil ? .textSecondary : .textPrimary,
                mono: manager.activePort != nil
            )
            divider
            SessionRow(since: manager.connectedSince)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.cardFill))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.cardStroke, lineWidth: 1))
    }

    private var serverSummary: String {
        let count = manager.configs.count
        if count == 0 { return "No configs loaded" }
        return "\(count) server config\(count == 1 ? "" : "s") ready"
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.06))
            .frame(height: 1)
    }

    private func detailRow(icon: String, label: String, value: String, valueColor: Color = .textPrimary, mono: Bool = false) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.textTertiary)
                .frame(width: 16)
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(.textSecondary)
                .frame(width: 102, alignment: .leading)
            Spacer(minLength: 6)
            Text(value)
                .font(.system(size: 11.5, weight: .semibold, design: mono ? .monospaced : .rounded))
                .foregroundColor(valueColor)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.vertical, 7)
        .help(value)
    }

    // MARK: - Footer

    private var statsLine: String {
        let servers = manager.configs.count
        let ips = manager.state.usedIPs.count
        let ports = manager.state.usedPorts.count
        return "\(servers) server\(servers == 1 ? "" : "s") · \(ips) unique IP\(ips == 1 ? "" : "s") used · \(ports) unique port\(ports == 1 ? "" : "s") used"
    }

    private var hintLine: String {
        if manager.configs.count <= 1 {
            return "Only the free Cloudflare WARP profile is loaded: each Connect gets a fresh IP and port, but it stays near your region. Add WireGuard .conf files from other countries to rotate your location."
        }
        return "Each Connect picks the next unused server, randomizes the local UDP port, verifies the new exit IP, and refuses to stay connected if traffic would leak."
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Button(action: { manager.addConfigs() }) {
                    Label("Add Configs…", systemImage: "plus")
                }
                .buttonStyle(SmallButtonStyle())

                Button(action: { manager.openConfigsFolder() }) {
                    Label("Configs Folder", systemImage: "folder")
                }
                .buttonStyle(SmallButtonStyle())

                Button(action: { Task { await updates.checkForUpdates(userInitiated: true) } }) {
                    Label("Updates", systemImage: "arrow.down.circle")
                }
                .buttonStyle(SmallButtonStyle())
                .disabled(updates.isBusy)
                .opacity(updates.isBusy ? 0.55 : 1)

                Spacer(minLength: 0)

                Button(action: { manager.refresh() }) {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(SmallButtonStyle())
                .disabled(manager.busy || manager.phase == .connected)
                .opacity(manager.busy || manager.phase == .connected ? 0.45 : 1)
            }

            if let activity = updates.activityText {
                HStack(spacing: 7) {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .controlSize(.small)
                        .tint(.accentBlue)
                    Text(activity)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }

            HStack(spacing: 6) {
                Circle()
                    .fill(Color.accentGreen)
                    .frame(width: 5, height: 5)
                Text(statsLine)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }

            Text(hintLine)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            if let bad = manager.invalidConfigs.first {
                Text("Skipped \(manager.invalidConfigs.count) invalid config\(manager.invalidConfigs.count == 1 ? "" : "s"): \(bad)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.accentAmber)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - IP card

struct IPCard: View {
    let title: String
    let icon: String
    let info: IPInfo?
    let tint: Color
    let isVPN: Bool
    let active: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(tint)
                Text(title.uppercased())
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(0.7)
                    .foregroundColor(.textSecondary)
                Spacer(minLength: 0)
                if active {
                    Circle()
                        .fill(tint)
                        .frame(width: 6, height: 6)
                        .shadow(color: tint.opacity(0.8), radius: 4)
                }
            }
            Text(info?.ip ?? "—")
                .font(.system(size: 19, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(info == nil ? .textTertiary : .textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .textSelection(.enabled)
            HStack(spacing: 4) {
                Image(systemName: "mappin.and.ellipse")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(.textTertiary)
                Text(locationText)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.textSecondary)
                    .lineLimit(1)
            }
            Text(info?.ispLine ?? " ")
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(.textTertiary)
                .lineLimit(1)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isVPN && active ? tint.opacity(0.10) : Color.white.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(isVPN && active ? tint.opacity(0.45) : Color.white.opacity(0.07), lineWidth: 1)
        )
    }

    private var locationText: String {
        guard let info = info else {
            return isVPN ? "Connect to see VPN location" : "Checking…"
        }
        return info.locationLine
    }
}

// MARK: - Session timer row

struct SessionRow: View {
    let since: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 8) {
                Image(systemName: "clock")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.textTertiary)
                    .frame(width: 16)
                Text("Session")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.textSecondary)
                    .frame(width: 102, alignment: .leading)
                Spacer(minLength: 6)
                Text(since.map { Self.format(start: $0, now: context.date) } ?? "—")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(since == nil ? .textSecondary : .textPrimary)
            }
            .padding(.vertical, 7)
        }
    }

    static func format(start: Date, now: Date) -> String {
        let total = max(0, Int(now.timeIntervalSince(start)))
        return String(format: "%02d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
    }
}

// MARK: - Button style

struct SmallButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundColor(Color.white.opacity(configuration.isPressed ? 0.7 : 0.92))
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.white.opacity(configuration.isPressed ? 0.13 : 0.07))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Color.white.opacity(0.10), lineWidth: 1)
            )
    }
}
