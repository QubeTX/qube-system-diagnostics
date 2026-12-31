pub mod bottom_bar;
pub mod common;
pub mod dashboard;
pub mod header_bar;
pub mod help_overlay;
pub mod mode_select;

use ratatui::Frame;

use crate::app::App;

/// Root render dispatcher
pub fn render(frame: &mut Frame, app: &App) {
    render_content(frame, app);
    if app.preferences.no_color || app.preferences.ascii {
        for cell in frame.buffer_mut().content.iter_mut() {
            if app.preferences.no_color {
                cell.set_style(ratatui::style::Style::reset());
            }
            if app.preferences.ascii && !cell.symbol().is_ascii() {
                let symbol = match cell.symbol() {
                    "│" | "┃" => "|",
                    "─" | "━" => "-",
                    "╭" | "╮" | "╰" | "╯" | "┌" | "┐" | "└" | "┘" | "┏" | "┓" | "┗" | "┛" => {
                        "+"
                    }
                    "·" | "•" => ".",
                    "↑" => "^",
                    "↓" => "v",
                    "█" | "▇" | "▆" | "▅" | "▄" | "▃" | "▂" | "▁" => "#",
                    _ => "?",
                };
                cell.set_symbol(symbol);
            }
        }
    }
}
fn render_content(frame: &mut Frame, app: &App) {
    // Terminal too small
    if app.too_small {
        render_too_small(frame);
        return;
    }

    // Mode selection screen
    if app.mode.is_none() {
        mode_select::render(frame, app.cargo_gui_completion_notice);
        return;
    }

    if app.analyzer.open {
        use ratatui::{style::Style, text::Line, widgets::Paragraph};
        let v = app.analyzer.view();
        if let Some(offset) = app.analyzer_details {
            let content = format!(
                "{}\n\n{}\n{}\n\n{}\n\n{}",
                v.location, v.status, v.totals, v.detail, v.skipped
            );
            frame.render_widget(
                Paragraph::new(content)
                    .wrap(ratatui::widgets::Wrap { trim: false })
                    .scroll((offset, 0))
                    .block(common::sub_block(
                        "Location and details · Up/Down scroll · Esc return",
                    )),
                frame.area(),
            );
            return;
        }
        let mut lines = vec![
            Line::styled(v.location, Style::default().fg(common::COLOR_INFO)),
            Line::from(format!("{}  {}", v.status, v.totals)),
            Line::from(format!(
                "Filter  {}{}",
                v.filter,
                if app.analyzer_filter { "_" } else { "" }
            )),
            Line::from(format!("{}   {}", v.kinds[v.kind], v.volume)),
        ];
        for row in v.rows {
            let style = if row.starts_with('>') {
                Style::default().fg(common::COLOR_GOOD)
            } else {
                Style::default()
            };
            lines.push(Line::styled(row, style));
        }
        lines.resize(12, Line::default());
        lines.extend([
            Line::from(v.detail),
            Line::from(v.skipped),
            Line::from(v.notice),
            Line::from("H Home   U Parent   T File type   F Show in file manager"),
            Line::from("L Local   N Network   ↑ ↓ Select   PgUp/PgDn   Enter Open   ← Back"),
            Line::from("S Scan   P Full path   / Filter   X Cancel   R Retry   Esc Close"),
            Line::from("Read only · Shared blocks may count toward more than one file."),
        ]);
        frame.render_widget(
            Paragraph::new(lines).block(common::sub_block("Analyze space")),
            frame.area(),
        );
        return;
    }

    // Main layout: header + content + bottom bar
    let area = frame.area();
    let chunks = ratatui::layout::Layout::default()
        .direction(ratatui::layout::Direction::Vertical)
        .constraints([
            ratatui::layout::Constraint::Length(2), // Header bar
            ratatui::layout::Constraint::Min(1),    // Content area
            ratatui::layout::Constraint::Length(1), // Bottom bar
        ])
        .split(area);

    // Render header bar
    header_bar::render(frame, app, chunks[0]);

    // Render active section
    if app.awaiting_initial_sample() {
        frame.render_widget(
            ratatui::widgets::Paragraph::new(
                "Collecting the first measurements… Navigation is ready.",
            )
            .block(common::content_block("Starting monitoring")),
            chunks[1],
        );
    } else {
        dashboard::render(frame, app, chunks[1]);
    }

    // Render bottom navigation bar
    bottom_bar::render(frame, app, chunks[2]);

    if app.show_export {
        let state = if app.paused_at.is_some() {
            "the frozen view"
        } else {
            "the latest displayed samples"
        };
        let text = format!("E save redacted snapshot · C save capabilities · Esc close\n\nReports describe {state}, with capture times, availability, findings and completed session diagnostics. Arbitrary imported detail strings are omitted. Existing reports are preserved.\n\n{}", app.exporter.message());
        frame.render_widget(ratatui::widgets::Clear, chunks[1]);
        frame.render_widget(
            ratatui::widgets::Paragraph::new(text)
                .wrap(ratatui::widgets::Wrap { trim: false })
                .block(common::content_block("Export this session")),
            chunks[1],
        );
        return;
    }
    if app.show_storage_probe {
        let mut lines =
            vec!["x cancel · Esc cancel and close · ordinary monitoring continues".into()];
        if app.storage_probe.state.awaiting_consent {
            lines.push(app.storage_probe.state.notice.clone());
            lines.push("Y explicitly allows this one privileged read · Esc declines".into());
        }
        lines.extend(app.storage_probe.state.lines());
        frame.render_widget(ratatui::widgets::Clear, chunks[1]);
        frame.render_widget(
            ratatui::widgets::Paragraph::new(lines.join("\n\n"))
                .wrap(ratatui::widgets::Wrap { trim: false })
                .scroll((app.inspector_scroll, 0))
                .block(common::content_block("Optional storage read")),
            chunks[1],
        );
        return;
    }
    if app.show_companion {
        let mut lines = vec![
            "s standard scan · d deep scan · b SpeedQX Quick · B Deep · i install ND-300 · h SMART helper · x cancel · Esc close"
                .into(),
        ];
        if app.setup_confirmation {
            lines.push(
                if app.setup_smart {
                    crate::smart_setup::notice()
                } else {
                    crate::optional_tools::NETWORK_NOTICE
                }
                .into(),
            );
            lines.push(format!(
                "Standalone directory (Homebrew uses its existing prefix): {}",
                (if app.setup_smart {
                    crate::smart_setup::directory()
                } else {
                    crate::optional_tools::network_directory()
                })
                .map(|p| p.display().to_string())
                .unwrap_or_else(|e| e)
            ));
            lines.push("Y consents to this installation · Esc declines and closes".into());
        } else if let Some(action) = app.speed_confirmation {
            lines.push(format!(
                "Confirm {}: up to {} seconds / {} GB payload",
                action.label(),
                action.budget_seconds(),
                action.budget_bytes().unwrap_or(0) / 1_000_000_000
            ));
            lines.push(crate::companion::SPEED_NOTICE.into());
            lines.push(crate::companion::MLAB_NOTICE.into());
            lines.push(format!(
                "M toggles M-Lab consent: {} · Y starts this bandwidth-consuming action",
                if app.mlab_consent { "ENABLED" } else { "OFF" }
            ));
        } else {
            if !app.optional_setup.state.message.is_empty() {
                lines.push(app.optional_setup.state.message.clone());
            }
            lines.extend(app.companion.state.lines());
            if app.mode == Some(crate::types::DiagnosticMode::Technician) {
                if let Some(result) = &app.companion.state.result {
                    lines.extend(result.detail_lines.iter().cloned());
                }
            }
        }
        frame.render_widget(ratatui::widgets::Clear, chunks[1]);
        frame.render_widget(
            ratatui::widgets::Paragraph::new(lines.join("\n\n"))
                .wrap(ratatui::widgets::Wrap { trim: false })
                .scroll((app.inspector_scroll, 0))
                .block(common::content_block(
                    "Network companion · monitoring continues",
                )),
            chunks[1],
        );
        return;
    }

    // Help overlay (on top of everything)
    if app.show_findings {
        let lines = app
            .findings
            .iter()
            .flat_map(|finding| {
                use ratatui::text::Line;
                let evidence = Line::from(format!(
                    "Evidence ({}): {}",
                    finding.source, finding.evidence
                ));
                let next = Line::from(format!("Next: {}", finding.next_step));
                if app.mode == Some(crate::types::DiagnosticMode::User) {
                    let title = crate::presentation::user_finding(finding).0;
                    [
                        Line::from(format!("{title} ({})", finding.severity)),
                        next,
                        evidence,
                        Line::default(),
                    ]
                } else {
                    [
                        Line::from(format!("{}: {}", finding.severity, finding.title)),
                        evidence,
                        next,
                        Line::default(),
                    ]
                }
            })
            .collect::<Vec<_>>();
        frame.render_widget(ratatui::widgets::Clear, chunks[1]);
        frame.render_widget(
            ratatui::widgets::Paragraph::new(if lines.is_empty() {
                vec![ratatui::text::Line::from(
                    "No current findings. This does not certify hardware health.",
                )]
            } else {
                lines
            })
            .wrap(ratatui::widgets::Wrap { trim: true })
            .scroll((app.inspector_scroll, 0))
            .block(common::content_block(
                "Findings · Evidence and next steps · F/Esc to close",
            )),
            chunks[1],
        );
    }
    if app.show_help {
        help_overlay::render(frame, area);
    }
}

