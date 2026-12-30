# Changelog

## 1.0.3

### Added
- Odoo 20 support. The app works with Odoo 16 to 20.
- The app lock also covers returning to the app, not only opening it.
- Self-signed servers: the certificate is shown and used only once approved.
  Settings lists the approved ones.
- Scanning a packaging or a weighed label counts its quantity, and scanning the
  product being made produces one more.
- A button to allow the camera when its permission was refused.

### Changed
- Two-factor sign-in talks to Odoo directly instead of loading the login page in
  a hidden browser. The browser is only used when a server needs it.
- Android and iOS are built from the same code.
- Session ids moved to secure storage. Nobody has to sign in again.
- A release build without its signing key stops with a message instead of
  producing an app that cannot be installed.
- The name on the sign-in screen is set in Manrope, an open source font.
- Unused code, packages and log output were removed, and classes are described
  with doc comments.

### Fixed
- A transfer, count or production that Odoo refuses is no longer shown as done;
  Odoo's reason is shown instead.
- Scans fill the line that is still short, and never overwrite a quantity or a
  lot number that was typed in.
- A scan that cannot be looked up because the connection dropped no longer says
  that the barcode does not exist.
- A scrap that Odoo refuses no longer leaves a draft behind.
- Backorders are only created or skipped after being asked.
- The password reset only reports success when Odoo confirms the email.
- Signing out always removes every saved account and password.
- A server or database that is only down for a while no longer signs the user out.
- Editing the server address while it is being checked no longer shows the answer
  for the old one.
- The update dialog opens the App Store page on iOS.

## 1.0.1

- First public release.
