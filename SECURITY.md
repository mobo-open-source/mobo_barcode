# Security policy

## Reporting a vulnerability

Please do not open a public issue. Email **mobo@cybrosys.com** with a
description, the steps to reproduce it and the app version.

## Supported versions

Security fixes are made for the latest released version.

## Good to know

- Passwords are kept in the platform's secure storage (Android Keystore, iOS
  Keychain).
- Session ids are kept in the same secure storage.
- Server certificates are verified. On-premise Odoo servers often use a
  self-signed one: the app shows its fingerprint and uses that server only after
  you approve it. Approved certificates are listed, and can be removed, in
  Settings. A certificate that changes has to be approved again.
- `http://` servers are allowed for local networks. The password is then sent
  unencrypted, and the sign-in screens say so. Prefer `https://`.
