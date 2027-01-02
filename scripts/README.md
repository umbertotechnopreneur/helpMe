# Build and package HelpMe

I keep development and packaging commands behind one entry point:

```powershell
pwsh -NoProfile -File ./scripts/HelpMe.ps1
```

With no arguments it prints help. Use this entry point locally. Implementations under `Common/` are private helpers.

## Local development

Install Git, PowerShell 7, and the .NET 10 SDK. Local builds default to Debug.

```powershell
pwsh -NoProfile -File ./scripts/HelpMe.ps1 -Command preflight
pwsh -NoProfile -File ./scripts/HelpMe.ps1 -Command restore
pwsh -NoProfile -File ./scripts/HelpMe.ps1 -Command build
pwsh -NoProfile -File ./scripts/HelpMe.ps1 -Command check-format
pwsh -NoProfile -File ./scripts/HelpMe.ps1 -Command check-xml
pwsh -NoProfile -File ./scripts/HelpMe.ps1 -Command clean
```

Use `-Command format` to apply formatting, `-Command status` for Git status, and `-Command changelog -Verify` to check the changelog. The changelog generator remains an internal utility called by this entry point. `-Command smoke` explicitly runs the basic CLI checks with a disposable data directory and no OpenAI credentials. Tests can reuse a matching build with `-NoBuild`.

Run automated tests and CLI smoke checks locally after the owner explicitly approves the proposed checks:

```powershell
pwsh -NoProfile -File ./scripts/HelpMe.ps1 -Command test
pwsh -NoProfile -File ./scripts/HelpMe.ps1 -Command clean
```

## Existing databases

The application uses SQLite schema 12 and does not automatically upgrade an existing schema 11 database. Close HelpMe and back up the database before carrying out any separately authorized manual migration.

Builds use `artifacts/build`; test results use `artifacts/test-results`. `clean` runs `dotnet clean` and removes those transient directories, disposable CLI smoke data, and notice-check output. It leaves packages, backups, and unrelated task directories alone. No command commits, pushes, changes a version, or publishes a release.

## Linux Debian packages

Build Debian packages on a Linux machine designated and authorized by the owner. When the owner authorizes the existing WSL environment, keep the checkout and build output on its Linux filesystem. Packages target glibc-based Debian/Ubuntu systems on x64 (`amd64`) and ARM64 (`arm64`).

Run the builder on Linux with `dpkg-deb`, `chmod`, and the development tools above:

```powershell
pwsh -NoProfile -File ./scripts/HelpMe.ps1 -Command deb -Runtime linux-x64
pwsh -NoProfile -File ./scripts/HelpMe.ps1 -Command deb -Runtime linux-arm64 -Configuration Release
```

The builder reads the version from `HelpMe/HelpMe.csproj`; it does not add a revision or change the project. Debug and Release outputs stay separate:

```text
artifacts/deb/debug/linux-x64/helpme_<version>_amd64.deb
artifacts/deb/release/linux-arm64/helpme_<version>_arm64.deb
```

Each output directory retains the package, `SHA256SUMS.txt`, and `package.json`. Intermediate publish and build trees are cleaned even after failure. An existing package is preserved: reinstall it directly, or use a fresh `-OutputDirectory artifacts/<task>`. Do not change versions to work around existing output.