fn render_too_small(frame: &mut Frame) {
    use crate::ui::common::{COLOR_MUTED, COLOR_WARN};
    use ratatui::layout::{Alignment, Constraint, Flex, Layout};
    use ratatui::style::Style;
    use ratatui::text::{Line, Span};
    use ratatui::widgets::Paragraph;

    let area = frame.area();
    let [center_y] = Layout::vertical([Constraint::Length(3)])
        .flex(Flex::Center)
        .areas(area);
    let [center] = Layout::horizontal([Constraint::Length(40)])
        .flex(Flex::Center)
        .areas(center_y);

    let text = vec![
        Line::from(Span::styled(
            "Terminal too small",
            Style::default().fg(COLOR_WARN),
        )),
        Line::from(""),
        Line::from(Span::styled(
            "Please resize to at least 80x24",
            Style::default().fg(COLOR_MUTED),
        )),
    ];

    let paragraph = Paragraph::new(text).alignment(Alignment::Center);
    frame.render_widget(paragraph, center);
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::collectors::{processes::ProcessInfo, sampling::SampleMeta};
    use crate::observation::Observation;
    use crate::types::{DiagnosticMode, Section};
    use ratatui::{backend::TestBackend, Terminal};

    fn dashboard(app: &mut App, width: u16) -> Vec<String> {
        app.prepare_view();
        let mut terminal = Terminal::new(TestBackend::new(width, 24)).unwrap();
        terminal.draw(|frame| render(frame, app)).unwrap();
        terminal
            .backend()
            .buffer()
            .content()
            .chunks(width as usize)
            .map(|row| row.iter().map(|cell| cell.symbol()).collect())
            .collect()
    }

    fn monitoring() -> App {
        let mut app = App::new(Some(DiagnosticMode::User));
        app.snapshot.memory.total_bytes = 1024;
        app.snapshot.samples.insert(
            "fast".into(),
            SampleMeta {
                sequence: 2,
                captured_unix_ms: app.presentation_time_ms,
                expected_interval_ms: 1000,
                observation: Observation::available("fixture"),
                ..Default::default()
            },
        );
        app
    }

    #[test]
    fn guidance_uses_findings_and_keeps_missing_readings_and_capture_details() {
        let mut app = monitoring();
        let header = &dashboard(&mut app, 80)[1];
        assert!(header.contains("No processor or memory alerts") && header.contains("Press 7"));
        app.snapshot
            .drivers
            .observations
            .push(Observation::unsupported("fixture", "No device data"));
        app.findings = crate::findings::for_snapshot(&app.snapshot);
        let lines = dashboard(&mut app, 80);
        assert!(lines[1].contains("Press F") && lines[11].contains("Unsupported"));
        assert!(app.view.inspector[1].contains("Press 9"));
        assert!(app
            .view
            .inspector
            .iter()
            .any(|s| s.contains("No device data")));
        app.snapshot.memory.used_bytes = 1000;
        app.findings = crate::findings::for_snapshot(&app.snapshot);
        app.filter = "device".into();
        let lines = dashboard(&mut app, 80);
        assert!(lines[1].contains("Memory is almost full. Press 7, then M"));
        assert!(!lines[1].contains("sample"));
        app.paused_at = Some(app.presentation_time_ms);
        assert!(dashboard(&mut app, 80)[1].contains("PAUSED at"));
        app.paused_at = None;
        app.mode = Some(DiagnosticMode::Technician);
        assert!(dashboard(&mut app, 80)[1].contains("fixture · sample 2"));
        app.mode = Some(DiagnosticMode::User);
        app.findings.clear();
        app.presentation_time_ms += 4000;
        assert!(dashboard(&mut app, 80)[1].contains("out of date"));
        app.snapshot.samples.clear();
        assert!(dashboard(&mut app, 80)[1].contains("Waiting"));
    }

    #[test]
    fn process_columns_keep_full_names_or_both_ends_and_separate_readings() {
        let mut app = monitoring();
        app.current_section = Section::Processes;
        let name = "com.apple.WebKit.WebContent.Renderer";
        app.snapshot.processes.list.push(ProcessInfo {
            name: name.into(),
            friendly_name: name.into(),
            pid: 12345,
            cpu_observation: Observation::available("cpu"),
            cpu_percent: 125.3,
            memory_observation: Observation::available("memory"),
            memory_bytes: 1024,
            ..Default::default()
        });
        for width in [80, 119, 120, 140] {
            let lines = dashboard(&mut app, width);
            let row = &lines[11];
            assert!(
                row.contains(&format!("{name} "))
                    && row.contains("125.3% CPU ")
                    && row.contains("1.0 KiB · PID 12345"),
                "{row}"
            );
        }
        app.mode = Some(DiagnosticMode::Technician);
        let long = "監視👩‍💻com.example.application.very-long-hidden-middle-text-worker-93";
        let process = &mut app.snapshot.processes.list[0];
        process.name = long.into();
        process.cpu_observation = Observation::default();
        process.memory_observation = Observation::default();
        process.pid = u32::MAX;
        app.view.selected_id = None;
        app.filter = "hidden-middle".into();
        let lines = dashboard(&mut app, 80);
        let row = &lines[11];
        assert!(
            row.contains('監')
                && row.contains('視')
                && row.contains("👩‍💻")
                && row.contains('…')
                && row.contains("worker-93 "),
            "{row}"
        );
        assert!(
            row.contains("Unavailable CPU Memory unavailable · PID 4294967295"),
            "{row}"
        );
        assert_eq!(app.view.inspector[0], long);
        app.preferences.ascii = true;
        let lines = dashboard(&mut app, 80);
        assert!(lines[11].contains("...") && lines[11].contains("worker-93"));
    }

    #[test]
    fn focus_is_visible_without_color_and_filter_editing_takes_precedence() {
        let mut app = monitoring();
        app.preferences.ascii = true;
        app.preferences.no_color = true;
        for width in [80, 120] {
            app.show_inspector = false;
            app.editing_filter = false;
            let lines = dashboard(&mut app, width);
            assert!(!lines[10].contains("FOCUSED"));
            assert_eq!(lines[10].contains("Enter to focus"), width == 120);
            app.show_inspector = true;
            let lines = dashboard(&mut app, width);
            assert!(lines[10].contains("Inspector [FOCUSED]") && !lines[10].contains('?'));
            assert!(lines[22].contains("j/k scroll") && lines[22].contains("Enter/Esc back"));
            app.editing_filter = true;
            let lines = dashboard(&mut app, width);
            assert!(!lines[10].contains("FOCUSED") && lines[22].contains("Enter apply"));
        }
    }

    #[test]
    fn renders_every_populated_section_in_both_modes_at_minimum_size() {
        let backend = TestBackend::new(80, 24);
        let mut terminal = Terminal::new(backend).unwrap();
        let mut app = App::new(Some(DiagnosticMode::User));
        app.snapshot.cpu.cpu_model = "Fixture processor".into();
        app.snapshot.cpu.per_core_usage = vec![10.0, 20.0];
        app.snapshot.cpu.per_core_frequency = vec![2000, 2400];
        app.snapshot.memory.total_bytes = 8 * 1024 * 1024 * 1024;
        app.snapshot.memory.used_bytes = 4 * 1024 * 1024 * 1024;

        for mode in [DiagnosticMode::User, DiagnosticMode::Technician] {
            app.mode = Some(mode);
            for section in Section::ALL {
                app.current_section = section;
                app.prepare_view();
                terminal.draw(|frame| render(frame, &app)).unwrap();
                let buffer = terminal.backend().buffer();
                assert!(
                    buffer.content().iter().any(|cell| cell.symbol() != " "),
                    "{mode:?} {section:?} rendered a blank frame"
                );
            }
        }
    }

    #[test]
    fn renders_small_terminal_guard() {
        let backend = TestBackend::new(60, 18);
        let mut terminal = Terminal::new(backend).unwrap();
        let mut app = App::new(Some(DiagnosticMode::Technician));
        app.too_small = true;
        terminal.draw(|frame| render(frame, &app)).unwrap();
        let rendered = terminal
            .backend()
            .buffer()
            .content()
            .iter()
            .map(|cell| cell.symbol())
            .collect::<String>();
        assert!(rendered.contains("Terminal too small"));
    }

    #[test]
    fn thermal_views_keep_gpu_data_when_dell_cpu_access_is_permission_gated() {
        let backend = TestBackend::new(80, 24);
        let mut terminal = Terminal::new(backend).unwrap();
        let mut app = App::new(Some(DiagnosticMode::User));
        app.snapshot.thermals.gpu_temp = Some(53.0);
        app.snapshot.thermals.temperature_status =
            crate::observation::Observation::available("nvidia-smi");
        app.snapshot.thermals.gpu_temperature_status =
            crate::observation::Observation::available("nvidia-smi");
        app.snapshot.thermals.cpu_temperature_status =
            crate::observation::Observation::permission_denied(
                "Dell AWCC",
                "Administrator required",
            );
        app.snapshot.thermals.fan_status = crate::observation::Observation::permission_denied(
            "Dell AWCC",
            "Administrator required",
        );

        for section in [Section::Overview, Section::Thermals] {
            app.current_section = section;
            app.prepare_view();
            terminal.draw(|frame| render(frame, &app)).unwrap();
            let rendered = terminal
                .backend()
                .buffer()
                .content()
                .iter()
                .map(|cell| cell.symbol())
                .collect::<String>();
            assert!(rendered.contains("Graphics"));
            assert!(rendered.contains("Administrator"));
            assert!(!rendered.contains("Thermals not supported"));
        }
    }

    #[test]
    fn cargo_completion_notice_is_confined_to_the_intermediate_chooser_state() {
        let mut plain_terminal = Terminal::new(TestBackend::new(80, 24)).unwrap();
        let plain = App::new(None);
        plain_terminal.draw(|frame| render(frame, &plain)).unwrap();
        let plain_text = plain_terminal
            .backend()
            .buffer()
            .content()
            .iter()
            .map(|cell| cell.symbol())
            .collect::<String>();
        assert!(!plain_text.contains("Desktop app pending"));

        let mut pending_terminal = Terminal::new(TestBackend::new(80, 24)).unwrap();
        let mut pending = App::new(None);
        pending.cargo_gui_completion_notice = true;
        pending_terminal
            .draw(|frame| render(frame, &pending))
            .unwrap();
        let pending_text = pending_terminal
            .backend()
            .buffer()
            .content()
            .iter()
            .map(|cell| cell.symbol())
            .collect::<String>();
        assert!(pending_text.contains("Desktop app pending"));

        pending.mode = Some(DiagnosticMode::User);
        pending_terminal
            .draw(|frame| render(frame, &pending))
            .unwrap();
        let user_text = pending_terminal
            .backend()
            .buffer()
            .content()
            .iter()
            .map(|cell| cell.symbol())
            .collect::<String>();
        assert!(!user_text.contains("Desktop app pending"));
    }
    #[test]
    fn compact_and_wide_sections_support_inspection_filtering_and_ascii() {
        for (w, h) in [(80, 24), (140, 40)] {
            let mut terminal = Terminal::new(TestBackend::new(w, h)).unwrap();
            let mut app = App::new(Some(DiagnosticMode::User));
            app.preferences.ascii = true;
            app.preferences.no_color = true;
            for mode in [DiagnosticMode::User, DiagnosticMode::Technician] {
                app.mode = Some(mode);
                for section in Section::ALL {
                    app.current_section = section;
                    app.filter = "no match ✓".into();
                    app.show_inspector = true;
                    app.prepare_view();
                    terminal.draw(|f| render(f, &app)).unwrap();
                    let cells = terminal.backend().buffer().content();
                    assert!(cells.iter().all(|c| c.symbol().is_ascii()));
                    assert!(cells.iter().all(|c| c.fg == ratatui::style::Color::Reset));
                    let text = cells.iter().map(|c| c.symbol()).collect::<String>();
                    assert!(text.contains("Inspector"));
                    assert!(text.contains("filter"));
                }
            }
        }
    }
}
