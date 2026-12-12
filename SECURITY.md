# Security

Sashwire holds macOS Screen Recording and Accessibility permissions, so
security problems matter. Please report them privately.

## Reporting a vulnerability

Use GitHub's private vulnerability reporting: the **Security** tab of this
repository → **Report a vulnerability**. Don't open a public issue.

Include what you found, how to reproduce it, and the Sashwire and macOS
versions.

## Remaining risks

Sashwire can't fully stop a program that already runs as the owner. In
brief (every known limit is in
[docs/SECURITY-MODEL.md](docs/SECURITY-MODEL.md#known-limits)):

- **SSH to this Mac.** A program running as the owner can give itself
  SSH access without a password, with a key in `~/.ssh/authorized_keys`
  or a command in `~/.zshrc` or `~/.ssh/rc`, then run
  `ssh localhost …/sashwire show <app>`. Both of the app's checks pass:
  the CLI really is signed and really runs in an SSH session. The menu
  bar entry shows the session when it's visible: the notch or a full
  menu bar can hide it, and on macOS 26 it can be turned off (see
  **Can't see the icon?** in the [README](README.md#usage)). So does
  macOS's screen-recording indicator, which can't be turned off but is
  out of view whenever the menu bar is hidden (in full screen, or with
  the menu bar set to hide automatically).
- **A debugger forging an ancestor.** The SSH-session check follows
  parent PIDs. When a debugger detaches (`PT_DETACH`), macOS hands the
  process back to its original parent by plain PID, which may name
  another process by then. So a program running as the owner that may
  debug other processes can forge a parent link. Planned hardening:
  compare unique process IDs (`p_puniqueid` with `p_uniqueid`).
- **When the peer's identity is read.** macOS finds a peer's audit token
  through the process that last used the peer's end of the socket at the
  moment it is read, such as a forked child that sent last. Sashwire
  reads it as soon as `accept` returns, before it reads anything from
  the connection, and requires its user to be the socket peer's user,
  which keeps out other users.

## Security model

[docs/SECURITY-MODEL.md](docs/SECURITY-MODEL.md) says what Sashwire
protects, who it defends against, where the trust boundaries are, which
code and tests hold each defence, and what it can't stop. A security
review was done in December 2026; the defences it led to are marked
"since the review" there.
The original design's threat table, which uses the old name Casement,
is in the
[design's security section](docs/superpowers/specs/2026-11-30-casement-design.md#security).
