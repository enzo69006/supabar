# SupaBar

macOS menu bar app (Swift, SwiftUI, macOS 14+) that drives the `supa` command on a VPS over SSH.

- Interface and messages are in English. The app accepts both the English command output and the older French status words.
- No external dependencies. Stay simple, and do not add features outside v1.
- After each step: build with no warnings and run the tests.
- Tests use a simulated SSHClient, never the real server.
- The VPS hosts other production services. Without an explicit agreement, only `supa list` and `free -m` are allowed.
- Never write a key or a password into code, logs, tests, or Git.
- Never disable SSH host-key checking.
