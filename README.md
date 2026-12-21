# Article Card

A Mac app that turns an article link into a 16:9 card (publication logo, headline, subhead, byline and date) for use as an on-screen asset in videos. Cards export as transparent PNGs (3200 × 1800 for the standard 16:9 card), or as layered Photoshop files.

Making a card uses no AI and no paid service.

## Install

1. Download `ArticleCard-<version>.dmg` from this repository's **Releases** page. Download it only from there.
2. Open the disk image and drag **Article Card** into **Applications**.
3. Optional: check the download against the SHA-256 printed in the release notes.

   ```bash
   shasum -a 256 ~/Downloads/ArticleCard-*.dmg
   ```

### Opening it the first time

The app is not signed with an Apple Developer ID, so macOS blocks it once.

1. Open Article Card. macOS says it cannot be opened. Click **Done**.
2. Open **System Settings > Privacy & Security**, scroll to the Security section, and click **Open Anyway** next to the Article Card message.
3. Confirm with your password or Touch ID.

You only do this once per Mac. Later versions install themselves through **Article Card > Check for Updates…**, and each update is checked against the project's signing key before it is installed.

## Using the app

1. Copy an article link and press **Command-V**, or drop the link onto the window.
2. The card appears in the preview exactly as it will export. Fix any field in the panel on the right; every change redraws the card.
3. Tick **Subhead**, **Article image** and **Photo credit** as wanted, and pick **Light** or **Dark**. Under **Alignment**, each part of the card (logo, headline, subhead, photo, credit, byline) can be set left, centre or right. With the article image on, **Card shape** makes the whole card 4:5, 3:4 or 1:1 instead of 16:9, and the photo is shown whole, never cropped, unless **Photo shape** is set to crop it to 4:5, 3:4 or 1:1. On the 16:9 card the photo sits beside the text. Under **Fonts and Sizes**, each piece of text has its own font menu and size slider; **Auto** returns to the size the card picks.
4. Drag the logo, headline, subhead, photo, credit or byline in the preview to move it. Guide lines appear and the part snaps when it lines up with the card's centre or edges, with another part, or with its original place; hold **Command** to move freely. Click a part and use the arrow keys to nudge it one pixel at a time, or ten with **Shift**. **Reset Positions** puts everything back.
5. Press **Return** (or **Command-E**) to export the PNG, or drag **Drag Card Out** at the corner of the preview into your video editor.

| Key | Action |
|---|---|
| Command-V | Paste a link and load it |
| Return, Command-E | Export PNG |
| Shift-Command-E | Export as PSD |
| Command-S | Save this publication's logo and fonts to the library |
| Command-Z | Undo the last change |
| Escape | Cancel loading, or clear the card |
| Command-comma | Settings |

**If a site blocks the page** (paywall, bot check, timeout), the message under the link field offers **Type the Fields by Hand**. A saved logo and fonts still apply, so only the text needs typing.

### The library

When a logo is pulled from a page for the first time, the panel asks whether to save it. Once saved, every later article from that publication reuses the logo and fonts with no prompt. Subdomains share one entry, so `cooking.nytimes.com` uses the `nytimes.com` logo.

The sidebar lists saved publications. Use the plus and minus buttons to add or remove one, click a selected name to rename it, right-click for more, or drop an image file on a row to replace its logo. **Settings > Library** exports and imports the whole library as one file for sharing with the team.

The library lives in the app's Application Support folder, so updates never overwrite it:

```
~/Library/Containers/app.articlecard.ArticleCard/Data/Library/Application Support/ArticleCard/
  logos/index.json     one entry per domain: name, file, file_dark, source_url, saved_at, fonts
  logos/<domain>.png   logo for the light card
  logos/<domain>-dark.png   logo for the dark card
  fonts/               fonts fetched from Google Fonts
```

Article images are never saved. News photos are usually licensed, so including one is a choice made on each card.

### Logos and themes

A logo that is a single colour is repainted when only the wrong shade is saved, for example a white header logo used on the light card. The panel says when this has happened. To use a publication's own light version instead, add it from the command line with `logo save <domain> <file> --dark`.

### Fonts

Each card tries to match the publication's typeface, in this order: the font saved for the publication, the same font installed on this Mac, the same font from Google Fonts, then the closest free look-alike. The panel names the font and says whether it is an exact match or a look-alike. The app never copies font files from a publisher's site.

The look-alike table is `ArticleCard/Resources/lookalike-fonts.json`. To override one publication's font: `article-card font set nytimes.com "Playfair Display"`.

### Optional AI fallback

Off by default. With **Settings > Never use AI** switched off, AI is used only to fill a headline, byline or date that the page left empty, and such fields are marked so they get checked. Apple's on-device model is tried first (nothing leaves the Mac). A personal Claude API key, if one is added in Settings, is used only when a field is still empty after that. It is sent the trimmed top of the article and uses a small low-cost model. The key is kept in the macOS Keychain.

## Changing the card design

Edit two files. No code changes are needed.

- `ArticleCard/Resources/card.html` is the layout.
- `ArticleCard/Resources/card.css` holds sizes, spacing and the colours of both themes.

In a built app they are in `Article Card.app/Contents/Resources/`.

