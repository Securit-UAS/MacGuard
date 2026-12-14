# MacGuard V0.1

A native, reversible macOS parental downtime **prototype** built using SwiftUI and AppKit.

**Security disclaimer:** This is a visual test overlay, not a secure system login lock or tamper-resistant parental control. Do not deploy it for child account enforcement yet. The parental web portal, PIN authentication, remote approvals and parent alerts are NOT implemented in V0.1.

## Install/run on a Mac (macOS 13+)

Install Apple's Command Line Tools if needed:

```bash
xcode-select --install
```

Then run:

```bash
git clone https://github.com/Securit-UAS/MacGuard.git
cd MacGuard
swift run MacGuard
```

If the repository has already been cloned: `git pull && swift run MacGuard`.

## Test controls

- **Simulate: lock in 20 seconds**: starts a quick local test.
- **Test lock now**: shows the full-screen visual overlay immediately.
- **Developer unlock**: closes the overlay and restores audio volume where supported.
- **Grant 15 minutes**: temporary extension.
- **Emergency override**: enter a reason, wait 10 seconds, type a challenge, receive 15 minutes.
- **Request additional time**: records a request locally; does **not** notify parents yet.
- **Control + Option + Command + U**: developer escape shortcut (application menu item also available).
- **Quit** from the status-bar shield icon, or press Ctrl-C in the launching terminal.
- Log: `~/Library/Application Support/MacGuard/events.log`.

Daily downtime defaults to **23:00–07:00**, with notifications at **15, 10, 5, 3 and 1 minutes** beforehand.

## Current limitations

- Cannot guarantee that an overlay prevents switching apps, Force Quit, other Spaces or admin access.
- Audio muting is best-effort via the default output's CoreAudio virtual master volume. Some devices don't expose that volume; in the event of a crash, adjust it manually.
- Web parental administration, PIN verification and parent notifications are future features.
- No privileged installation, launch agent, signed application or secure persistence.
- Builds are intended for macOS and cannot be compiled/validated on Linux.
- This test application uses the Mac's local clock and does not yet persist policy changes.

## Security roadmap

1. Establish a reliable app build/test on the developer Mac.
2. Standard non-admin child accounts and a properly protected enforcement mechanism.
3. Authenticated parental portal, distinct accounts for two parents and optional local reauthentication PIN.
4. Server-stamped event log and queued notifications (including emergency overrides after offline use).
5. Signed and notarised app, packaged installer, policy cache and automatic restart.

**Never commit** family names, personal contact information, tokens, PINs, API keys or device identifiers to a public repository.
