import AppKit
import MonitorCore
import ServiceManagement
import SwiftUI

// Modes en ligne de commande, pour vérifier l'app sans toucher à l'écran :
//   --snapshot                 ce que voit le panneau, en JSON
//   --stop <pid>               arrête un processus avec le même code que le bouton ⏹
//   --force <pid>              arrêt forcé (SIGKILL), comme le bouton « Forcer »
//   --render-preview <png>     dessine le panneau dans une image (ajouter --dark pour le thème sombre)
//                              et l'icône dans <png>-icone.png (calme, chargé, saturé) ; --window : la fenêtre détaillée
//                              (--select servers|claude|codex|orphan|you|docker|apps|macos : serveurs locaux ou lanceur)
//   --report-status-item       (app lancée) indique sur stderr si l'icône est visible et la taille du panneau
//   --self-test-window         (app lancée) ouvre deux fois la fenêtre hors écran, vérifie l'instance unique et le Dock
//   --login-item on|off|status  ouverture de session (SMAppService)
let arguments = CommandLine.arguments

func value(after flag: String) -> String? {
    guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
    return arguments[index + 1]
}

func takeSnapshot() -> Snapshot {
    let sampler = LoadSampler()
    _ = sampler.sample()
    usleep(500_000)
    return Collector.snapshot(load: sampler.sample())
}

if arguments.contains("--snapshot") {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .iso8601
    let data = try encoder.encode(takeSnapshot())
    FileHandle.standardOutput.write(data)
    print()
    exit(0)
}

if let raw = value(after: "--stop") {
    guard let pid = Int32(raw) else { print("PID invalide : \(raw)"); exit(2) }
    let path = Paths.executablePath(pid)
    let result = Stopper.stop(.process(pid: pid, path: path))
    print("\(pid) \(path) → \(result)")
    exit(result == .stopped ? 0 : 1)
}

if let mode = value(after: "--login-item") {
    // Ouverture de session (Réglages Système > Général > Ouverture) : on, off ou status.
    let service = SMAppService.mainApp
    do {
        switch mode {
        case "on": try service.register()
        case "off": try service.unregister()
        case "status": break
        default: print("Usage : --login-item on|off|status"); exit(2)
        }
    } catch {
        print("Échec : \(error.localizedDescription)")
    }
    let labels: [SMAppService.Status: String] = [
        .enabled: "activé", .notRegistered: "non enregistré", .requiresApproval: "à approuver dans Réglages Système",
        .notFound: "introuvable",
    ]
    print("Ouverture de session : \(labels[service.status] ?? "inconnu") (\(Bundle.main.bundlePath))")
    exit(service.status == .enabled || mode == "off" ? 0 : 1)
}

if let raw = value(after: "--force") {
    guard let pid = Int32(raw) else { print("PID invalide : \(raw)"); exit(2) }
    let path = Paths.executablePath(pid)
    let result = Stopper.force(pid: pid, path: path)
    print("\(pid) \(path) → \(result)")
    exit(result == .stopped ? 0 : 1)
}

if let output = value(after: "--render-preview") {
    let dark = arguments.contains("--dark")
    let snapshot = takeSnapshot()
    MainActor.assumeIsolated {
        _ = NSApplication.shared
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let model = PanelModel(sampler: LoadSampler(), snapshot: snapshot)
        if arguments.contains("--demo-states") {
            // Montre aussi les états d'une ligne (confirmation) dans l'aperçu.
            if let item = snapshot.top.first(where: { $0.verdict.isAllowed }) { model.tap(item.target, confirm: true) }
        }
        // Rendu par une vue AppKit hors écran (fenêtre jamais affichée) : ScrollView et contrôles natifs compris.
        let root: AnyView
        var size: NSSize?
        if arguments.contains("--window") {
            // Comme à l'ouverture depuis le panneau : un lanceur (--select <lanceur>) et sa ligne la plus active.
            if let raw = value(after: "--select") {
                if raw == "servers" { model.scope = .servers }
                else if let launcher = Launcher(rawValue: raw) { model.scope = .launcher(launcher) }
            }
            model.selectedEntryID = model.visibleEntries.first { $0.launcher.isDetailedInPanel }?.id
                ?? model.visibleEntries.first?.id
            root = AnyView(DetailView(model: model, staticRender: true))
            size = NSSize(width: 920, height: 620)
        } else {
            root = AnyView(PanelView(model: model, staticRender: true))
        }
        let host = NSHostingView(rootView: root.background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, dark ? .dark : .light))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let offscreen = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 400, height: 400),
                                 styleMask: [.borderless], backing: .buffered, defer: false)
        offscreen.backgroundColor = .windowBackgroundColor
        offscreen.contentView = host
        host.layoutSubtreeIfNeeded()
        let fitting = size ?? host.fittingSize
        offscreen.setContentSize(fitting)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        host.layoutSubtreeIfNeeded()
        print("taille : \(Int(fitting.width))×\(Int(fitting.height)) pt")
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { print("Rendu impossible"); exit(1) }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { print("Rendu impossible"); exit(1) }
        try? png.write(to: URL(fileURLWithPath: output))
        print(output)

        // Icône agrandie ×8 sur fond de barre des menus clair : calme, chargé, saturé.
        let loads = [SystemLoad(cpu: 0.25, memUsed: 0.55, pressure: .normal),
                     SystemLoad(cpu: 0.78, memUsed: 0.6, pressure: .warning),
                     SystemLoad(cpu: 0.95, memUsed: 0.8, pressure: .critical)]
        let scale: CGFloat = 8
        let sheet = NSImage(size: NSSize(width: 13 * scale * 3 + 40 * 4, height: 16 * scale + 40), flipped: false) { rect in
            NSColor(white: 0.93, alpha: 1).setFill()
            rect.fill()
            for (index, load) in loads.enumerated() {
                let icon = GaugeIcon.image(load: load)
                let frame = NSRect(x: 40 + CGFloat(index) * (13 * scale + 40), y: 20, width: 13 * scale, height: 16 * scale)
                icon.draw(in: frame)
            }
            return true
        }
        if let tiff = sheet.tiffRepresentation, let data = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            let iconPath = (output as NSString).deletingPathExtension + "-icone.png"
            try? data.write(to: URL(fileURLWithPath: iconPath))
            print(iconPath)
        }
    }
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