## Command line (optional)

The same pipeline is available as a command-line tool and as a Claude Code slash command.

```bash
swift build -c release --product article-card
```

```bash
.build/release/article-card "https://www.example.com/story" --theme dark --image
```

The tool prints what it extracted and waits for confirmation or corrections, then saves the PNG and prints its path. Run `article-card --help` for every flag. Library commands:

```
article-card logo list
article-card logo save <domain> <file-or-url> [--dark]
article-card logo remove <domain>
article-card logo repull <domain>
article-card font set <domain> <font name>
```

`/article-card <url>` works inside Claude Code when run from this folder (`.claude/commands/article-card.md`).

## Building

The project is a Swift package. It builds with full Xcode or with only the Command Line Tools.

```bash
scripts/test.sh            # unit tests, including saved pages from six publications
scripts/build-app.sh       # build/ArticleCard.app
scripts/build-app.sh --dmg # also the disk image and its SHA-256
```

To work in Xcode, open `Package.swift`. There is no `.xcodeproj`: the package is the project.

| Folder | Holds |
|---|---|
| `ArticleCard/App/` | App entry point, menus, app state, update controller |
| `ArticleCard/Models/` | `Article`, `Publication`, `CardOptions` |
| `ArticleCard/Services/` | `PageFetcher`, `MetadataExtractor`, `LogoLibrary`, `LogoResolver`, `FontResolver`, `CardRenderer`, `PNGExporter`, `PSDExporter`, `AIFallback`, `CardPipeline` |
| `ArticleCard/Views/` | Sidebar, card preview, options panel, settings |
| `ArticleCard/Resources/` | `card.html`, `card.css`, the look-alike font table |
| `ArticleCardTests/` | Unit tests and HTML fixtures |
| `cli/` | The command-line tool and slash command |
| `scripts/` | Build, test and release scripts |

Views never fetch or parse. They call Services, and Services return Models.

To add a fixture from a live page: `.build/debug/article-card fixture <url> ArticleCardTests/Fixtures/<name>.html`.

## Releasing

Pushing a version tag builds the app, publishes a GitHub Release with the `.dmg` and its checksum, and updates the update feed.

```bash
git tag v1.0.0
```

```bash
git push origin v1.0.0
```

### One-time setup

1. Create the Sparkle signing key on one maintainer's Mac. This stores the private key in that Mac's Keychain and prints the public key.

   ```bash
   .build/artifacts/sparkle/Sparkle/bin/generate_keys
   ```

2. Add the public key as the repository **variable** `SPARKLE_PUBLIC_ED_KEY`.
3. Export the private key to a file, add its contents as the repository **secret** `SPARKLE_PRIVATE_KEY`, move the file to one offline backup, and delete it from the Mac. Never commit it.

   ```bash
   .build/artifacts/sparkle/Sparkle/bin/generate_keys -x sparkle_private_key
   ```

4. In the repository settings: require two-factor authentication for the organisation, protect the `main` branch, protect `v*` tags so only maintainers can push them, and create an environment named `release` limited to those maintainers.

The update feed is `https://github.com/<owner>/<repo>/releases/latest/download/appcast.xml`. That address is only reachable without signing in when the repository is public. With a private repository, publish releases to a public releases-only repository and point `SU_FEED_URL` there.

### Developer ID signing and notarisation (optional)

Off by default. Adding the `DEVELOPER_ID_*` and `NOTARY_*` secrets listed at the top of `.github/workflows/release.yml` switches both on, with no other changes. This removes the first-open approval step and lets macOS verify that a download is untampered. It needs a paid Apple Developer Program membership.

## Security notes

- Only public `http` and `https` links are accepted. File links, this Mac and private network addresses are refused, including after redirects.
- Article pages load in a throw-away WebKit view: nothing is kept on disk, there is no script bridge into the app, and pop-ups, downloads, dialogs and permission requests are refused.
- Every value read from a page is treated as plain text and escaped before it reaches the card template. The template is drawn in a separate web view with JavaScript off and the network blocked.
- Downloaded logos are size-limited and type-checked by their bytes, then redrawn as flat PNGs. SVG logos are stripped of scripts and outside references first, and only the flat image is kept.
- Fonts come only from this Mac or from Google Fonts.
- The app runs in the App Sandbox with two permissions: outgoing network connections, and files you pick. A build that updates itself also needs Sparkle's two helper-service exceptions; Sparkle cannot update a sandboxed app without them.
- Imported library files are checked against a fixed format. Unknown fields, oversized or invalid images, and bad domains are rejected, and file names are rebuilt from the domain.
- No analytics. The app contacts only the article's site, Google Fonts, the update feed and, if enabled, the chosen AI provider.
- Unsigned builds are signed ad hoc without the hardened runtime, because the hardened runtime will not load a bundled framework without a shared Team ID. Developer ID builds have it on.

## Open questions

- Final card size and how much of the frame it should fill (now 1408 × 792 on a 1600 × 900 canvas).
- Exact colours for the light and dark themes (set at the top of `card.css`).
- Which look-alike fonts to use for proprietary typefaces (`lookalike-fonts.json`).
- Whether to save per-publication defaults for the subhead, image and credit choices (not saved today).
