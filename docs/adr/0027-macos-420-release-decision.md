# ADR 0027 — Mac performance evidence for 4.2.0

Accepted by the operator on December 11, 2026, for SD-300 4.2.0.

After reviewing the hosted Intel terminal CPU and Mac page-navigation measurements, the operator instructed “publish and deploy.” Accept those two results for this release. Keep the measured values, original thresholds and failed engineering verdicts. Codex owns the remaining optimization work in #r16 and #r17.

The 15-minute hosted Intel terminal run averaged 2.434% of one core against the 2% target. It used 28.57 MiB and exited cleanly. The physical M6 terminal averaged 1.785% and used 57.03 MiB. All four persistent providers were present. The other five hosted terminal targets met the CPU limit. [Terminal matrix](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/48899409852)

The physical M6 completed all four compact Processes visits within 15.1 ms. Some returns to CPU exceeded 16.7 ms. Hosted first visits to Drivers took 211.869 ms on Apple Silicon and 356.836 ms on Intel. Both architectures verified the controls, focus, exports and clean shutdown. Windows and all three Linux targets met their original interaction limits. All four Windows installer lifecycles passed. [Native interaction](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/48899025311) · [Windows installers](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/48900885051)

The operator also accepted the keyboard page-drawing overrun after reviewing the two independent measurements. On Apple Silicon the keyboard shortcuts switched between CPU and Overview. Input-to-presentation p95 was 22.134 ms against 50 ms. Frame work was 17.113 ms against 16.7 ms. Ordinary Processes refresh passed at 15.636 ms. [Keyboard and refresh evidence](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/48917150366)

Only completed macOS page-navigation cohorts may receive a separate release acceptance. Keyboard input-to-presentation still has a 50 ms limit. Ordinary refresh must meet its original 16.7 ms frame and 100 ms maximum limits. Compact controls, focus, clean shutdown, both private exports and all twelve distinct cohorts remain required. Preserve the independent Intel resource report as measured. Exact-source CI, installer integrity, signing and public verification retain their existing requirements. Physical Windows display inspection at 200% remains tracked in #ext.
