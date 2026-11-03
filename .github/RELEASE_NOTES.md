Windows x64 offline installer bundling Microsoft's OpenSSH `10.4.0.0p1-Preview`.

- Download `OpenSSH-Server-10.4.0.0-x64-Offline-Setup.exe` and run it with administrator privileges. No internet connection is required during installation.
- The installer authorizes the elevated Windows account using the repository's embedded `keys/id_rsa.pub`. SSH login requires the matching private key. To use a different identity, rebuild with `build.ps1 -PublicKeyPath C:\path\id_rsa.pub`.
- Configures automatic service startup, per-user public key authentication, and an inbound firewall rule. Password authentication is disabled.
- Includes rollback and restores a pre-existing SSH service on uninstall. See the README for `/USER=`, `/PORT=`, and `/S` options.
- The release workflow verifies installation, repeat installation, administrator and standard-user SSH/SFTP, rollback, uninstall, and service migration on a disposable Windows runner before publishing.

This is a prerelease because the bundled upstream OpenSSH version is Preview. The outer installer is unsigned; bundled Microsoft executables retain their original signatures. The adjacent `.sha256` file contains the installer SHA-256 checksum.
