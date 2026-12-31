import AppKit
import QuartzCore

private final class DashboardDocument: NSView {
  override var isFlipped: Bool { true }
}

/// Single-line controls keep their native intrinsic sizes. Only the
/// search field stretches into the remaining width when the window resizes.
private final class ControlStrip: NSView {
  private var visibleControls: [NSView] { subviews.filter { !$0.isHidden } }
  // Native control sizes describe alignment rectangles. Older macOS buttons
  // draw part of their bezel outside that rectangle.
  private func controlSize(_ control: NSView) -> NSSize {
    let size = control.intrinsicContentSize
    let rect = NSRect(x: 0, y: 0, width: max(0, size.width), height: max(0, size.height))
    return control.frame(forAlignmentRect: rect).size
  }
  override var fittingSize: NSSize {
    let controls = visibleControls
    let sizes = controls.map(controlSize)
    return NSSize(
      width: sizes.reduce(0) { $0 + max(0, $1.width) } + CGFloat(max(0, sizes.count - 1)) * 8,
      height: sizes.map(\.height).max() ?? 0)
  }
  override func layout() {
    super.layout()
    let controls = visibleControls
    let sizes = controls.map(controlSize)
    let items = zip(controls, sizes)
    let fixed = items.reduce(CGFloat(0)) { width, item in
      width + (item.0 is NSSearchField ? 0 : item.1.width)
    }
    var x: CGFloat = 0
    for (control, size) in items {
      let width = control is NSSearchField
        ? max(0, bounds.width - fixed - CGFloat(controls.count - 1) * 8)
        : min(max(0, size.width), max(0, bounds.width - x))
      let origin = userInterfaceLayoutDirection == .rightToLeft ? bounds.width - x - width : x
      let frame = NSRect(x: origin, y: floor((bounds.height - size.height) / 2),
                         width: width, height: size.height)
      if control.frame != frame { control.frame = frame }
      x += width + 8
    }
  }
}

