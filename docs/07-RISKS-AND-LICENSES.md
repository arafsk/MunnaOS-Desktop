# 07 — Risks and licences

| Risk | Mitigation |
|---|---|
| Apple Silicon only for fast Linux | State clearly in README and first-run screen. |
| GitHub Release file limit (<2 GB per file) | Split parts + manifest (docs/04). |
| Overlay can break when the base changes | Pin base id per profile; upgrade flow keeps /home only. |
| Sparse file does not shrink | Reset / export-import; test discard support. |
| Overlay config syntax unverified | Checked against the overlayroot 0.18 package config docs and initramfs script (docs/03); still needs a real-VM boot test in Phase 3. |
| Limited 3D graphics with Virtualization.framework | Document; evaluate Venus/libkrun path as a later experiment. |
| Distro trademarks / redistribution | Check each policy before publishing images (docs/04). |
| GPL/LGPL components if we fork UTM or bundle libraries | Keep source offers and NOTICE files; get a licence review. |
| Code in this zip is uncompiled | Phase 1 builds and fixes it first. |
| Notarization needs a paid Apple account | Optional; ad-hoc signing for personal use; Gatekeeper will warn others. |
