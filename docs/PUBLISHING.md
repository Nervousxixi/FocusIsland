# Publishing

GitHub Pages: on, source main /docs (decided by the maintainer 2026-12-10)

- Site: https://nervousxixi.github.io/Tokenisle/ (`docs/index.html`; `docs/.nojekyll` keeps the files as they are).
- Social preview: `docs/assets/social-preview.png` (1280×640, made from `social-preview.html`); upload it in the repo's Settings › General › Social preview.
- README demo: `docs/assets/demo.gif`, recorded from the site's island demo.
- Releases: run `bash scripts/package_release.sh` (default build, no Grok Bot) and attach **both** files from `build/release/`: `Tokenisle-<version>-macOS.zip` and the identical, stable-named `Tokenisle-macOS.zip` (the website's Download button points at `releases/latest/download/Tokenisle-macOS.zip`, so a release without it breaks the button). The in-app update check reads the latest release's `tag_name`, so tag it `vX.Y.Z` to match `VERSION`. It is ad-hoc signed, not notarized; the README's Download section explains the first launch.
