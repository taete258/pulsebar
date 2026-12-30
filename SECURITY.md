# PulseBar — Security & Low-Footprint Engineering Model

## Security Controls

1. **Zero Third-Party Dependencies**
   - `Package.swift` defines **0 external dependencies**. All code compiles directly against macOS system frameworks (`Darwin`, `IOKit`, `SystemConfiguration`, `CoreWLAN`, `CoreLocation`, `EventKit`, `Carbon`, `Security`, `LocalAuthentication`, `AppKit`, `SwiftUI`, `ServiceManagement`).

2. **Local-Only Data & Loopback Restriction**
   - Core system telemetry reads strictly from local kernel/IOKit APIs (`getifaddrs`, `SCDynamicStore`, `host_processor_info`, `AppleSMC`, `AppleSmartBattery`) with no telemetry egress.
   - Optional AI tracking is **off by default**. Ollama queries are strictly restricted to loopback (`http://127.0.0.1:<port>/api/ps`, rejecting non-loopback hosts).

3. **Explicitly Scoped Subprocess & Privilege Boundaries**
   - Core system telemetry collectors do **not** spawn shell subprocesses.
   - Explicit, narrow invocations are limited to:
     - Optional `agy usage --json` (local CLI binary) for live AGY quota stats when enabled.
     - Optional `claude -p /usage` (local CLI binary, argument array, no user settings, hooks, MCP servers, or saved session) for the Claude plan quota when enabled: at most every 15 minutes while a PulseBar window is open, or on **Refresh Now**. The CLI signs in with its own credentials and contacts Anthropic; PulseBar never reads those credentials.
     - Read-only `/usr/bin/pmset -g` and `/usr/bin/sudo -n -l` checks (argument array, zero shell) inside the Battery popover.
     - User-initiated macOS power mode changes via `/usr/bin/sudo -n /usr/bin/pmset -a <powermode|lowpowermode> <0|1|2>`, gated by **Touch ID (`LAContext`)** and a one-time, admin-approved sudoers file at `/etc/sudoers.d/pulsebar-pmset` (`root:wheel`, `0440`, validated via `visudo -cf` before atomic `mv`, strictly validated username, zero wildcards).
     - Optional `ControlCenter` menu bar Clock trigger (requires user-granted Accessibility permission) to open native macOS Notification Center.

4. **Keychain & Clipboard Hygiene**
   - Wi-Fi password copy uses `Security.framework` (`SecItemCopyMatching`) directly, triggering standard macOS consent, and automatically clears the clipboard after **30 seconds** (only if `NSPasteboard.changeCount` is unchanged).

5. **C / Mach / IOKit Memory & Resource Safety**
   - Out-of-line Mach VM pages from `host_processor_info` are unconditionally freed via `pb_vm_deallocate` in `defer` blocks (`CPUCollector.swift`).
   - All `io_iterator_t`, `io_service_t`, and `io_connect_t` handles are paired with `IOObjectRelease` / `IOServiceClose`.
   - `CSysBridge.c` uses fixed stack buffers, explicit null termination, bounded `dataSize <= 32` SMC reads, `memcpy` instead of unaligned casts, and `__uint128_t` tick scaling.
   - Thread-safe `getnameinfo(..., NI_NUMERICHOST)` is used instead of `inet_ntoa`.

6. **Untrusted Input & Local Persistence Hardening**
   - External strings (process names, volume names, SSIDs, calendar titles) pass through `StringSanitizer`, stripping control characters and Unicode Bidirectional Override/Isolate characters (`U+202A..U+202E`, `U+2066..U+2069`).
   - Local JSON storage (`~/Library/Application Support/PulseBar/`) enforces `0700` directory permissions, `0600` atomic file permissions, rejects path traversal (`..`, `/`), refuses symlinks, caps file size (`256 KB`), and clamps polling intervals (`>= 0.5s`).
   - Optional Launch at Login tries `SMAppService.mainApp` first and falls back to a user-scoped, symlink-checked `~/Library/LaunchAgents/com.personal.pulsebar.plist` (`0644`).

7. **Hardened Runtime Code Signing**
   - Packaged via `scripts/build_app.sh` with `codesign --force --sign - --options runtime`.
