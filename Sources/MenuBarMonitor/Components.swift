import MonitorCore
import SwiftUI

// MARK: Lanceurs

extension Launcher {
    var color: Color {
        switch self {
        case .claude: return Color(red: 0.85, green: 0.47, blue: 0.34)
        case .codex: return .primary
        case .orphan: return Color(nsColor: .systemOrange)
        case .you: return Color(nsColor: .systemBlue)
        case .docker: return Color(nsColor: .systemTeal)
        case .apps, .macos: return Color(nsColor: .systemGray)
        }
    }
}

/// Étiquette colorée d'un lanceur (« Claude », « Plus de session »).
struct LauncherTag: View {
    let launcher: Launcher

    var body: some View {
        Text(launcher.label)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(launcher == .codex ? Color.primary : launcher.color)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(launcher.color.opacity(launcher == .codex ? 0.1 : 0.16), in: RoundedRectangle(cornerRadius: 4))
    }
}

/// « 1 serveur · 6 processus · 49 % CPU ».
func launcherSummary(_ entries: [Entry]) -> String {
    func plural(_ count: Int, _ one: String, _ many: String) -> String? {
        count == 0 ? nil : "\(count) \(count == 1 ? one : many)"
    }
    let servers = entries.filter { $0.kind == .server }.count
    let processes = entries.filter { $0.kind == .process || $0.kind == .port }.reduce(0) { $0 + $1.count }
    let apps = entries.filter { $0.kind == .app }.count
    let containers = entries.filter { $0.kind == .container }.count
    var parts = [plural(servers, "serveur", "serveurs"), plural(apps, "app", "apps"),
                 plural(processes, "processus", "processus"), plural(containers, "conteneur", "conteneurs")]
        .compactMap { $0 }
    let cpu = entries.reduce(0) { $0 + $1.cpu }
    if cpu >= 1 { parts.append("\(Format.processCPU(cpu)) CPU") }
    return parts.joined(separator: " · ")
}

// MARK: Verdict

struct Health {
    let level: GaugeIcon.Level
    let headline: String
    let cause: String?

    init(load: SystemLoad, entries: [Entry]) {
        let cpuLevel = GaugeIcon.cpuLevel(load), memoryLevel = GaugeIcon.memoryLevel(load)
        let levels: [GaugeIcon.Level] = [cpuLevel, memoryLevel]
        level = levels.contains(.alert) ? .alert : levels.contains(.warn) ? .warn : .calm
        switch level {
        case .calm: headline = "Ton Mac est tranquille"
        case .warn: headline = "Ton Mac est chargé"
        case .alert: headline = "Ton Mac est saturé"
        }
        if cpuLevel == .calm, memoryLevel != .calm, let top = Entries.topConsumer(entries, byMemory: true) {
            cause = "\(top.0.label) : \(Format.memory(kilobytes: Int(top.1))) de mémoire"
        } else if level != .calm, let top = Entries.topConsumer(entries, byMemory: false) {
            cause = "\(top.0.label) : \(Format.processCPU(top.1)) du CPU"
        } else if level == .calm,
                  let top = Entries.topConsumer(entries.filter { $0.launcher.isDetailedInPanel }, byMemory: false),
                  top.1 >= 10 {
            // Au calme, on ne signale que ce qu'une session ou toi faites tourner (pas les apps ni macOS).
            cause = "Le plus actif : \(top.0.label), \(Format.processCPU(top.1)) du CPU"
        } else {
            cause = nil
        }
    }

    var color: Color {
        switch level {
        case .calm: return Color(nsColor: .systemGreen)
        case .warn: return Color(nsColor: .systemOrange)
        case .alert: return Color(nsColor: .systemRed)
        }
    }
}

/// Pastille, verdict en clair et cause.
struct HealthLine: View {
    let health: Health
    /// Panneau : la cause passe sous le verdict.
    var stacked = false

    var body: some View {
        if stacked {
            VStack(alignment: .leading, spacing: 2) {
                headline
                if let cause = health.cause { causeText(cause).padding(.leading, 16) }
            }
        } else {
            HStack(spacing: 7) {
                headline
                if let cause = health.cause { causeText(cause) }
            }
        }
    }

    private var headline: some View {
        HStack(spacing: 7) {
            Circle().fill(health.color).frame(width: 9, height: 9)
            Text(health.headline).font(.system(size: 13.5, weight: .semibold))
        }
    }

    private func causeText(_ cause: String) -> some View {
        Text(cause)
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
    }
}

/// « CPU ▬▬ 46 %   Mémoire ▬▬▬ 81 % · normale ».
struct MiniGauges: View {
    let load: SystemLoad

    var body: some View {
        HStack(spacing: 14) {
            gauge("CPU", value: load.cpu, level: GaugeIcon.cpuLevel(load), text: Format.percent(load.cpu))
            gauge("Mémoire", value: load.memUsed, level: GaugeIcon.memoryLevel(load),
                  text: "\(Format.percent(load.memUsed)) · \(Format.pressureShort(load.pressure))")
        }
        .font(.system(size: 11.5).monospacedDigit())
        .fixedSize()
        .help("CPU : charge du Mac entier. Mémoire : la couleur suit la pression mémoire, plus parlante que le pourcentage.")
    }

