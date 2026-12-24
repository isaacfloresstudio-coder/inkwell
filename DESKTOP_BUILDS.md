# InkWell desktop test builds

Run python tools/build_desktop.py from this repository with Godot 4.7.2 on PATH or set GODOT to the executable. Install the matching standard export templates first. Outputs go to build/desktop. Windows and Android presets are unchanged.

The macOS ZIP includes a Universal 2 app. Extract it and move InkWell.app into Applications. It has an ad-hoc signature only (no Developer ID or notarization), so Gatekeeper blocks the first launch until the user clicks Open Anyway in System Settings > Privacy & Security. No security settings need to be changed for building.

Linux users on x86-64 can extract the tar.gz and launch ./InkWell/InkWell from the extraction directory. A graphical desktop is required. Every package (Windows, Linux and Mac) includes the project license, third-party notices and a README.txt for that platform, made from tools/release/README-<system>.txt with the version filled in. The Mac README walks through Open Anyway in Privacy & Security.

## Local verification · 2026-12-20

Exported from Windows. Verified archive integrity, executable modes, binary architecture, pack markers, Mac metadata and signature structures. Loaded each exported pack headlessly with a temporary library. This does not verify native launch or validate signatures with Apple. Test first launch, Documents permissions, save/reopen, file dialogs, scaling and update links in disposable user profiles on each target OS before publication.
## GitHub Actions

Desktop checks runs on pushes to feature/desktop-exports and master, and on pull requests to master. After merging, you can also use Run workflow. No release or site deployment is performed. The token is read-only and no signing secrets are needed.

Each runner installs checksum-pinned Godot 4.7.2, imports the project and runs every smoke suite with temporary app data. Windows builds the executable. Ubuntu packages both Linux and universal Mac builds. Both Mac runners download the same ZIP, check its signature and architectures and run the app natively. A temporary demo library is created and reopened in the exported app.

Download reports for logs and screenshots. Linux requires screenshots under Xvfb. Windows and Mac runners warn when graphical capture fails. Inspect these warnings even if headless startup passes. The packages-Linux artifact contains both Linux and Mac archives. The packages-Windows artifact contains the Windows ZIP. Artifacts expire after seven days.

Use a disposable user profile for local runs. Compare the two shelf and book screenshots and check native file dialogs, save and reopen, display scaling, and Gatekeeper separately before publishing. Ad-hoc signing does not provide Developer ID or notarization.
