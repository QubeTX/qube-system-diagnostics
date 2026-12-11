import AppKit
import Combine

final class PreferencesView: NSViewController {
  let model: MonitorModel
  private var subscription: AnyCancellable?
  private var updateControls: [(Preferences) -> Void] = []
  private var actions: [(NSControl) -> Void] = []
  init(model: MonitorModel) {
    self.model = model
    super.init(nibName: nil, bundle: nil)
  }
  required init?(coder: NSCoder) { return nil }
  override func loadView() {
    let form = NSGridView()
    form.rowSpacing = 12
    form.columnSpacing = 16
    func bind(_ control: NSControl, _ change: @escaping (NSControl) -> Void) {
      control.tag = actions.count
      actions.append(change)
      control.target = self
      control.action = #selector(edit(_:))
    }
    func picker(
      _ label: String, _ key: WritableKeyPath<Preferences, String>, _ options: [(String, String)]
    ) {
      let control = NSPopUpButton()
      control.addItems(withTitles: options.map { $0.0 })
      control.setAccessibilityLabel(label)
      form.addRow(with: [NSTextField(labelWithString: label), control])
      bind(control) { [weak self, weak control] _ in
        guard let i = control?.indexOfSelectedItem, options.indices.contains(i) else { return }
        self?.model.change { $0[keyPath: key] = options[i].1 }
      }
      updateControls.append { [weak control] value in
        if let i = options.firstIndex(where: { $0.1 == value[keyPath: key] }) {
          control?.selectItem(at: i)
        }
      }
    }
    func checkbox(_ label: String, _ key: WritableKeyPath<Preferences, Bool>) {
      let control = NSButton(checkboxWithTitle: label, target: nil, action: nil)
      form.addRow(with: [NSGridCell.emptyContentView, control])
      bind(control) { [weak self, weak control] _ in
        self?.model.change { $0[keyPath: key] = control?.state == .on }
      }
      updateControls.append { [weak control] value in
        control?.state = value[keyPath: key] ? .on : .off
        control?.isEnabled = key != \.close_to_tray || value.tray_enabled
      }
    }
    picker("Audience", \.audience_mode, [("User", "user"), ("Technician", "technician")])
    picker(
      "Temperature", \.temperature_unit, [("Celsius", "celsius"), ("Fahrenheit", "fahrenheit")])
    picker(
      "Chart density", \.chart_density,
      [("Compact", "compact"), ("Balanced", "balanced"), ("Comfortable", "comfortable")])
    checkbox("Reduce motion", \.reduced_motion)
    checkbox("Show menu bar item", \.tray_enabled)
    checkbox("Keep monitoring when closing the window", \.close_to_tray)
    checkbox("Launch at login", \.launch_at_login)
    form.addRow(with: [
      NSGridCell.emptyContentView,
      NSButton(title: "Check for update…", target: self, action: #selector(updateProduct)),
    ])
    let root = NSView()
    root.addSubview(form)
    form.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      form.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
      form.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
      form.topAnchor.constraint(equalTo: root.topAnchor, constant: 22),
      form.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -22),
    ])
    view = root
    subscription = model.$settings.sink { [weak self] prefs in
      self?.updateControls.forEach { $0(prefs) }
    }
  }
  @objc private func edit(_ control: NSControl) {
    if actions.indices.contains(control.tag) { actions[control.tag](control) }
    updateControls.forEach { $0(model.settings) }
  }
  @objc private func updateProduct() { model.action(.update) }
}