    private func gauge(_ label: String, value: Double, level: GaugeIcon.Level, text: String) -> some View {
        HStack(spacing: 5) {
            Text(label).foregroundStyle(.secondary)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(level == .calm ? Color.accentColor : level == .warn ? .orange : .red)
                    .frame(width: max(4, 48 * min(1, max(0, value))))
            }
            .frame(width: 48, height: 5)
            Text(text)
        }
    }
}

// MARK: Ligne

/// Une entrée : titre lisible, sous-titre, chiffres, Ouvrir et Arrêter (avec confirmation, attente, « Forcer »).
struct EntryRow: View {
    let entry: Entry
    @ObservedObject var model: PanelModel
    var staticRender = false
    /// Fenêtre : la ligne se choisit d'un clic pour l'inspecteur.
    var selectable = false
    /// Vue « Serveurs locaux » : étiquette du lanceur à côté du titre, ports en tête du sous-titre.
    var showLauncher = false
    @State private var hovering = false

    private var selected: Bool { selectable && model.selectedEntryID == entry.id }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(entry.title)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if showLauncher { LauncherTag(launcher: entry.launcher).fixedSize() }
                }
                Text(showLauncher ? Entries.listeningSubtitle(entry) : entry.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { if selectable { model.selectedEntryID = entry.id } }
            .layoutPriority(1)
            if model.state(entry.target) == nil {
                metrics
            }
            EntryActions(entry: entry, model: model, staticRender: staticRender, emphasized: hovering || selected)
                .fixedSize()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(minHeight: 32)
        .background(background, in: RoundedRectangle(cornerRadius: 6))
        .onHover { hovering = $0 }
        .help(entry.explanation)
    }

    private var background: Color {
        if selected { return Color.accentColor.opacity(0.16) }
        return hovering ? Color.primary.opacity(0.055) : .clear
    }

    @ViewBuilder
    private var metrics: some View {
        // Serveur au repos : pas de chiffres dans le panneau, sauf en tri mémoire (sinon l'ordre paraîtrait arbitraire).
        if entry.kind != .server || entry.cpu >= 1 || selectable || model.sortOrder == .memory {
            // Le chiffre qui sert au tri passe en gras ; l'autre reste en retrait.
            let order = model.sortOrder
            VStack(alignment: .trailing, spacing: 1) {
                Text(Format.processCPU(entry.cpu))
                    .fontWeight(order == .cpu ? .semibold : .regular)
                    .foregroundStyle(order == .memory ? .secondary : .primary)
                Text(Format.memory(kilobytes: entry.rssKB))
                    .fontWeight(order == .memory ? .semibold : .regular)
                    .foregroundStyle(order == .memory ? .primary : .secondary)
            }
            .font(.system(size: 11).monospacedDigit())
            .frame(minWidth: 46, alignment: .trailing)
            .fixedSize()
            .opacity(entry.kind == .container ? 0 : 1)
        }
    }
}

/// Boutons Ouvrir et Arrêter, et les états de l'arrêt.
struct EntryActions: View {
    let entry: Entry
    @ObservedObject var model: PanelModel
    var staticRender = false
    var emphasized = false
    /// Inspecteur : boutons plus grands.
    var large = false

    var body: some View {
        HStack(spacing: 6) {
            switch model.state(entry.target) {
            case .none:
                if let url = entry.url {
                    pill("Ouvrir", help: "Ouvrir \(url.absoluteString) dans le navigateur") { NSWorkspace.shared.open(url) }
                }
                if case let .locked(reason) = entry.verdict, large {
                    Label("Protégé", systemImage: "lock.fill")
                        .foregroundStyle(.secondary)
                        .help("Protégé : \(reason)")
                } else if case let .locked(reason) = entry.verdict {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .frame(width: 22)
                        .help("Protégé : \(reason)")
                } else {
                    pill(entry.isGroup ? "Tout arrêter" : "Arrêter", destructive: true, strong: emphasized,
                         help: entry.confirm ? "Arrêter (confirmation demandée)" : "Arrêter tout de suite") {
                        model.tap(entry.target, confirm: entry.confirm)
                    }
                }
            case .confirming:
                Text(entry.isGroup ? "Arrêter les \(entry.count) ?" : "Arrêter ?").foregroundStyle(.secondary)
                pill("Non") { model.cancel(entry.target) }
                pill("Oui", destructive: true, strong: true) { model.perform(entry.target) }
            case .stopping:
                if staticRender { Text("Arrêt…").foregroundStyle(.secondary) } else { ProgressView().controlSize(.small) }
            case .canForce:
                Text("Résiste").foregroundStyle(.secondary)
                pill("Forcer", destructive: true, strong: true, help: "Arrêt immédiat (SIGKILL)") { model.force(entry.target) }
            case let .failed(message):
                Text(message).foregroundStyle(.red).lineLimit(1)
            }
        }
        .font(.system(size: large ? 12.5 : 11.5))
    }

    private func pill(_ title: String, destructive: Bool = false, strong: Bool = false, help: String? = nil,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: large ? 12.5 : 11.5, weight: .medium))
                .foregroundStyle(destructive ? (strong ? Color.white : Color.red) : Color.primary)
                .padding(.horizontal, large ? 12 : 8)
                .padding(.vertical, large ? 4 : 2)
                .background(destructive ? (strong ? Color.red : Color.red.opacity(0.1)) : Color.primary.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help ?? "")
    }
}