final class Dashboard: NSViewController, NSSearchFieldDelegate, NSMenuDelegate {
  let model: MonitorModel
  private var space: SpacePanel?
  let showSettings: () -> Void
  private let sidebar = SectionSidebar()
  private let inventory = ReadingTable()
  private let titleField = NSTextField(labelWithString: "")
  private let metrics = MetricGrid()
  private let viewport = NSScrollView()
  private let document = DashboardDocument()
  private var header: ControlStrip!
  private let chartHeader = NSTextField(labelWithString: "")
  private let disclosure = NSButton()
  private var groups: NSPopUpButton?
  private var filters: ControlStrip!
  private var readings: NSScrollView!
  private var detailsOpen = false
  private var sensorGroup: String?
  private let summary = NSTextField(wrappingLabelWithString: "")
  private let chart = HistoryChart()
  private lazy var search = NSSearchField()
  private var sort: NSPopUpButton?
  private var attention: NSButton?
  private let actions = NSPopUpButton(frame: .zero, pullsDown: true)
  private lazy var notice = NSTextField(wrappingLabelWithString: "")
  private let noticeBar = NSStackView()
  private let pages = ControlStrip()
  private lazy var pageLabel = NSTextField(labelWithString: "")
  private lazy var previous = NSButton()
  private lazy var next = NSButton()
  private let inspector = ReadingInspector()
  private lazy var info = button("", #selector(toggleInspector))
  private lazy var analyzeButton = button("Analyze space", #selector(analyzeSpace))
  private var table: NSTableView!
  private var navigation: NSTableView!
  private var current = Page()
  #if QUALIFICATION
    private(set) var navigationPresentation: [String: Double] = [:]
  #endif

  init(model: MonitorModel, showSettings: @escaping () -> Void) {
    self.model = model
    self.showSettings = showSettings
    super.init(nibName: nil, bundle: nil)
  }
  required init?(coder: NSCoder) { return nil }
  private func button(_ title: String, _ action: Selector) -> NSButton {
    NSButton(title: title, target: self, action: action)
  }
  private func controlStrip(_ views: [NSView]) -> ControlStrip {
    let strip = ControlStrip()
    for view in views { strip.addSubview(view) }
    return strip
  }
  override func loadView() {
    let root = NSView()
    let side = sidebar.makeView()
    navigation = side.documentView as? NSTableView
    sidebar.navigate = { [weak self] in self?.model.select($0) }
    model.sectionRequested = { [weak self] in self?.highlightSection($0) }
    let prefs = button("Settings…", #selector(settings))
    let divider = NSBox()
    divider.boxType = .separator
    titleField.font = .systemFont(ofSize: 23, weight: .semibold)
    titleField.setContentHuggingPriority(.defaultLow, for: .horizontal)
    info.image = NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: "Reading details")
    info.toolTip = "Show or hide reading details"
    info.setAccessibilityLabel("Reading details")
    info.setButtonType(.pushOnPushOff)
    inspector.dismiss = { [weak self] in self?.setInspector(false) }
    analyzeButton.identifier = NSUserInterfaceItemIdentifier("analyze-space")
    analyzeButton.image = NSImage(systemSymbolName: "chart.pie", accessibilityDescription: nil)
    analyzeButton.imagePosition = .imageLeading
    info.identifier = NSUserInterfaceItemIdentifier("reading-inspector")
    actions.identifier = NSUserInterfaceItemIdentifier("dashboard-actions")
    actions.addItem(withTitle: "")
    actions.menu?.delegate = self
    header = controlStrip([titleField, analyzeButton, actions, info])
    document.addSubview(inspector)
    metrics.onSelect = { [weak self] metric in self?.openMetric(metric) }
    disclosure.identifier = NSUserInterfaceItemIdentifier("reading-disclosure")
    disclosure.title = "Sensor readings"
    disclosure.setButtonType(.onOff)
    disclosure.bezelStyle = .inline
    disclosure.target = self
    disclosure.action = #selector(toggleDetails)
    disclosure.setContentHuggingPriority(.required, for: .vertical)
    metrics.setContentHuggingPriority(.required, for: .vertical)
    metrics.setContentCompressionResistancePriority(.required, for: .vertical)
    summary.textColor = .secondaryLabelColor
    chartHeader.identifier = NSUserInterfaceItemIdentifier("history-heading")
    chartHeader.font = .systemFont(ofSize: 14, weight: .semibold)
    chartHeader.maximumNumberOfLines = 1
    chart.setAccessibilityElement(true)
    chart.setAccessibilityRole(.image)
    for item: NSView in [header, summary, metrics, chartHeader, chart, disclosure, pages, noticeBar] {
      document.addSubview(item)
    }
    viewport.hasVerticalScroller = true
    viewport.autohidesScrollers = true
    viewport.drawsBackground = false
    viewport.documentView = document
    for v in [side, prefs, divider, viewport] {
      v.translatesAutoresizingMaskIntoConstraints = false
      root.addSubview(v)
    }
    NSLayoutConstraint.activate([
      side.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      side.topAnchor.constraint(equalTo: root.topAnchor),
      side.widthAnchor.constraint(equalToConstant: 155),
      side.bottomAnchor.constraint(equalTo: prefs.topAnchor, constant: -8),
      prefs.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
      prefs.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),
      divider.leadingAnchor.constraint(equalTo: side.trailingAnchor),
      divider.topAnchor.constraint(equalTo: root.topAnchor),
      divider.bottomAnchor.constraint(equalTo: root.bottomAnchor),
      divider.widthAnchor.constraint(equalToConstant: 1),
      viewport.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
      viewport.topAnchor.constraint(equalTo: root.topAnchor),
      viewport.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      viewport.bottomAnchor.constraint(equalTo: root.bottomAnchor),
    ])
    view = root
    prepareDetails()
    filters.isHidden = true
    readings.isHidden = true
    metrics.identifier = NSUserInterfaceItemIdentifier("summary-metrics")
    model.pageDidChange = { [weak self] page, navigated in
      guard let self = self else { return }
      let update = {
        if navigated { self.showSection(self.model.section) }
        self.present(page)
      }
      if navigated && (self.model.settings.reduced_motion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) {
        NSAnimationContext.runAnimationGroup { context in
          context.duration = 0
          context.allowsImplicitAnimation = false
          CATransaction.begin()
          CATransaction.setDisableActions(true)
          update()
          CATransaction.commit()
        }
      } else {
        update()
      }
    }
    model.noticeDidChange = { [weak self] text in
      guard let self = self else { return }
      if !text.isEmpty {
        if self.noticeBar.arrangedSubviews.isEmpty {
          self.noticeBar.addArrangedSubview(self.notice)
          self.noticeBar.addArrangedSubview(self.button("Dismiss", #selector(self.dismissNotice)))
        }
        self.notice.stringValue = text
      }
      self.noticeBar.isHidden = text.isEmpty
      self.layoutDocument()
    }
    highlightSection(model.section)
    showSection(model.section)
    present(model.page)
    model.noticeDidChange?(model.notice)
  }
  override func viewDidLayout() {
    super.viewDidLayout()
    layoutDocument()
  }

  // Size the independent panels once, then give remaining height to the inventory.
  // AppKit still lays out each native control group and owns scrolling and focus.
  private func layoutDocument() {
    let viewportSize = viewport.contentView.bounds.size
    guard viewportSize.width > 30, header != nil else { return }
    let width = viewportSize.width - 30
    let items: [NSView?] = [
      header, summary, metrics, chartHeader, chart, disclosure, filters, readings, pages, noticeBar,
    ]
    let beside = width >= 710
    var panels: [(NSView, NSSize)] = []
    var height: CGFloat = 14
    for case let item? in items where !item.isHidden {
      var size: NSSize
      if item === metrics {
        size = NSSize(width: width, height: metrics.height(for: width))
      } else if item === chart {
        size = NSSize(width: width, height: chart.intrinsicContentSize.height)
      } else if item === disclosure {
        size = disclosure.intrinsicContentSize
        size.width = min(width, size.width)
      } else if item === readings {
        size = NSSize(width: width, height: inspector.isHidden ? 100 : (beside ? 220 : 336))
      } else if item === summary, let cell = summary.cell {
        size = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 10000))
        size.width = width
      } else {
        size = item.fittingSize
        size.width = item === pages ? min(width, size.width) : width
      }
      size.height = ceil(size.height)
      if !panels.isEmpty { height += 8 }
      panels.append((item, size))
      height += size.height
    }
    height += 12
    let extra = max(0, viewportSize.height - height)
    let documentSize = NSSize(width: viewportSize.width, height: height + extra)
    if document.frame.size != documentSize { document.setFrameSize(documentSize) }
    var y: CGFloat = 14
    for (item, size) in panels {
      let rect = NSRect(x: 16, y: y, width: size.width, height: size.height + (item === readings ? extra : 0))
      if item === readings && !inspector.isHidden {
        var list = rect
        var detail = rect
        if beside {
          detail.size.width = min(360, max(265, floor(width * 0.33)))
          detail.origin.x = rect.maxX - detail.width
          list.size.width -= detail.width + 10
        } else {
          detail.size.height = min(260, floor(rect.height * 0.52))
          detail.origin.y = rect.maxY - detail.height
          list.size.height -= detail.height + 10
        }
        if readings.frame != list { readings.frame = list }
        if inspector.frame != detail { inspector.frame = detail }
      } else if item.frame != rect { item.frame = rect }
      y = rect.maxY + 8
    }
  }

  private func highlightSection(_ section: Section) {
    if navigation.selectedRow != section.rawValue {
      navigation.selectRowIndexes(IndexSet(integer: section.rawValue), byExtendingSelection: false)
    }
    if !navigation.visibleRect.contains(navigation.rect(ofRow: section.rawValue)) {
      navigation.scrollRowToVisible(section.rawValue)
    }
  }

  private func showSection(_ section: Section) {
    detailsOpen = false
    sensorGroup = nil
    // A completed section change clears the model selection. Clear the same
    // row in the shared table, even when the next section hides its readings.
    // AppKit does not send a new selection event for an already selected row.
    if table.selectedRow >= 0 { table.deselectAll(nil) }
    setInspector(false)
    analyzeButton.isHidden = section != .disk
    configureMenuIcon(section)
    if viewport.contentView.bounds.origin != .zero { viewport.documentView?.scroll(.zero) }
    titleField.stringValue = section.title
    header.needsLayout = true
    if filters != nil {
      search.stringValue = ""
      attention?.state = .off
    }
  }
  private func present(_ page: Page) {
    let prior = current
    current = page
    #if QUALIFICATION
      let navigated = prior.title != page.title
      var mark = ProcessInfo.processInfo.systemUptime
      func record(_ phase: String) {
        guard navigated else { return }
        let end = ProcessInfo.processInfo.systemUptime
        navigationPresentation[phase] = (end - mark) * 1_000_000
        mark = end
      }
    #endif
    if prior.metrics != page.metrics || prior.title != page.title { metrics.show(page.metrics) }
    updateGroups()
    if prior.title.isEmpty || prior.title != page.title
      || (model.section == .thermals && prior.rows.count != page.rows.count)
    {
      updateDetailVisibility(layout: false)
    }
    if prior.summary != page.summary || prior.title != page.title {
      summary.stringValue = page.summary
      summary.isHidden = page.summary.isEmpty
    }
    #if QUALIFICATION
      record("summaryControls")
    #endif
    updateChart(page)
    #if QUALIFICATION
      record("chartControls")
    #endif
    pages.isHidden = page.limit == 0 || (model.section.hasSummary && !detailsOpen)
    if page.limit > 0 && pages.subviews.isEmpty { configurePaging() }
    if page.limit > 0
      && (prior.limit != page.limit || prior.offset != page.offset || prior.matched != page.matched
        || prior.title != page.title)
    {
      pageLabel.stringValue =
        page.matched == 0
        ? "No matches"
        : "\(page.offset+1)–\(min(page.offset+page.limit,page.matched)) of \(page.matched)"
      pages.needsLayout = true
      previous.isEnabled = page.offset > 0
      next.isEnabled = page.offset + page.limit < page.matched
    }
    layoutDocument()
    #if QUALIFICATION
      record("documentGeometry")
    #endif
    updateRows()
    updateInspector()
    #if QUALIFICATION
      record("inventoryControls")
    #endif
  }

  private func updateChart(_ page: Page) {
    let hasPrimary = page.chart.contains { $0.value != nil }
    let hasSecondary = page.secondaryChart.contains { $0.value != nil }
    let thermal = model.section == .thermals
    let overview = model.section == .overview
    let hidden = !hasPrimary && !hasSecondary
    let wasHidden = chart.isHidden
    if wasHidden != hidden { chart.isHidden = hidden }
    if chartHeader.isHidden != hidden { chartHeader.isHidden = hidden }
    guard !hidden else { return }

    let fahrenheit = model.settings.temperature_unit == "fahrenheit"
    let seconds = model.settings.chart_density == "comfortable" ? 30.0
      : model.settings.chart_density == "compact" ? 120.0 : 60.0
    let span = thermal ? seconds * 5 : seconds
    let title = page.chartTitle + " · "
      + (span < 60 ? "\(Int(span)) s" : "\(Int(span / 60)) min")
    let series: [(String, NSColor)] = thermal || overview
      ? [(hasPrimary, "    ● CPU", NSColor.systemBlue),
         (hasSecondary, overview ? "    ● Memory" : "    ● GPU", overview ? NSColor.systemTeal : NSColor.systemPurple)]
        .filter { $0.0 }.map { ($0.1, $0.2) }
      : []
    if chartHeader.stringValue != title + series.map({ $0.0 }).joined() {
      let heading = NSMutableAttributedString(string: title, attributes: [
        .font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: NSColor.labelColor,
      ])
      for (name, color) in series {
        heading.append(NSAttributedString(string: name, attributes: [
          .font: NSFont.systemFont(ofSize: 11), .foregroundColor: color,
        ]))
      }
      chartHeader.attributedStringValue = heading
      chart.setAccessibilityLabel(title)
    }
    let accessibleValue = overview
      ? [page.chart.last?.value.map { "CPU " + percent($0) },
         page.secondaryChart.last?.value.map { "Memory " + percent($0) }].compactMap { $0 }.joined(separator: ", ")
      : thermal
      ? page.metrics.filter { ["CPU", "GPU"].contains($0.label) }
        .map { $0.label + " " + $0.value }.joined(separator: ", ")
      : percent(page.chart.last?.value)
    if chart.accessibilityValue() as? String != accessibleValue {
      chart.setAccessibilityValue(accessibleValue)
    }
    guard wasHidden || chart.thermal != thermal || chart.overview != overview || chart.fahrenheit != fahrenheit
      || chart.span != span || chart.interval != page.chartInterval
      || chart.points != page.chart || chart.secondary != page.secondaryChart
    else { return }
    chart.thermal = thermal
    chart.overview = overview
    chart.fahrenheit = fahrenheit
    chart.span = span
    chart.interval = page.chartInterval
    chart.points = page.chart
    chart.secondary = page.secondaryChart
    chart.needsDisplay = true
  }

  private func updateRows() {
    guard let readings = readings, !readings.isHidden else { return }
    let filter = search.stringValue
    let available =
      sensorGroup.map { group in current.rows.filter { $0.group == group } } ?? current.rows
    let rows =
      filter.isEmpty || [.processes, .drivers].contains(model.section)
      ? available
      : available.filter {
        $0.title.localizedCaseInsensitiveContains(filter)
          || $0.value.localizedCaseInsensitiveContains(filter)
      }
    if inventory.rows != rows {
      inventory.rows = rows
      inventory.reload(table)
      if !inspector.isHidden && !rows.contains(where: { $0.id == model.selected }) {
        model.selected = nil
        model.inspectedID = nil
        inspector.show(nil)
      }
    }
  }
  private func configurePaging() {
    previous.title = "Previous"
    previous.target = self
    previous.action = #selector(previousPage)
    next.title = "Next"
    next.target = self
    next.action = #selector(nextPage)
    pages.addSubview(pageLabel)
    pages.addSubview(previous)
    pages.addSubview(next)
  }

  private func prepareDetails() {
    guard filters == nil else { return }
    search.identifier = NSUserInterfaceItemIdentifier("reading-search")
    search.placeholderString = "Filter readings"
    search.setAccessibilityLabel("Filter readings")
    search.delegate = self
    filters = ControlStrip()
    filters.addSubview(search)
    readings = inventory.makeView()
    table = readings.documentView as? NSTableView
    inventory.selectionChanged = { [weak self] id in
      self?.model.selected = id
      if self?.inspector.isHidden == false { self?.model.inspectedID = id }
      self?.updateInspector()
    }
    inventory.inspect = { [weak self] id in
      self?.model.selected = id
      self?.setInspector(true)
    }
    document.addSubview(filters)
    document.addSubview(readings)
  }

  private func updateGroups() {
    if let groups = groups, model.section == .thermals {
      let choices = ["All readings"] + Array(Set(current.rows.compactMap(\.group))).sorted()
      if choices != groups.itemTitles {
        groups.removeAllItems()
        groups.addItems(withTitles: choices)
      }
      if let group = sensorGroup, !choices.contains(group) { sensorGroup = nil }
      let title = sensorGroup ?? "All readings"
      if groups.titleOfSelectedItem != title { groups.selectItem(withTitle: title) }
    }
  }
  private func configureSectionFilter() {
    switch model.section {
    case .thermals where groups == nil:
      let menu = NSPopUpButton()
      menu.target = self
      menu.action = #selector(changeSensorGroup)
      menu.setAccessibilityLabel("Sensor group")
      filters.addSubview(menu)
      groups = menu
      updateGroups()
    case .processes where sort == nil:
      let menu = NSPopUpButton()
      menu.addItems(withTitles: ["CPU", "Memory", "PID", "Name"])
      menu.target = self
      menu.action = #selector(sortChanged)
      menu.setAccessibilityLabel("Process sort")
      filters.addSubview(menu)
      sort = menu
    case .drivers where attention == nil:
      let toggle = NSButton(checkboxWithTitle: "Needs attention", target: self, action: #selector(attentionChanged))
      filters.addSubview(toggle)
      attention = toggle
    default: break
    }
  }
  private func updateDetailVisibility(layout: Bool = true) {
    let grouped = model.section.hasSummary
    let expanded = !grouped || detailsOpen
    disclosure.isHidden = !grouped
    // Processes and Drivers have no disclosure button to draw.
    if grouped {
      let title: String
      switch model.section {
      case .thermals:
        let count = current.rows.filter { $0.id.hasPrefix("sensor:") }.count
        title = count > 0 ? "Sensor readings (\(count))" : "Sensor readings"
      case .cpu: title = "Processor readings"
      case .memory: title = "Memory details"
      case .disk: title = "Volumes and drive readings"
      case .gpu: title = "Graphics adapter readings"
      case .network: title = "Interfaces and connections"
      default: title = "System details"
      }
      disclosure.title = title
      disclosure.image = NSImage(
        systemSymbolName: expanded ? "chevron.down" : "chevron.right", accessibilityDescription: nil)
      disclosure.imagePosition = .imageLeading
      disclosure.state = expanded ? .on : .off
    }
    if expanded {
      prepareDetails()
      configureSectionFilter()
    }
    if filters != nil {
      groups?.isHidden = model.section != .thermals
      sort?.isHidden = model.section != .processes
      attention?.isHidden = model.section != .drivers
      filters.needsLayout = true
      filters.isHidden = !expanded
      readings.isHidden = !expanded
    }
    pages.isHidden = current.limit == 0 || !expanded
    if layout { layoutDocument() }
  }
  @objc private func toggleDetails() {
    detailsOpen.toggle()
    if !detailsOpen {
      setInspector(false)
      sensorGroup = nil
      groups?.selectItem(at: 0)
      search.stringValue = ""
      let hadQuery = !model.filter.isEmpty || current.offset != 0
      model.filter = ""
      if model.section == .network && hadQuery { model.query(offset: 0) }
    }
    updateDetailVisibility()
    updateRows()
  }
  private func openMetric(_ metric: Metric) {
    if model.section != metric.section {
      model.select(metric.section)
      return
    }
    if model.section == .thermals {
      detailsOpen = true
      sensorGroup = metric.sensorGroup
      groups?.selectItem(withTitle: metric.sensorGroup ?? "All readings")
      search.stringValue = ""
      model.filter = ""
      updateDetailVisibility()
      updateRows()
    } else {
      focusSearch()
    }
  }
  @objc private func changeSensorGroup() {
    guard let groups = groups else { return }
    sensorGroup = groups.indexOfSelectedItem > 0 ? groups.titleOfSelectedItem : nil
    updateRows()
  }
  func focusSearch() {
    detailsOpen = true
    updateDetailVisibility()
    updateRows()
    view.window?.makeFirstResponder(search)
    search.selectText(nil)
  }
  func controlTextDidChange(_ notification: Notification) {
    model.filter = search.stringValue
    updateRows()
    if [.processes, .drivers, .network].contains(model.section) { model.query(offset: 0) }
  }
  @objc private func sortChanged() {
    guard let sort = sort else { return }
    model.processSort = sort.indexOfSelectedItem
    model.query(offset: 0)
  }
  @objc private func attentionChanged() {
    model.attentionOnly = attention?.state == .on
    model.query(offset: 0)
  }
  @objc private func previousPage() { model.query(offset: current.offset - current.limit) }
  @objc private func nextPage() { model.query(offset: current.offset + current.limit) }
  @objc private func settings() { showSettings() }
  @objc private func dismissNotice() { model.notice = "" }
  @objc private func toggleInspector() { setInspector(inspector.isHidden) }

  private func setInspector(_ visible: Bool) {
    info.state = visible ? .on : .off
    inspector.isHidden = !visible
    if visible {
      detailsOpen = true
      updateDetailVisibility()
      updateRows()
      if table.selectedRow < 0 && table.numberOfRows > 0 {
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
      }
      model.inspectedID = model.selected
      updateInspector()
      document.scrollToVisible(NSUnionRect(readings.frame, inspector.frame))
    } else {
      model.inspectedID = nil
      layoutDocument()
    }
  }

  private func updateInspector() {
    guard !inspector.isHidden else { return }
    inspector.show(inventory.rows.first { $0.id == model.selected })
  }

  @objc private func analyzeSpace() {
    if space == nil { space = SpacePanel(model: model) }
    space?.present()
  }

  private func configureMenuIcon(_ section: Section) {
    let mixed = [.disk, .network, .drivers].contains(section)
    let label = mixed ? "More " + section.title + " options and exports" : "Export reports"
    actions.item(at: 0)?.title = mixed ? "" : "Export"
    actions.item(at: 0)?.image = mixed ? DashboardIcon.more : DashboardIcon.export
    actions.imagePosition = mixed ? .imageOnly : .imageLeading
    actions.toolTip = label
    actions.setAccessibilityLabel(label)
    actions.invalidateIntrinsicContentSize()
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    while menu.numberOfItems > 1 { menu.removeItem(at: 1) }
    func item(_ title: String, _ tag: Int, _ detail: String? = nil) -> NSMenuItem {
      let result = menu.addItem(
        withTitle: title, action: #selector(handleMenu(_:)), keyEquivalent: "")
      result.target = self
      result.tag = tag
      result.representedObject = detail
      return result
    }
    switch model.section {
    case .drivers: _ = item("Scan devices", 2)
    case .disk:
      for id in current.storageDevices { _ = item("Prepare storage probe for " + id + "…", 3, id) }
      if let text = current.storageNotice { _ = item("Review storage probe…", 4, text) }
      _ = item("Cancel storage probe", 5)
      if !current.smartNotice.isEmpty { _ = item("Set up SMART helper…", 6, current.smartNotice) }
    case .network:
      _ = item("Run standard network diagnostics", 7)
      _ = item("Run deep network diagnostics", 8)
      item("Include M-Lab in speed test", 9).state = model.mlab ? .on : .off
      _ = item("Quick speed test…", 10)
      _ = item("Deep speed test…", 11)
      _ = item("Cancel network operation", 12)
      if !current.networkNotice.isEmpty { _ = item("Set up ND-300…", 13, current.networkNotice) }
    default: break
    }
    if menu.numberOfItems > 1 { menu.addItem(.separator()) }
    item("Export redacted snapshot…", 0).image = DashboardIcon.export
    item("Export capabilities…", 1).image = DashboardIcon.export
  }
  private func confirm(_ title: String, _ message: String) -> Bool {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: "Continue")
    return alert.runModal() == .alertSecondButtonReturn
  }
  @objc private func handleMenu(_ sender: NSMenuItem) {
    let detail = sender.representedObject as? String ?? ""
    switch sender.tag {
    case 0, 1: model.action(.export(UInt32(sender.tag + 1)))
    case 2: model.action(.scan)
    case 3: model.action(.storage(1, detail))
    case 4: model.action(.storage(confirm("Read device health?", detail) ? 2 : 0, ""))
    case 5: model.action(.storage(0, ""))
    case 6: if confirm("Set up the SMART helper?", detail) { model.action(.companion(6, false)) }
    case 7, 8: model.action(.companion(UInt32(sender.tag - 6), false))
    case 9: model.mlab.toggle()
    case 10, 11:
      let detail =
        "This test sends and receives network traffic."
        + (model.mlab ? " You also selected M-Lab." : "")
      if confirm("Run bandwidth test?", detail) {
        model.action(.companion(UInt32(sender.tag - 7), model.mlab))
      }
    case 12: model.action(.companion(0, false))
    case 13:
      if confirm("Set up network diagnostics?", detail) { model.action(.companion(5, false)) }
    default: break
    }
  }
}
