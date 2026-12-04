import MonitorCore
import SwiftUI

/// Fenêtre détaillée : barre latérale par lanceur, liste au centre, détail de la ligne choisie à droite.
struct DetailView: View {
    @ObservedObject var model: PanelModel
    var staticRender = false

    var body: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            Divider()
            HStack(spacing: 0) {
                sidebar
                    .frame(width: 195)
                    .background(Color.primary.opacity(0.035))
                Divider()
                list
                    .frame(minWidth: 320, maxWidth: .infinity)
                Divider()
                Inspector(entry: model.selectedEntry, now: model.snapshot?.date ?? Date(), model: model,
                          staticRender: staticRender)
                    .frame(width: 290)
                    .background(Color.primary.opacity(0.02))
            }
            Divider()
            footer
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
        }
        .frame(minWidth: 760, minHeight: 480)
    }

    // MARK: Barre du haut

    private var topBar: some View {
        HStack(spacing: 14) {
            HealthLine(health: Health(load: model.load, entries: model.entries))
                .layoutPriority(1)
            Spacer(minLength: 8)
            MiniGauges(load: model.load)
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Nom, projet, port…", text: $model.search)
                    .textFieldStyle(.plain)
                if !model.search.isEmpty {
                    Button { model.search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.tertiary)
                        .help("Effacer la recherche")
                }
            }
            .font(.system(size: 12))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(width: 190)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
            SortToggle(model: model)
        }
    }

    // MARK: Barre latérale

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            sidebarItem(.all, label: "Tout", count: model.entries.count)
            sidebarItem(.servers, label: "Serveurs locaux", count: model.localServers.count)
            Text("LANCÉ PAR")
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 10)
                .padding(.top, 12)
                .padding(.bottom, 3)
            ForEach(Launcher.allCases) { launcher in
                let count = model.entries(for: launcher).count
                if count > 0 { sidebarItem(.launcher(launcher), label: launcher.label, count: count) }
            }
            Spacer()
        }
        .padding(8)
    }

    private func sidebarItem(_ scope: WindowScope, label: String, count: Int) -> some View {
        let selected = model.scope == scope
        return Button {
            model.scope = scope
        } label: {
            HStack(spacing: 8) {
                if scope == .servers {
                    Image(systemName: "network")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 10, height: 10)
                } else {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(scope.launcher?.color ?? Color.secondary)
                        .frame(width: 10, height: 10)
                        .opacity(scope.launcher == nil ? 0.5 : 1)
                }
                Text(label).font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                Spacer()
                Text("\(count)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(selected ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help(scope))
    }

    private func help(_ scope: WindowScope) -> String {
        switch scope {
        case .all: return "Tout ce qui tourne"
        case .servers: return "Tout ce qu'on peut joindre sur ce Mac : serveurs de dev, conteneurs, apps qui écoutent sur un port"
        case let .launcher(launcher): return help(launcher)
        }
    }

    private func help(_ launcher: Launcher) -> String {
        switch launcher {
        case .claude: return "Lancé par une session Claude (Claude Code ou l'app)"
        case .codex: return "Lancé par une session Codex"
        case .orphan: return "Lancé par une session aujourd'hui fermée : à vérifier"
        case .you: return "Lancé depuis un terminal ou un éditeur (Terminal, VS Code…)"
        case .docker: return "Conteneurs Docker"
        case .apps: return "Apps ouvertes et ce qu'elles lancent"
        case .macos: return "Services et processus de macOS"
        }
    }

    // MARK: Liste

    private var list: some View {
        ScrollView {
            let entries = model.visibleEntries
            VStack(alignment: .leading, spacing: 14) {
                if model.snapshot == nil {
                    placeholder("Analyse en cours…")
                } else if entries.isEmpty {
                    placeholder(model.search.isEmpty ? "Rien ici pour le moment" : "Aucun résultat pour « \(model.search) »")
                } else if model.scope == .servers {
                    ForEach(Entries.localServerSections(entries), id: \.title) { kind in
                        let group = entries.filter { kind.kinds.contains($0.kind) }
                        if !group.isEmpty {
                            section(header: kindHeader(kind.title), summary: launcherSummary(group), group,
                                    showLauncher: true)
                        }
                    }
                } else if model.scope == .all {
                    ForEach(Entries.launchers(entries, by: model.sortOrder)) { launcher in
                        let group = entries.filter { $0.launcher == launcher }
                        if !group.isEmpty {
                            section(header: AnyView(LauncherTag(launcher: launcher)), summary: launcherSummary(group), group)
                        }
                    }
                } else {
                    ForEach(kindSections, id: \.title) { kind in
                        let group = entries.filter { kind.kinds.contains($0.kind) }
                        if !group.isEmpty {
                            section(header: kindHeader(kind.title), summary: launcherSummary(group), group)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 12)
        }
    }

    private var kindSections: [(title: String, kinds: Set<Entry.Kind>)] {
        [("Serveurs", [.server]), ("Scripts et processus", [.process]), ("Apps", [.app]),
         ("Ports des apps", [.port]), ("Conteneurs", [.container])]
    }

    private func kindHeader(_ title: String) -> AnyView {
        AnyView(Text(title.uppercased())
            .font(.system(size: 10.5, weight: .semibold)).tracking(0.4)
            .foregroundStyle(.secondary))
    }

    private func section(header: AnyView, summary: String, _ entries: [Entry], showLauncher: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack {
                header
                Spacer()
                Text(summary)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 3)
            ForEach(entries) { entry in
                EntryRow(entry: entry, model: model, staticRender: staticRender, selectable: true,
                         showLauncher: showLauncher)
            }
        }
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 200)
    }

    // MARK: Pied

    private var footer: some View {
        HStack(spacing: 10) {
            if let date = model.snapshot?.date {
                if staticRender {
                    Text("Actualisé à \(date.formatted(date: .omitted, time: .standard))")
                } else {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text("Actualisé il y a \(max(0, Int(context.date.timeIntervalSince(date)))) s")
                    }
                }
            }
            Text("CPU : part du Mac entier").foregroundStyle(.tertiary)
            Spacer()
            Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.plain)
                .help("Actualiser")
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
    }
}

/// Détail de la ligne choisie : ce que c'est, qui l'a lancé, ce que provoque l'arrêt, puis les faits.
struct Inspector: View {
    let entry: Entry?
    let now: Date
    @ObservedObject var model: PanelModel
    var staticRender = false

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_CH")
        formatter.dateFormat = "dd.MM 'à' HH:mm"
        return formatter
    }()

    var body: some View {
        if let entry {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(entry.title)
                            .font(.system(size: 15, weight: .semibold))
                            .textSelection(.enabled)
                        HStack(spacing: 6) {
                            LauncherTag(launcher: entry.launcher)
                            if let started = entry.startedAt {
                                Text("il y a \(Durations.short(now.timeIntervalSince(started)))")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    Text(entry.explanation)
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
                    EntryActions(entry: entry, model: model, staticRender: staticRender, emphasized: true, large: true)
                    facts(entry)
                }
                .padding(14)
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "cursorarrow.click.2")
                    .font(.system(size: 22))
                    .foregroundStyle(.tertiary)
                Text("Choisis une ligne pour voir ce que c'est, qui l'a lancée et ce que provoque l'arrêt.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func facts(_ entry: Entry) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            line("Nom") { Text(entry.technicalName).textSelection(.enabled) }
            if let origin = entry.origin, !origin.chain.isEmpty, origin.kind != .service {
                line("Chaîne") {
                    Text(origin.chain.joined(separator: " ← "))
                        .lineLimit(4)
                        .truncationMode(.middle)
                        .help("Processus parents, du plus proche au plus lointain")
                }
            }
            if let started = entry.startedAt {
                line("Depuis") { Text(Self.dateFormatter.string(from: started)) }
            }
            if !entry.ports.isEmpty {
                line("Ports") { Text(entry.ports.map(String.init).joined(separator: ", ")) }
            }
            if let cwd = entry.cwd, cwd != "/" {
                line("Dossier") {
                    Button {
                        NSWorkspace.shared.open(URL(fileURLWithPath: cwd, isDirectory: true))
                    } label: {
                        Text(cwd)
                            .foregroundStyle(Color.accentColor)
                            .lineLimit(3)
                            .truncationMode(.middle)
                            .multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.plain)
                    .help("Ouvrir dans le Finder")
                }
            }
            if let branch = entry.branch { line("Branche") { Text(branch) } }
            if !entry.command.isEmpty {
                line("Commande") {
                    Text(entry.command)
                        .lineLimit(6)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
            }
            if entry.kind != .container {
                line("CPU") { Text("\(Format.processCPU(entry.cpu)) du Mac") }
                line("Mémoire") { Text(Format.memory(kilobytes: entry.rssKB)) }
            }
            if !entry.pids.isEmpty {
                line(entry.pids.count > 1 ? "PID (\(entry.pids.count))" : "PID") {
                    Text(entry.pids.prefix(12).map(String.init).joined(separator: ", ")
                         + (entry.pids.count > 12 ? "…" : ""))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
        .font(.system(size: 11.5))
    }

    private func line<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 66, alignment: .leading)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
