//! Human-readable update output. The desktop coordinator uses JSON instead.
use std::io::IsTerminal;

use super::InstallChannel;

pub(super) struct Terminal {
    color: bool,
    ascii: bool,
}

impl Terminal {
    pub(super) fn new(stream: impl IsTerminal) -> Self {
        let preferences = crate::settings::tui_preferences();
        let dumb = std::env::var("TERM").is_ok_and(|term| term == "dumb");
        let color = stream.is_terminal()
            && !dumb
            && !preferences.no_color
            && std::env::var_os("NO_COLOR").is_none();
        #[cfg(windows)]
        let color = color && crossterm::ansi_support::supports_ansi();
        Self {
            color,
            ascii: dumb || preferences.ascii || std::env::var_os("SD300_ASCII").is_some(),
        }
    }

    fn paint(&self, code: u8, text: &str) -> String {
        if self.color {
            format!("\x1b[{code}m{text}\x1b[0m")
        } else {
            text.to_owned()
        }
    }

    pub(super) fn checking(&self) -> String {
        format!("\n  {} Checking for SD-300 updates...", self.paint(36, "*"))
    }

    pub(super) fn available(&self, current: &str, latest: &str, channel: InstallChannel) -> String {
        let star = self.paint(36, "*");
        let arrow = self.paint(36, "->");
        format!(
            "  {star} Update available: v{current} {arrow} v{latest}\n  {star} Updating via {}...\n",
            channel.update_label()
        )
    }

    pub(super) fn repairing(&self, version: &str, channel: InstallChannel, reason: &str) -> String {
        format!(
            "  {} Repairing the SD-300 v{version} desktop app via {}...\n    {reason}\n",
            self.paint(36, "*"),
            channel.update_label()
        )
    }

    pub(super) fn success(&self, message: &str) -> String {
        let tick = if self.ascii { "[OK]" } else { "✓" };
        format!("  {} {}", self.paint(32, tick), self.paint(32, message))
    }

    pub(super) fn failure(&self, message: &str) -> String {
        let cross = if self.ascii { "[XX]" } else { "✗" };
        format!(
            "  {} {}\n    Recovery downloads: {}",
            self.paint(31, cross),
            self.paint(31, &format!("SD-300 update failed: {message}")),
            super::RELEASES_PAGE
        )
    }
}

impl InstallChannel {
    pub(super) fn update_label(self) -> &'static str {
        match self {
            Self::ShellInstaller => "managed shell installer",
            Self::PowerShellInstaller => "managed PowerShell installer",
            _ => self.label(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn colored_progress_and_completion_identify_the_product_in_a_chain() {
        let ui = Terminal {
            color: true,
            ascii: false,
        };
        let channel = InstallChannel::ShellInstaller;
        let message = format!("SD-300 updated to v4.3.1 via {}", channel.update_label());
        let output = format!(
            "{}\n{}\n{}\n",
            ui.checking(),
            ui.available("4.3.0", "4.3.1", channel),
            ui.success(&message)
        );
        assert_eq!(output, concat!(
            "\n  \x1b[36m*\x1b[0m Checking for SD-300 updates...\n",
            "  \x1b[36m*\x1b[0m Update available: v4.3.0 \x1b[36m->\x1b[0m v4.3.1\n",
            "  \x1b[36m*\x1b[0m Updating via managed shell installer...\n\n",
            "  \x1b[32m✓\x1b[0m \x1b[32mSD-300 updated to v4.3.1 via managed shell installer\x1b[0m\n"
        ));
    }

    #[test]
    fn plain_output_keeps_repairs_and_failures_distinct() {
        let ui = Terminal {
            color: false,
            ascii: true,
        };
        assert_eq!(
            ui.success("SD-300 is already on the latest version (v4.3.1)"),
            "  [OK] SD-300 is already on the latest version (v4.3.1)"
        );
        assert_eq!(
            ui.repairing("4.3.1", InstallChannel::MsiGlobal, "Missing app"),
            "  * Repairing the SD-300 v4.3.1 desktop app via Global MSI...\n    Missing app\n"
        );
        assert_eq!(
            ui.failure("Check failed"),
            format!(
                "  [XX] SD-300 update failed: Check failed\n    Recovery downloads: {}",
                super::super::RELEASES_PAGE
            )
        );
    }
}