The framework-dependent package declares `dotnet-runtime-10.0` and native libraries as dependencies. Configure a suitable package feed for your Debian version and architecture, or obtain the Microsoft .NET 10 Runtime from [Microsoft](https://dotnet.microsoft.com/en-us/download/dotnet/10.0). Files install under `/usr/lib/helpme`, with `/usr/bin/hm` as the command. The builder uses a native temporary directory to preserve Unix permissions even when your checkout is on NTFS. It does not run the app, install the package, alter shell profiles, or touch saved HelpMe data.

Install a matching native package explicitly:

```powershell
pwsh -NoProfile -File ./scripts/HelpMe.ps1 -Command install-deb -PackagePath ./artifacts/deb/debug/linux-x64/helpme_<version>_amd64.deb
```

The installer uses `sudo -n apt-get install --reinstall --no-install-recommends`, then checks package status and version. Reinstallation ensures that an explicitly selected local package replaces the installed contents even when its owner-selected version is unchanged. If sudo needs authentication, run `sudo apt install --reinstall ./path/to/package.deb` in your own terminal. Removal uses `sudo apt remove helpme`; your user data remains separate from installed files.

Bash can run conversational commands without PowerShell. PowerShell 7 is still required for PowerShell commands and the generated script, file-preview, and skill wrappers. Clipboard and PDF integrations are optional; see the [command guide](../docs/CLI_REFERENCE.md#linux-path-clipboard-and-pdf-integration).

## Local packaging and GitHub releases

Build Release packages from the same approved commit on the authorized machine for each platform. Prepare both x64 and ARM64 packages for a Debian release. Sign the final Debian packages with the approved OpenPGP key and verify the detached signatures. For direct Windows packages, use the Windows command below and verify the Certum signatures and timestamps before distribution.

The owner chooses the source version. Create the matching annotated `v<version>` tag after the source is on `main` and the owner explicitly authorizes tagging. For an authorized GitHub release, attach the completed MSI, ZIP, and Debian packages, the SHA-256 checksums, and the Debian signatures to the draft. Verify the copies prepared for upload. Publish after approval, then verify the downloads before removing any older release that the owner has authorized you to remove.

### Windows MSIX packages

Keep MSIX packages separate from GitHub Releases. For an authorized Store submission, run `HelpMe.ps1 -Command store-msix -Version <three-part-version>` on Windows. It prepares unsigned x64 and ARM64 packages with the reserved Store identity in `artifacts/store/<version>.0/`. Submit the packages through Partner Center.

Store, Debug, and Private packages require a separately installed Microsoft .NET 10 Runtime matching the package architecture. The `msix` command packages an already prepared framework-dependent Windows payload for Debug and Private use. These channels use the owner's official Certum certificate, selected through `VIBEWARE_RELEASE_CERTIFICATE_THUMBPRINT` and available with its private key in the current user's certificate store. Their publisher is the certificate subject. A different publisher produces a different Windows package identity and does not replace an older package signed under another publisher. `install-debug-msix` retains the explicit owner-selected four-part version and requires separate installation authorization. [Microsoft .NET 10 Runtime](https://dotnet.microsoft.com/en-us/download/dotnet/10.0)

The MSIX Start-menu entry uses a small Windows launcher to open the terminal. The `hm.exe` execution alias invokes the console app directly. Before installing a Debug package, the helper checks for a compatible shared .NET 10 Runtime for the selected architecture. It reports a missing prerequisite and its official download location.

### Direct Windows packages

Run `pwsh -NoProfile -File ./scripts/HelpMe.ps1 -Command windows -Architecture x64`
or choose `arm64`. The command uses WiX 5, the matching WiX UI and Netfx
extensions, and the Windows SDK SignTool.
It writes a signed MSI, a portable ZIP with the same signed application
payload, and SHA-256 checksums to `artifacts/windows/<architecture>/`.
Use the matching Microsoft .NET 10 Runtime. The MSI installs for the
current user and adds the installation directory to the user PATH. If the
matching runtime is missing, setup gives the Microsoft download location.
After an interactive installation, you can start HelpMe from the completion
window. A silent installation never starts it automatically.
Extract the ZIP and run `hm.exe` for portable use.

Both formats read the same trial record from
`%LOCALAPPDATA%\VibeWare\Licensing\Trials\helpme.json`. The private MSIX
uses the local trial; the Store MSIX reads its Store license.

Keep only the latest validated package for each channel and architecture, its checksum, and minimal metadata. Preserve pending Store uploads, requested rollback packages, backups, and unresolved failure evidence. Clean generated output with literal, verified paths under `artifacts/`; never wipe the whole directory. Full repository rules are in [AGENTS.md](../AGENTS.md).
