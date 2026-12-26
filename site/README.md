# Pocket NAS marketing site

A plain static site: `index.html`, `styles.css`, `main.js` and `assets/`. There is no build step, no framework and no package to install. It makes no third-party requests (no CDN, web fonts, analytics or trackers), and it works when you open `index.html` straight from disk.

## Preview

```bash
cd site
python3 -m http.server 8000
```

Then open <http://localhost:8000>. Any static file server works, and so does double-clicking `index.html`.

## Deploy

Publish the `site/` folder as is. No build command is needed.

**GitHub Pages.** Pages can only serve `/` or `/docs` of a branch, so deploy `site/` with a workflow. Under Settings, Pages, set Source to "GitHub Actions", then add `.github/workflows/pages.yml`:

```yaml
name: Pages
on:
  push:
    branches: [main]
permissions: { contents: read, pages: write, id-token: write }
jobs:
  deploy:
    runs-on: ubuntu-latest
    environment: { name: github-pages, url: "${{ steps.deployment.outputs.page_url }}" }
    steps:
      - uses: actions/checkout@v4
      - uses: actions/upload-pages-artifact@v3
        with: { path: site }
      - id: deployment
        uses: actions/deploy-pages@v4
```

**Netlify.** New site from Git. Build command: leave empty. Publish directory: `site`.

**Cloudflare Pages.** Create a project from Git. Framework preset: None. Build command: leave empty. Build output directory: `site`.

## After you deploy

- In `index.html`, change the `og:image` and `twitter:image` values from `assets/og.png` to your full address, for example `https://example.com/assets/og.png`. Most social networks ignore relative image URLs. Add an `og:url` tag too.
- Search for `all3n2601/pocket-nas` if the repository moves.

## Notes for editing

- Colours, radii and fonts mirror `web/src/design/tokens.css`. Light and dark follow `prefers-color-scheme`, and the header toggle saves a choice in `localStorage` under `pocket-nas-site-theme`.
- Every claim on the page should stay true to the code and `README.md`. Do not add testimonials, user counts or prices. The project is free (MIT) and early-stage, and the page says so.
- Screenshots in `assets/` were captured from the real web app (`web/`) served by the real server (`server/`), running against a throwaway data folder with generated sample files. The Connect wizard shot shows example addresses (`192.168.1.20:8787`), not a real network. Each file is WebP and under 50 KB. If the UI changes, retake them at 1440x900 and keep personal paths, names and addresses out of frame.
- The hero animation lives in `main.js` and the `#flow` SVG. It pauses when off screen or when the tab is hidden, and it shows a still frame under `prefers-reduced-motion`.
