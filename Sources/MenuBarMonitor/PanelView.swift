import MonitorCore
import SwiftUI

/// Panneau compact de la barre des menus, rangé par lanceur : Claude, Codex, Plus de session et Toi ligne par ligne,
/// Docker, Apps et macOS sur une ligne de résumé. Tout le détail est dans la fenêtre (`DetailView`).
struct PanelView: View {
    @ObservedObject var model: PanelModel
    /// Ouvre la fenêtre sur tout, sur les serveurs locaux ou sur un lanceur.
    var open: (WindowScope) -> Void = { _ in }
    var quit: () -> Void = {}
    /// Rendu figé pour l'aperçu PNG.
    var staticRender = false

    /// Lignes au plus par lanceur détaillé.
    static let rowsPerLauncher = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                HealthLine(health: Health(load: model.load, entries: model.entries), stacked: true)
                MiniGauges(load: model.load)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)
            Divider()
            if model.snapshot != nil {
                VStack(alignment: .leading, spacing: 8) {
                    if !model.localServers.isEmpty { serversLine(model.localServers) }
                    ForEach(Entries.launchers(model.entries, by: model.sortOrder)) { launcher in
                        let entries = model.entries(for: launcher)
                        if !entries.isEmpty { section(launcher, entries) }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 9)
            } else {
                Text("Analyse en cours…")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
            }
            Divider()
            HStack(spacing: 12) {
                Button { open(.all) } label: {
                    Text("Tout voir")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Ouvrir la fenêtre détaillée : tout ce qui tourne, avec le détail de chaque ligne")
                Spacer()
                SortToggle(model: model)
                Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain)
                    .help("Actualiser")
                Button("Quitter", action: quit)
                    .buttonStyle(.plain)
                    .help("Quitter MenuBar Monitor")
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(width: 360)
    }

    @ViewBuilder
    private func section(_ launcher: Launcher, _ entries: [Entry]) -> some View {
        let notable = entries.filter(\.isNotable)
        if launcher.isDetailedInPanel, !notable.isEmpty {
            VStack(alignment: .leading, spacing: 1) {
                header(launcher, summary: launcherSummary(entries))
                let shown = Entries.top(notable, Self.rowsPerLauncher, by: model.sortOrder)
                ForEach(shown) { entry in
                    EntryRow(entry: entry, model: model, staticRender: staticRender)
                }
                let hidden = entries.count - min(notable.count, Self.rowsPerLauncher)
                if hidden > 0 {
                    Button { open(.launcher(launcher)) } label: {
                        Text(hidden == 1 ? "+ 1 autre" : "+ \(hidden) autres")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Voir tout ce que \(launcher.label) fait tourner")
                }
            }
        } else {
            summaryLine(launcher, entries)
        }
    }

    private func header(_ launcher: Launcher, summary: String) -> some View {
        HStack(spacing: 6) {
            LauncherTag(launcher: launcher)
            Spacer()
            Text(summary)
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 2)
    }

    /// « Serveurs locaux  :5173 :3000 · 6 autres ports » : ouvre la fenêtre sur tout ce qui écoute sur un port.
    private func serversLine(_ servers: [Entry]) -> some View {
        let dev = servers.filter { $0.kind == .server }
        let others = servers.count - dev.count
        var parts: [String] = []
        if !dev.isEmpty {
            let ports = dev.compactMap(\.ports.first).sorted()
            parts.append(ports.prefix(4).map { ":\($0)" }.joined(separator: " ") + (ports.count > 4 ? " …" : ""))
        }
        if others > 0 {
            parts.append(dev.isEmpty ? "\(others) en écoute" : (others == 1 ? "1 autre" : "\(others) autres"))
        }
        return Button { open(.servers) } label: {
            HStack(spacing: 7) {
                Label("Serveurs locaux", systemImage: "network")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                Text(parts.joined(separator: " · "))
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(dev.count) serveur\(dev.count > 1 ? "s" : "") de dev, \(others) autre\(others > 1 ? "s" : "") en écoute sur un port. Cliquer pour tout voir.")
    }

    /// Docker, Apps, macOS (ou un lanceur sans rien de notable) : une ligne qui ouvre la fenêtre sur ce lanceur.
    private func summaryLine(_ launcher: Launcher, _ entries: [Entry]) -> some View {
        let names = entries.sorted { $0.cpu > $1.cpu }.prefix(3).map(\.title).joined(separator: ", ")
        let cpu = entries.reduce(0) { $0 + $1.cpu }
        return Button { open(.launcher(launcher)) } label: {
            HStack(spacing: 7) {
                LauncherTag(launcher: launcher)
                Text(names)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Text(Format.processCPU(cpu))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(launcherSummary(entries)). Cliquer pour voir le détail.")
    }
}

struct SortToggle: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        HStack(spacing: 0) {
            sortButton("A–Z", selected: model.sortOrder == .name) { model.sortOrder = .name }
            sortButton("CPU", selected: model.sortOrder == .cpu) { model.sortOrder = .cpu }
            sortButton("Mémoire", selected: model.sortOrder == .memory) { model.sortOrder = .memory }
        }
        .padding(2)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
        .help("Trier par nom, par CPU ou par mémoire (le chiffre qui sert au tri est en gras dans chaque ligne)")
    }

    private func sortButton(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(selected ? .primary : .secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(selected ? Color(nsColor: .controlBackgroundColor) : .clear,
                            in: RoundedRectangle(cornerRadius: 4.5))
                .shadow(color: .black.opacity(selected ? 0.08 : 0), radius: 0.5, y: 0.5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
