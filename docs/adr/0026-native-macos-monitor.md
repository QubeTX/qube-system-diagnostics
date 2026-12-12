# 0026. Use native controls for the macOS monitor

The 4.2.0 Mac monitor uses AppKit tables, search, menus, charts and an AppKit
settings window. It loads the bundle-relative Rust engine and contains no
collector of its own. The Intel and Apple Silicon release wrappers compile the
same Swift sources and the package producer combines the two slices. Windows
and Linux continue to use the existing Native SDK view and model.

The Mac thermal collector reads actual and maximum fan speed from AppleSMC.
It reports a percentage only for a positive maximum and an actual speed within
range. Mac18,1 also exposes temperature zones validated under separate CPU and
GPU loads. Preserve their channel identities, probe them read-only, and omit
missing values. Other models retain the sources their hardware exposes.

Release qualification uses physical M6 readings, native interaction and resource
measurements, signed universal package checks, and the existing six-target matrix.
The original timing and resource budgets apply to 4.2.0.
