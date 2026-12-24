React web UI for Pocket NAS. The HTTP contract is `../API.md`. The production build is `dist`, which the Rust server embeds or serves from disk.

- `src/design` holds the design tokens (`tokens.css`, light and dark) and shared element styles and motion (`base.css`).
- `src/art` holds the hand-drawn SVG components: logo, icons, file-type icons, illustrations, and the storage and progress rings.
- Screens live in `src/screens`; each has its own stylesheet. Tests sit next to the code; end-to-end tests are in `e2e`.
