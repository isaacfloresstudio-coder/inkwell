# InkWell desktop test builds

Run python tools/build_desktop.py from this repository with Godot 4.7.2 on PATH or set GODOT to the executable. Install the matching standard export templates first. Outputs go to build/desktop. Windows and Android presets are unchanged.

The macOS ZIP includes a Universal 2 app. Extract it and move InkWell.app into Applications. It has an ad-hoc signature only. Gatekeeper may block it. Use Developer ID signing and notarization for a public release. No security settings need to be changed for building.

Linux users on x86-64 can extract the tar.gz and launch ./InkWell/InkWell from the extraction directory. A graphical desktop is required. Both archives include the project license and third-party notices.

## Local verification · 2026-12-20

Exported from Windows. Verified archive integrity, executable modes, binary architecture, pack markers, Mac metadata and signature structures. Loaded each exported pack headlessly with a temporary library. This does not verify native launch or validate signatures with Apple. Test first launch, Documents permissions, save/reopen, file dialogs, scaling and update links in disposable user profiles on each target OS before publication.

The source smoke suites returned zero. The phone test logged a pre-existing resized signal disconnect error. The store test also logged a diagnostic formatting error at line 127. The desktop packaging branch leaves these unrelated paths unchanged.
