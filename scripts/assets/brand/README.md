# Dev Island official logo

`dev-island-logo.png` is the single approved master, explicitly selected by the user on 2026-10-29 from their uploaded image.

SHA-256: `24b2590785dc13d498e8db647ecea172d16808d9858dcfc30cc93390ff8840f6`

Use this exact image across the website, app, documentation and installer. Preserve its screen position, lettering, colors, proportions, corners and transparency. Do not replace it with an earlier design experiment or the later v5 alignment draft. Do not apply an extra rounded mask or redraw a monochrome substitute. Only proportionally scale for the destination.

Regenerate app, menu-bar and documentation exports with:

```sh
bash scripts/sync-brand-assets.sh
```

The app icon adds transparent macOS grid padding; the artwork itself remains unchanged. The menu-bar exports are full color and must use `isTemplate = false`. The DMG uses the app bundle icon, separately from its background artwork.

The website is maintained in Lovable project `16b0ed50-a034-4c89-8534-19867609b6e1`. Its logo, favicons, touch icon and manifest icons must derive from this same master.
