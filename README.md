# The [davaz.com](http://davaz.com/)

![davaz.com](https://raw.githubusercontent.com/zdavatz/davaz.com/master/doc/screenshot-davaz-com.png)

## Setup

### Requirements

* Ruby, `>= 3.4` (tested with 3.4.5)
* MySQL, `>= 5.6`
* `sudo apt-get install default-libmysqlclient-dev`
* ImageMagick
* [Git LFS](https://git-lfs.github.com/) (for database dumps in `db/`)
* Apache2 `a2enmod proxy_html`
* cronolog (optional)
* daemontools
* `sudo apt-get install daemontools-run`

### Install

```zsh
: Ruby and Rubygems
: check your ruby version
% ruby --version
ruby 3.4.5 (2025-07-16 revision 20cda200d3) [x86_64-linux]

% echo 'gem: --no-ri --no-rdoc' > ~/.gemrc

% cd /var/www/new.davaz.com
% bundle install

: JavaScript libraries
% cd doc/resources
% curl -sLO https://download.dojotoolkit.org/release-1.7.12/dojo-release-1.7.12.tar.gz
% tar zxvf dojo-release-1.7.12.tar.gz
% mv dojo-release-1.7.12 dojo
```

### Configuration

Use sample files in `etc` directory.

```zsh
: Database (edit for your credentials)
% cp etc/db_connection_data.yml.sample etc/db_connection_data.yml

: Apache2 conf (see "Alias domains" below for the multi-host setup script)
% cp etc/davaz.com.conf.sample /etc/apache2/sites-available/001_davaz.com-ssl.conf

: Password for login
% cd /var/www/new.davaz.com
% echo "Salting" > etc/pw_server.salt # But use a different word!!
# To generate a user with a password (uses crypt() with the salt)
% bundle exec bin/generate_passwd_entry user@example.com mypassword >> etc/pw_server.passwords

: YouTube API keys for movie/short view counts (optional, one key per line)
% cat > .yt-keys <<EOF
# YouTube Data API v3 keys
YOUR_API_KEY_1
YOUR_API_KEY_2
EOF

: API tokens for /api/videos (optional)
% cp etc/api_tokens.sample etc/api_tokens
% bundle exec ruby bin/generate_api_token >> etc/api_tokens
```

### Video API (`POST /api/videos`)

A small JSON API for adding YouTube videos without going through the admin UI. Auth via `Authorization: Bearer <token>` (tokens in `etc/api_tokens`, one per line). The server fetches title/duration/description from the YouTube Data API, classifies by duration (`<=80s` CLI, `81-240s` SHO, `>=241s` MOV), inserts into `artobjects`, and optionally appends a promoted tag to `json/promoted_tags.json`.

```sh
curl -X POST https://davaz.com/api/videos \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"url":"https://www.youtube.com/watch?v=...","tag_color":"yellow"}'
# → 201 {"id":2949,"artgroup_id":"CLI","title":"...","url":"...","duration_seconds":42,"tag_added":{...}}
```

`tag_color` is optional: `"yellow"` appends to `promoted` (gold), `"purple"` to `promoted_violet`, `"red"` to `promoted_red`, `"green"` to `promoted_green`. If omitted, the server sniffs the YouTube description for one of those color names as a whole word (earliest occurrence wins) — so simply writing the color name in the description picks the bucket automatically. Status codes: `401` (bad token), `409` (URL already exists, returns existing `id`), `422` (missing/unrecognized URL), `405` (non-POST), `502` (YouTube API failed).

### YouTube 4K Migration

All Movies (artgroup `MOV`) and Shorts (artgroup `SHO`) on davaz.com are sourced exclusively from the `@gozipa` YouTube channel (Enhanced 4K versions). The `@jdavatz` channel contains the original non-4K uploads.

#### Rebuild from @gozipa (full rebuild)

Deletes all MOV/SHO entries and recreates them from @gozipa's Videos and Shorts tabs, using YouTube titles and descriptions. Deduplicates by normalized title, preferring Enhanced 4K versions. Emojis are stripped (MySQL `utf8` limitation).

```zsh
: Requires yt-dlp
% pip3 install yt-dlp

: Dry run (shows what would change)
% bundle exec ruby bin/rebuild_movies_shorts_from_gozipa.rb

: Apply changes
% bundle exec ruby bin/rebuild_movies_shorts_from_gozipa.rb --apply
```

#### Incremental update (legacy)

Updates existing entries to 4K URLs and scans for missing videos:

```zsh
: Dry run (shows what would change)
% bundle exec ruby bin/update_4K_shorts_movies_yt.rb --scan

: Apply changes
% bundle exec ruby bin/update_4K_shorts_movies_yt.rb --scan --apply
```

Channels: `@jdavatz` (originals), `@gozipa` (Enhanced 4K). The rebuild script classifies videos from the Shorts tab or `<=60s` as `SHO`, longer ones as `MOV`. Individual manual additions use a finer-grained duration rule: `≤80s` → `CLI`, `81–240s` → `SHO`, `≥241s` → `MOV` (see "Adding individual videos manually" below). YouTube Clips created by Jürg are also stored as artgroup `CLI`. The rebuild script also fetches upload dates from YouTube API v3 (requires `.yt-keys`).

#### Adding individual videos manually

For adding individual Enhanced 4K videos without a full rebuild, fetch metadata via YouTube Data API v3 (`venv` + Python or Ruby), check for duplicates by video ID and normalized title, then insert via `db_manager.insert_artobject`. Always delete old non-4K duplicates after inserting the 4K replacement. No app restart needed — videos appear on next page load.

Classification by duration (individual additions only — the rebuild script keeps the legacy `<=60s → SHO, >60s → MOV` rule):

| Duration | artgroup_id |
|----------|-------------|
| ≤80s (≤1:20) | `CLI` |
| 81–240s (1:21–4:00) | `SHO` |
| ≥241s (≥4:01) | `MOV` |

### Adding YouTube Clips

YouTube Clips don't have a channel tab or API endpoint — they can only be listed from an authenticated browser session. The recommended workflow uses cookies exported from a logged-in Chrome session:

1. In Chrome, log in to the account (e.g. @gozipa). Install a cookie-export extension like "Get cookies.txt LOCALLY".
2. Visit `https://www.youtube.com`, click the extension → Export → save the Netscape-format file (e.g. `txt/gozipa.txt`).
3. Repeat for each account (e.g. `txt/jdavatz.txt`). **Never commit these files to git** — they grant full account access.
4. Upload to the server and run:

```zsh
: Merge clips from one or more authenticated accounts into json/clips.json
% bundle exec ruby bin/fetch_clips_from_feed.rb txt/gozipa.txt txt/jdavatz.txt

: Apply to DB (inserts new clips, updates renamed titles)
% bundle exec ruby bin/import_clips --apply
```

The fetcher extracts clip_url, title, source_video_id, and duration directly from the `/feed/clips` page's `ytInitialData` — no yt-dlp required. After running, invalidate the cookies by signing out all YouTube sessions for that account.

**Legacy workflow** (DevTools console + yt-dlp): see `bin/import_clips` header for the console snippet. Note: yt-dlp now requires cookies for clip extraction, so the feed-based fetcher above is simpler.

Clip metadata (including source video IDs for thumbnails) is stored in `json/clips.json`. The `CLIP_SOURCE_VIDEOS` mapping in `youtube_helper.rb` reads from this file at runtime — no hardcoded mappings. Note: `clips.json` is read with explicit UTF-8 encoding since the daemontools service runs without a locale.

### Homepage Video Grid

The homepage displays three separate sections of randomized YouTube video thumbnail grids: **Movies**, **Shorts**, and **Clips**. Each section has its own header and infinite scroll (10 initially, 10 more on scroll). Thumbnails load from YouTube's static CDN — no API quota is used. Videos open in a new tab. The order is reshuffled on every page reload. Private, blocked, or deleted videos are automatically hidden (detected client-side via thumbnail image dimensions).

A type-ahead **search bar** above the grids filters all three sections by title and description in real time. The bar has a prominent violet border so it stands out against the page, and its placeholder rotates through sample queries (e.g. `chick`, `Georgien`, `Kazakh`) to hint at searchable content. **Whitespace-insensitive matching**: after a raw substring miss, the search compares query and field with all whitespace stripped, so `historie` finds `H I S T O R I E` and `wife?` finds `W   I   F   E  ?` regardless of spacing variants. Above the bar, a **tag cloud** of the top ~40 keywords (extracted from video titles only, stopwords filtered) is rendered server-side; clicking a tag fills the search field and filters the grids. The cloud spans the full viewport width (matching the ticker) and is **randomly shuffled on every page load**, so curated tags disperse naturally throughout the cloud instead of clustering. Curated tags live in `json/promoted_tags.json` and are loaded with mtime-based reload (edit the JSON and the change picks up on the next request — no service restart needed). The file has four color arrays plus stopwords: `promoted` (gold, draws attention), `promoted_violet` (violet, same look as derived tags but manually curated — used for multi-word labels like `Male Mating` or description-only matches like `Prix de Bâle`), `promoted_red` (pale-red pill, dark-red text), `promoted_green` (pale-green pill, dark-green text), and `stopwords` (tokens excluded from the derived tag list, used both for common words like `the`/`und`/`il` and for deduplicating gold-label tokens like `castelbel` so they don't also render as derived tags). Each entry is `[display label, search query]`. Promoted tags whose query matches no video at all are silently filtered out (same whitespace-insensitive rule as the client-side search, so a curated query like `w i f e ?` activates for titles with different spacing). Clearing the search restores the original grid layout with scroll-to-load.

### Clips Page

Clips have a dedicated listing page at `/en/works/clips/` (analogous to Movies and Shorts). Each clip shows a click-to-play YouTube embed, title, details, and a "More" link for the full art object detail view. Clips are stored with artgroup `CLI` in the database. Preview images fall back to YouTube thumbnails (via source video ID) when no local image is uploaded.

### Movies Page Sorting

The movies listing at `/en/works/movies/` shows each video with its YouTube view count and comment count. A sort bar at the top of the list lets you reorder videos client-side by **Default** (database order), **Most views**, or **Most comments**. Sorting is instant — no page reload — and uses `data-views` / `data-comments` attributes embedded on each movie's embed wrapper. View and comment counts are fetched together from the YouTube Data API v3 (`part=statistics`) and cached for 1 hour. The bar is styled in the page's gray-blue palette (`#738494` / `#d8dee4`) to match the existing top navigation.

When a 4K video has a known non-4K original on `@jdavatz`, the page renders a second stats line beneath the 4K line labelled "Original:" so the original's view/comment counts can be compared. The Original line is a link that opens the @jdavatz video on YouTube in a new tab. Sorting by views or comments uses the **aggregate** (4K + original) so videos with both versions rank fairly against single-version ones. The mapping lives in `json/movie_originals.json` (`{gozipa_id: jdavatz_id}`) and is built by:

```zsh
% bundle exec ruby bin/build_movie_originals.rb
```

The script fetches both channels via `yt-dlp --flat-playlist` and matches by normalized title (same rules as the rebuild script). Re-run it whenever new videos are added to either channel. The helper hot-reloads the JSON on mtime change — no service restart needed.

### Homepage Intro Text

The artist intro paragraph on the homepage is a heredoc in `src/util/lookandfeel.rb` (`intro_text`). It uses `<<~TEXT.gsub(/\n/, ' ').strip` so source-formatting newlines collapse to **spaces** (not empty string) — otherwise words from adjacent source lines glue together (`for\nthe` → `forthe`). Intentional line breaks inside the paragraph are written as explicit `<br>` tags.

### Alias domains & SEO consolidation

The canonical host is **`davaz.com`** (not `www.davaz.com`). Every other host the site answers for 301-redirects there at Apache level:

| Alias | → |
|---|---|
| `www.davaz.com` | `https://davaz.com/` |
| `davaz.ch`, `www.davaz.ch` | `https://davaz.com/` |
| `da-vaz.ch`, `www.da-vaz.ch` | `https://davaz.com/` |

The Apache config lives in `etc/davaz.com.conf.sample` and gets deployed to `/etc/apache2/sites-available/001_davaz.com-ssl.conf`. A single Let's Encrypt cert covers all 6 SANs.

To (re)deploy the alias setup after the sample config has been edited, or after adding another alias domain:

```zsh
% sudo bash bin/setup_alias_domains.sh
```

The script does a DNS preflight against `1.1.1.1` (every host must resolve to `65.109.137.20`), backs up the current site config under `/root/apache-config-backups/<timestamp>`, runs `certbot certonly --apache --expand` for all SANs, installs the new config, and reloads Apache — rolling back automatically if `apachectl configtest` or `systemctl reload` fails. Flags: `--skip-certbot` (cert already covers everything), `--skip-dns` (trust authoritative NS over public resolvers — useful right after a DNS change when public caches still hold NXDOMAIN), `--yes` (non-interactive).

### Software-update page

When the Rack backend on `:9292` is down (bundler crash loop, kill, unfinished `bundle install` after a Dependabot bump, …), Apache serves `doc/maintenance.html` instead of its gray default. The page is a **frozen snapshot of the homepage**: three sections (Movies / Shorts / Clips) of shuffled YouTube thumbnails, each tile linking to `youtube.com` so users can keep watching Jürg's videos even when davaz.com itself is entirely down. Thumbnails are served by YouTube's static CDN (no API quota, no runtime dependencies), and the page is self-contained (no external CSS/JS, no fonts).

**Design** matches davaz.com's CD/CI exactly: white background, 9 pt Verdana body text, `#996600` gold wordmark (the `a.lnavlink` color from `navigation.css`) with the soft drop-shadow from the Drawings heading, `#CC0000` red section headers. No decorative effects. Reads as a native part of the site.

**Infinite scroll**: the first 10 tiles per section are rendered as HTML (immediate paint); the remaining videos (currently 164 MOV + 88 SHO) are embedded as a JS payload and appended on scroll via `IntersectionObserver` with 600 px `rootMargin`. The observer unobserves on each hit, inserts the batch, and re-observes on the next animation frame — necessary because the observer only fires on *transitions*, and a sentinel inside the `rootMargin` after insertion never fires again without this nudge. Chains until the pool is exhausted or the sentinel finally falls out of view.

**Backend recovery**: no meta-refresh (would reset scroll position mid-browsing). Instead, a 30 s interval sends a `HEAD /` probe *only when the tab is hidden*, reloading on 2xx. Transparent return to the real site without disrupting the user while they're scrolling.

Wired up in the canonical VHost via `ProxyPass /maintenance.html !` + `ProxyErrorOverride On` + `ErrorDocument 502/503/504 /maintenance.html`. Preview it any time at `https://davaz.com/maintenance.html`.

Regenerate whenever the video catalogue changes:

```zsh
% bundle exec ruby bin/build_maintenance_page.rb                # all videos, shuffled
% bundle exec ruby bin/build_maintenance_page.rb --no-shuffle   # DB order (reproducible)
```

A daily cron job keeps the page fresh automatically. `bin/cron_build_maintenance_page.sh` is the wrapper: it sets up the rbenv path, `cd`s into the repo, holds a `flock` so overlapping runs skip cleanly, and appends output to `log/maintenance_build.log`. Install (user crontab, no root needed):

```zsh
% crontab -e
# add:
17 3 * * * /var/www/davaz.com/bin/cron_build_maintenance_page.sh
```

The script loads MOV/SHO/CLI video IDs via `DbManager#load_youtube_video_ids`, resolves CLI thumbnails to their `source_video_id` via `json/clips.json`, shuffles each group, and bakes a static HTML file with inline CSS, inline JS payload, and no runtime dependencies.

### SEO: canonical tag, meta description, robots.txt, sitemap.xml

`src/view/template.rb` injects a `<link rel="canonical">` pointing at `https://davaz.com<path>` into every page's `<head>`, together with a `<meta name="description">` and the GA4 `gtag.js` snippet (ID hardcoded in the same file). `doc/robots.txt` and `doc/sitemap.xml` are served as static files via SBSM's `app.rb` doc-lookup. Both use `https://davaz.com` (not www) consistent with the Apache redirect, so Google only indexes one host.

#### Submitting the sitemap to Google Search Console

Search Console doesn't re-fetch submitted sitemaps automatically after edits — resubmit via the API. `bin/submit_sitemap.rb` uses a service-account JWT bearer flow (no `google-api-client` gem):

```zsh
% bundle exec ruby bin/submit_sitemap.rb                              # defaults
% bundle exec ruby bin/submit_sitemap.rb https://davaz.com/ https://davaz.com/sitemap.xml
```

Credentials are read from `etc/gsc_service_account.json` (modern JSON key, preferred), or as a fallback from `etc/gsc_service_account.p12` + `etc/gsc_service_account.email` (legacy PKCS#12 — the P12 file doesn't carry the client email, so it's provided in a one-line text file next to it; default P12 password is `notasecret`). All three paths are `.gitignore`d and must stay `chmod 600`. Service-account prerequisites: Search Console API enabled in the same Google Cloud project as the service account, and the service-account email added as a user with Full permission on the Search Console property for davaz.com.

### Panorama Viewer (Pannellum)

360° panoramas on `/works/multiples/` are served by the bundled Pannellum viewer at `doc/resources/javascript/pannellum/pannellum.htm`, embedded with a `?panorama=<image_url>` query parameter (see `src/view/works/multiples.rb`). The bundled version was upgraded from Pannellum 2.2.1 (Dec 2022) to a newer 2.x build (Apr 2024) — adds mobile orientation control, modern `cursor:grab`/`grabbing` defaults, broader fullscreen prefix support, and the `contain:content` performance hint. The pre-upgrade file is kept locally as `pannellum.htm_back` (untracked).

### Database
* [Backup](https://github.com/zdavatz/davaz.com/tree/master/db)
* Dump DB: `mysqldump -u davaz -p -h localhost --databases davaz2 > davaz2_backup.sql`
* `# mysql -u root -h localhost -p`
* Create DB: `create database davaz2;`
* Grant DB rights: `grant all privileges on davaz2.* to davaz@localhost identified by 'password';`
* Flush: `flush privileges;`
* Restore DB: `mysql -u davaz -p -D davaz2 < migration_dump_2.12.2022.sql`

### Boot

[daemontools](http://cr.yp.to/daemontools.html) supervises the service.

* `cat /var/www/davaz.com/svc/run`
```zsh
#!/bin/sh
exec 2>&1
cd /var/www/davaz.com
exec setuidgid zdavatz /home/zdavatz/.rbenv/versions/3.4.5/bin/bundle exec rackup config.ru
```
* `cd /etc/service`
* `ln -s /var/www/davaz.com/svc/ davaz`

How to boot developer console.

```zsh
: Boot admin console
% bundle exec ./bin/admin
davaz> load_artgroups.length
-> 11
davaz> exit
-> Goodbye
```

## Test

### Dependencies

* Ruby `>= 3.4`
* Google Chrome or Firefox (for headless browser tests)
* [minitest](https://github.com/seattlerb/minitest)
* [Selenium WebDriver 4](https://www.selenium.dev/) (via [watir 7](https://github.com/watir/watir))

### Setup

```zsh
% git clone https://github.com/zdavatz/davaz.com.git
% cd davaz.com
% bundle install
```

Dojo toolkit is downloaded automatically on first test run.

### How to run

#### Test suite

```zsh
% bundle exec rake test
```

#### Single test method

```zsh
% bundle exec rake test TEST_OPTS="--name=TestLectures#test_lectures_toggle_hidden_dev_links"
```

### Current status

27 runs, 159 assertions, 0 failures, 0 errors, 5 skips (Ruby 3.4.5, headless Chrome).
Note: The admin movies WYSIWYG editor test has a known flaky cursor position issue in headless Chrome.

# TODO:

* Fix 5 skipped tests:
  * Stub of db_manager does not allow creation/update of art_objects
  * Shop does not show some help messages on validation failures
  * Movies: thumbnail of movie picture is not shown while running tests
  * Postal code validation message not shown
* Improve/add coverage for partial views

## License

Copyright (C) 2006-2016 ywesee GmbH.

This is free software;
You can redistribute it and/or modify it under the terms of the GNU General Public License (GPL v2.0).

See `LICENSE`.
