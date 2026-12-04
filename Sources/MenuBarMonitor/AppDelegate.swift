import AppKit
import MonitorCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    static let windowTitle = "MenuBar Monitor"

    private let sampler = LoadSampler()
    private lazy var model = PanelModel(sampler: sampler)
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var iconTimer: Timer?
    /// Fenêtre détaillée : une seule instance, gardée après fermeture et ramenée au premier plan.
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)

        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        let host = NSHostingController(rootView: PanelView(
            model: model,
            open: { [weak self] scope in self?.openWindow(scope: scope) },
            quit: { NSApp.terminate(nil) }))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host

        updateIcon()
        // Rien d'affiché : seuls les compteurs du noyau, toutes les 5 s (aucun ps, lsof ni docker).
        iconTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateIcon() }
        }
        iconTimer?.tolerance = 1

        if CommandLine.arguments.contains("--report-status-item") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.reportStatusItem() }
        }
        if CommandLine.arguments.contains("--self-test-window") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.selfTestWindow() }
        }
    }

    // MARK: Icône et panneau

    private func updateIcon() {
        let load = model.isRefreshing ? model.load : sampler.sample()
        if !model.isRefreshing { model.load = load }
        statusItem.button?.image = GaugeIcon.image(load: load)
        statusItem.button?.toolTip = GaugeIcon.description(load)
    }

    @objc private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
        } else if let button = statusItem.button {
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func popoverWillShow(_ notification: Notification) { model.setVisible("panel", true) }

    func popoverDidClose(_ notification: Notification) { model.setVisible("panel", false) }

    // MARK: Fenêtre détaillée

    /// `scope` : choix à afficher dans la barre latérale (`nil` : garder le choix en cours).
    func openWindow(scope: WindowScope? = nil, activate: Bool = true, offscreen: Bool = false) {
        popover.performClose(nil)
        if let scope {
            model.scope = scope
            if let selected = model.selectedEntryID, !model.visibleEntries.contains(where: { $0.id == selected }) {
                model.selectedEntryID = nil
            }
        }
        if window == nil {
            let host = NSHostingController(rootView: DetailView(model: model))
            host.sizingOptions = []
            let newWindow = NSWindow(contentViewController: host)
            newWindow.title = Self.windowTitle
            newWindow.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            newWindow.minSize = NSSize(width: 760, height: 480)
            newWindow.setContentSize(NSSize(width: 920, height: 620))
            newWindow.isReleasedWhenClosed = false
            newWindow.delegate = self
            if !offscreen {
                newWindow.center()
                newWindow.setFrameAutosaveName("MenuBarMonitorWindow2")
            }
            window = newWindow
        }
        // Icône dans le Dock tant que la fenêtre est ouverte (⌘Tab, Mission Control), retirée à la fermeture.
        NSApp.setActivationPolicy(.regular)
        model.setVisible("window", true)
        if offscreen { window?.setFrameOrigin(NSPoint(x: -30000, y: -30000)) }
        window?.makeKeyAndOrderFront(nil)
        if activate { NSApp.activate(ignoringOtherApps: true) }
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        model.setVisible("window", false)
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openWindow()
        return true
    }

    // MARK: Vérifications hors écran

    /// Sur macOS récent, l'icône est dessinée par le système (MenuBarAgent) et n'apparaît plus dans la liste des
    /// fenêtres. L'app indique donc elle-même où se trouve son bouton, et la taille de son panneau.
    private func reportStatusItem() {
        let buttonWindow = statusItem.button?.window
        let frame = buttonWindow.map { $0.convertToScreen(statusItem.button!.frame) } ?? .zero
        let visible = buttonWindow?.occlusionState.contains(.visible) ?? false
        let panel = popover.contentViewController?.view.fittingSize ?? .zero
        report("statusItem visible=\(statusItem.isVisible) occlusionVisible=\(visible) frame=\(frame) screen=\(buttonWindow?.screen?.localizedName ?? "aucun") panneau=\(Int(panel.width))×\(Int(panel.height)) pt")
    }

    /// Ouvre la fenêtre deux fois hors de l'écran, sans activer l'app, vérifie l'instance unique et le Dock, puis la ferme.
    private func selfTestWindow() {
        openWindow(activate: false, offscreen: true)
        openWindow(activate: false, offscreen: true)
        let windows = NSApp.windows.filter { $0.title == Self.windowTitle }
        let opened = "fenêtres=\(windows.count) visible=\(window?.isVisible ?? false) taille=\(window.map { "\(Int($0.frame.width))×\(Int($0.frame.height))" } ?? "-") dock=\(NSApp.activationPolicy() == .regular) rafraîchit=\(model.isRefreshing)"
        window?.close()
        let closed = "après fermeture : visible=\(window?.isVisible ?? false) dock=\(NSApp.activationPolicy() == .regular) rafraîchit=\(model.isRefreshing)"
        report("autotest fenêtre : \(opened) ; \(closed)")
        NSApp.terminate(nil)
    }

    private func report(_ line: String) {
        FileHandle.standardError.write(Data((line + "\n").utf8))
    }
}
