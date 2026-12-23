# Security

Report vulnerabilities through **Security → Report a vulnerability** on GitHub, not in a public issue.

What Screen Hub protects: another program on the Mac or the network must not see the display or
control the mouse. The Mac listens on `127.0.0.1` only, and clients must present a random token that
is handed over through adb. Programs that already run as your user can read that token.
