# Security

Coffer protects people's files, so security reports are welcome.

## Reporting a problem

Please report it privately: on GitHub, open the **Security** tab of this
repository and choose **Report a vulnerability**. Don't open a public issue
for it. You'll get an answer within a week.

Helpful in a report: what an attacker needs (another account on the machine,
a program running as the user, access to the disk), what they get, and the
steps or the code lines involved.

## Scope

- `bin/coffer`, the shell plugin (`Service.qml`, `CofferWidget.qml`), the Folio
  plugins, the desktop file and the systemd unit in this repository.
- Not in scope: gocryptfs itself (report those to
  [rfjakob/gocryptfs](https://github.com/rfjakob/gocryptfs)), and the limits
  the README's Security section already names (an unlocked folder, a
  compromised account, plaintext from before locking).

Only the latest version on `main` gets fixes.
