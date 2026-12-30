import AppKit

@_cdecl("sd300_platform_open") func lifecycleOpen() {
  DispatchQueue.main.async { (NSApp.delegate as? Application)?.show() }
}
@_cdecl("sd300_platform_quit") func lifecycleQuit() {
  DispatchQueue.main.async { NSApp.terminate(nil) }
}

final class MonitorApplication: NSApplication {
  var sectionWindow: NSWindow?
  var navigate: ((Section) -> Void)?
  override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown, let window = sectionWindow, event.window === window,
      window.isKeyWindow,
      window.attachedSheet == nil, modalWindow == nil,
      event.modifierFlags.intersection([.command, .shift, .control, .option]) == .command,
      let digit = event.charactersIgnoringModifiers.flatMap(Int.init),
      let section = Section(rawValue: digit - 1), let navigate = navigate
    {
      navigate(section)
      return
    }
    super.sendEvent(event)
  }
}

final class Application: NSObject, NSApplicationDelegate, NSWindowDelegate {
  let model = MonitorModel()
  private var window: NSWindow!
  private var preferences: NSWindow?
  private var status: NSStatusItem?
  func applicationDidFinishLaunching(_ notification: Notification) {
    let backgroundLaunch =
      CommandLine.arguments.contains("--startup") && CommandLine.arguments.contains("--hidden")
    do { try model.start(backgroundLaunch: backgroundLaunch) } catch {
      let alert = NSAlert(error: error)
      alert.runModal()
      NSApp.terminate(nil)
      return
    }
    configureMenu()
    model.settingsDidChange = { [weak self] in
      guard let self = self else { return }
      self.configureStatus()
      (self.preferences?.contentViewController as? PreferencesView)?.refresh()
    }
    configureStatus()
    model.tooltipDidChange = { [weak self] in
      self?.status?.button?.toolTip = $0
    }
    if !backgroundLaunch || !model.settings.tray_enabled { show() }
    #if QUALIFICATION
      if CommandLine.arguments.contains("--qualify-space") {
        Task { @MainActor in
          do {
            let panel = SpacePanel(model: self.model)
            try await panel.qualify()
            withExtendedLifetime(panel) {}
            print("Storage analyzer control checks passed.")
          } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
          }
          NSApp.terminate(nil)
        }
      }
      if let index = CommandLine.arguments.firstIndex(of: "--qualify-interaction"),
        index + 1 < CommandLine.arguments.count
      {
        let run = InteractionQualification(
          model: model, window: mainWindow(),
          output: URL(fileURLWithPath: CommandLine.arguments[index + 1]))
        Task { @MainActor in await run.run() }
      }
    #endif
  }
  private func mainWindow() -> NSWindow {
    if let window = window { return window }
    let monitorWindow = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
    )
    if let app = NSApp as? MonitorApplication {
      app.sectionWindow = monitorWindow
      app.navigate = { [weak self] in self?.model.select($0) }
    }
    window = monitorWindow
    window.title = "SD-300 System Diagnostics"
    window.minSize = NSSize(width: 650, height: 420)
    window.delegate = self
    window.isReleasedWhenClosed = false
    window.contentViewController = Dashboard(
      model: model, showSettings: { [weak self] in self?.settingsWindow() })
    window.setContentSize(NSSize(width: 1180, height: 760))
    window.center()
    window.setFrameAutosaveName("SD-300 Main")
    return monitorWindow
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    show()
    return true
  }
  func applicationDidHide(_ notification: Notification) { model.visibility(hidden: true) }
  func applicationDidUnhide(_ notification: Notification) { refreshVisibility() }
  func windowDidMiniaturize(_ notification: Notification) { refreshVisibility() }
  func windowDidDeminiaturize(_ notification: Notification) { refreshVisibility() }
  private func refreshVisibility() {
    guard let window = window else { return }
    model.visibility(hidden: NSApp.isHidden || window.isMiniaturized || !window.isVisible)
  }
  func applicationWillTerminate(_ notification: Notification) { model.stop() }
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if status != nil && model.settings.close_to_tray {
      sender.orderOut(nil)
      model.visibility(hidden: true)
    } else {
      NSApp.terminate(nil)
    }
    return false
  }
  @objc func show() {
    let window = mainWindow()
    NSApp.unhide(nil)
    if window.isMiniaturized { window.deminiaturize(nil) }
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    model.visibility(hidden: false)
  }
  @objc func settingsWindow() {
    if preferences == nil {
      let view = PreferencesView(model: model)
      let panel = NSWindow(contentViewController: view)
      panel.styleMask = [.titled, .closable]
      panel.title = "SD-300 Settings"
      panel.isReleasedWhenClosed = false
      panel.center()
      preferences = panel
    }
    preferences?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
  @objc private func selectSection(_ sender: NSMenuItem) {
    if let section = Section(rawValue: sender.tag) {
      if window?.isKeyWindow != true { show() }
      model.select(section)
    }
  }
  @objc private func filterReadings() {
    show()
    (window.contentViewController as? Dashboard)?.focusSearch()
  }
  @objc private func updateProduct() { model.action(.update) }
  @objc private func exportReport() { model.action(.export(1)) }
  @objc private func exportCapabilities() { model.action(.export(2)) }

  private func item(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "")
    -> NSMenuItem
  {
    let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
    item.target = self
    return item
  }
  private func configureStatus() {
    if model.settings.tray_enabled && status == nil {
      let bar = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
      let bundled = Bundle.main.resourceURL?.appendingPathComponent("assets/tray-icon-template.png")
        .path
      let image =
        bundled.flatMap { NSImage(contentsOfFile: $0) }
        ?? NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: "SD-300")
      image?.size = NSSize(width: 18, height: 18)
      image?.isTemplate = true
      bar.button?.image = image
      bar.button?.setAccessibilityLabel("SD-300")
      bar.button?.toolTip = model.tooltip
      let menu = NSMenu()
      _ = item(menu, "Open SD-300", #selector(show))
      _ = item(menu, "Settings…", #selector(settingsWindow))
      _ = item(menu, "Update now…", #selector(updateProduct))
      menu.addItem(.separator())
      menu.addItem(
        withTitle: "Quit SD-300", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
      bar.menu = menu
      status = bar
    } else if !model.settings.tray_enabled, let bar = status {
      NSStatusBar.system.removeStatusItem(bar)
      status = nil
      if window?.isVisible != true { show() }
    }
  }
  private func configureMenu() {
    let bar = NSMenu()
    func menu(_ title: String) -> NSMenu {
      let child = NSMenu(title: title)
      let root = NSMenuItem()
      root.submenu = child
      bar.addItem(root)
      return child
    }
    let app = menu("SD-300")
    app.addItem(
      withTitle: "About SD-300", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
      keyEquivalent: "")
    _ = item(app, "Settings…", #selector(settingsWindow), ",")
    _ = item(app, "Check for update…", #selector(updateProduct))
    app.addItem(.separator())
    app.addItem(
      withTitle: "Hide SD-300", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
    app.addItem(
      withTitle: "Quit SD-300", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    let file = menu("File")
    _ = item(file, "Export redacted snapshot…", #selector(exportReport))
    _ = item(file, "Export capabilities…", #selector(exportCapabilities))
    file.addItem(
      withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    let edit = menu("Edit")
    for (name, sel, key) in [
      ("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"),
      ("Select All", "selectAll:", "a"),
    ] {
      edit.addItem(withTitle: name, action: NSSelectorFromString(sel), keyEquivalent: key)
    }
    _ = item(edit, "Find…", #selector(filterReadings), "f")
    let view = menu("View")
    for section in Section.allCases {
      item(view, section.title, #selector(selectSection(_:)), String(section.rawValue + 1)).tag =
        section.rawValue
    }
    let windows = menu("Window")
    windows.addItem(
      withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    windows.addItem(
      withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
    NSApp.windowsMenu = windows
    NSApp.mainMenu = bar
  }
}
