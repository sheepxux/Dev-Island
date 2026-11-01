# Brand assets

- The user selected `scripts/assets/brand/dev-island-logo.png` as the official Dev Island logo on 2026-10-29. Its SHA-256 is `24b2590785dc13d498e8db647ecea172d16808d9858dcfc30cc93390ff8840f6`.
- Use this master for all Dev Island branding: app icon, welcome/settings screens, menu bar, documentation, installer and website. Preserve its lettering, screen position, colors, proportions, corners and transparency. Do not substitute earlier artwork or later design experiments.
- Generate native exports with `bash scripts/sync-brand-assets.sh`; only scale the master and add standard transparent app-icon padding. Do not redraw or add another corner mask. The menu-bar logo is full color (`isTemplate = false`).
- See `scripts/assets/brand/README.md` for the website project and asset workflow. Third-party agent logos and Apple system symbols are separate assets.
