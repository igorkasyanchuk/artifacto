# Artifacto

Drop a self-contained HTML (or Markdown) file, get a public link. No account, no
login. The link expires after 14 days. A running instance explains itself at `/help`.

![An artifact page with the wrapper bar and three comment pins](docs/screenshot.png)

## How the loop works

1. An agent publishes a page with one `curl` and gets a link.
2. Readers click anywhere on the page to leave a comment.
3. The agent reads the comments and updates the same URL.

Works with Claude Code, Codex, Cursor, or anything that can run `curl`.

**Live instance:** <https://artifacto.igorkasyanchuk.com/> — running in
single-origin mode, so artifacts share an origin with the app and lean on the
sandbox instead of a second domain. Read **Single-origin mode** below before
putting anything that matters there.

Built for AI agents first: `skills/artifacto/SKILL.md` teaches Claude Code, Codex,
Cursor or anything else that can run `curl` to publish and then update the same link.
A running instance serves it at `/skill`, rewritten to point at that instance. The
file is the same for every agent; only the directory it is read from differs —
`.claude/skills` for Claude Code, `.agents/skills` for Codex:

```bash
DIR=.claude/skills   # or .agents/skills for Codex
mkdir -p $DIR/artifacto
curl -fsS https://your-app.example.com/skill -o $DIR/artifacto/SKILL.md
```

`-f` there so a failed fetch does not write an error page into the skill file. Every
other call in the skill drops it, because the API explains its failures in the JSON
body and `-f` throws that body away.

## Why two domains

Artifacto hosts **arbitrary third-party HTML with JavaScript**, uploaded by anyone.
Isolation is the architecture. Set `CONTENT_HOST` and you get it:

| Zone | Serves | Notes |
|---|---|---|
| `APP_ORIGIN` (e.g. `https://artifacto.igorkasyanchuk.com`) | Landing page, wrapper page, API, admin | Sessions and cookies live here |
| `<slug>.CONTENT_HOST` (e.g. `<slug>.artifactousercontent.com`) | The artifact itself | Separate registrable domain, one origin per artifact, no cookies ever set |

The app itself is not host-constrained — it answers on whatever domain it is
deployed under, and `APP_ORIGIN` only pins the origin used in `frame-ancestors`
and in the URLs the API returns. `CONTENT_HOST` must be a **different registrable
domain**, not a subdomain of the app — that is what makes it impossible for an
artifact to receive an app cookie. Give it a boring, unbranded name: it will eventually be reported for
somebody's phishing page, and you do not want your brand in that blocklist.

Each artifact gets its own subdomain, so no two artifacts share `localStorage`,
`sessionStorage` or `IndexedDB`.

### Single-origin mode

Leave `CONTENT_HOST` unset and there is no second domain: artifacts are served
from `/raw/<slug>` on whatever host the request arrived on. One domain, no DNS
work, nothing to configure — and no origin boundary either.

To make up for it, `RawController` drops `allow-same-origin` from the sandbox in
this mode, which gives every artifact an opaque origin. That restores most of
what the second domain was doing: an artifact still cannot read the app's
storage, and no two artifacts share any. The costs are real, though:

- `localStorage`, `sessionStorage` and `IndexedDB` stop working inside artifacts.
- The app's own origin now serves attacker-supplied HTML, so anything reported
  for phishing is reported against your domain, not an unbranded one.
- The postMessage channel targets `*` instead of a named origin, because an
  opaque origin cannot name itself.

`CONTENT_HOST` is optional: single-origin mode is a complete, supported setup.
Add a content domain when these costs stop being acceptable for your instance.

Artifacts are served under a policy that blocks `fetch`, form submission, top-level
navigation, popups, downloads and every external resource. `allow_network=true`
opens `connect-src` for one artifact and nothing else. See `RawController`.

One thing no policy can stop: an artifact navigating *its own frame*
(`location = "https://…"`). Browsers dropped CSP `navigate-to`, so the frame can
load an outside page, and a URL is a channel that can carry data out with it. The
wrapper's `<iframe sandbox>` attribute is what bounds that: unlike the CSP header,
it applies to whatever the frame navigates to, so the outside page is still
sandboxed — opaque origin, no top-level navigation, no popups, no forms, no
downloads — and still framed under the Artifacto bar.

Uploaded HTML is never sanitized — stripping `<script>` would break every
interactive artifact. Markdown is different: we render it, so it is sanitized and
gets a much stricter policy.

### Saved state

An artifact can remember what its readers do — a ticked box, a picked option, a
typed note — through `window.artifacto`, which the injected hook defines, or a
`data-artifacto="key"` attribute on a control. The frame still cannot reach the
network: the wrapper page hands it the stored state over `postMessage` and saves
what it reports back to `/api/v1/artifacts/:slug/state`. State lives in
`artifacts.state` (jsonb, 64 KB cap), beside the body rather than in it, so a `PUT`
of a new version keeps it. Like comments, anyone holding the link can read and
change it; replacing it wholesale takes the edit token. `skills/artifacto/SKILL.md`
documents the SDK and the API.

## Local development

```bash
bin/setup
bin/rails server -p 3000
```

Then open <http://localhost:3000>. With nothing configured this runs in
single-origin mode and artifacts appear at `http://localhost:3000/raw/<slug>`.

To develop against the two-zone layout instead, set `CONTENT_HOST` to a
`*.localhost` name — browsers resolve those to 127.0.0.1 with no `/etc/hosts`
editing:

```bash
CONTENT_HOST=usercontent.localhost APP_ORIGIN=http://localhost:3000 bin/rails server -p 3000
```

Artifacts then appear at `http://<slug>.usercontent.localhost:3000/`.

If port 3000 is taken, pass the port in both places so generated URLs match:

```bash
PORT=3100 bin/rails server -p 3100
```

Run the suite — it covers the isolation headers, so a regression there fails the build:

```bash
bin/rails test
```

## Configuration

There are no encrypted credentials. Every secret is an environment variable, and
the app reads nothing from disk that is not in git.

**Required in production**

| Variable | Example | Purpose |
|---|---|---|
| `SECRET_KEY_BASE` | `4f8a1c...` (128 hex chars, from `bin/rails secret`) | Signs cookies and the PIN tokens |
| `AR_ENCRYPTION_PRIMARY_KEY` | `9d3b7e...` (32+ chars, from `bin/rails secret`) | Encrypts `artifacts.creator_ip` at rest |
| `AR_ENCRYPTION_DETERMINISTIC_KEY` | `2a5f10...` (32+ chars, a *different* `bin/rails secret`) | Deterministic encryption key |
| `AR_ENCRYPTION_SALT` | `c710b4...` (32+ chars, a *third* `bin/rails secret`) | Key derivation salt |
| `DATABASE_URL` | `postgres://artifacto:s3cret@artifacto-db:5432/artifacto_production` | Merged over `config/database.yml`. Use the `DB_*` vars below instead if you prefer |
| `REDIS_URL` | `redis://artifacto-redis:6379/0` | Sidekiq queue and cron, and `Rails.cache` — which is where the API's rate-limit counters live, so this is not optional |
| `IP_HASH_SECRET` | `e91c44...` (a *fourth* `bin/rails secret`) | HMAC key for `creator_ip_hash`. A known key turns every hash back into an IP, so there is no production default. Rotating it orphans existing bans |
| `ADMIN_PASSWORD` | `a-long-random-string` | Password for the admin `bin/rails db:seed` creates on the first boot. Read only by the seed, which fails without it in production |

Boot fails loudly if `IP_HASH_SECRET` or any of the `AR_ENCRYPTION_*` keys are
missing, so a misconfigured deploy never quietly writes unencrypted or
reversible IPs.

**Zones**

| Variable | Default | Example | Purpose |
|---|---|---|---|
| `CONTENT_HOST` | unset → single-origin mode | `artifactousercontent.com` | Optional. Parent domain for artifact subdomains. Must be a different registrable domain from the app |
| `APP_ORIGIN` | unset → taken from the request | `https://artifacto.igorkasyanchuk.com` | Origin used in `frame-ancestors` and the artifact's postMessage target. **Required when `CONTENT_HOST` is set**, ignored otherwise |

**Runtime**

| Variable | Default | Example | Purpose |
|---|---|---|---|
| `SIDEKIQ_IN_PUMA` | unset | `true` | Run Sidekiq inside Puma. Single-process Puma only — boot refuses it when `WEB_CONCURRENCY > 1` |
| `SIDEKIQ_CONCURRENCY` | `3` | `5` | Sidekiq threads. Counted into the Active Record pool |
| `RAILS_MAX_THREADS` | `3` | `5` | Puma threads. Also counted into the pool |
| `WEB_CONCURRENCY` | unset (single process) | `2` | Puma workers. Incompatible with `SIDEKIQ_IN_PUMA` |
| `PORT` | `3000` | `3000` | Puma's port. Thruster fronts it on 80 in the image |
| `RAILS_LOG_LEVEL` | `info` | `debug` | |
| `FORCE_SSL` | `true` | `false` | Redirects to https and marks cookies secure, assuming TLS terminates at the proxy in front. Set `false` only if the app is really served over http |

**Application**

| Variable | Default | Example | Purpose |
|---|---|---|---|
| `MAX_UPLOAD_BYTES` | `5242880` | `10485760` | Hard upload limit |
| `DEFAULT_TTL_DAYS` | `14` | `14` | Default lifetime, 1–30 allowed. An account's max expiration (`/admin/users`) can raise or lower the ceiling for that account |
| `ARTIFACT_CACHE_SECONDS` | `300` | `0` | How long a served artifact stays fresh in browsers and at the edge. A `PUT` keeps the URL, so this is also how long a reader can keep seeing the previous version after an update. `0` forces revalidation on every view, answered by the ETag with a 304 |
| `ADMIN_EMAIL` | `admin@example.com` | `you@example.com` | The admin `bin/rails db:seed` creates, with `ADMIN_PASSWORD`. Seeding sets the password every run, so it also recovers a lost one |
| `ABUSE_EMAIL` | unset | `abuse@example.com` | Optional. Contact shown on `/terms` for abuse reports, takedown and privacy requests. Unset, the contact section and every mention of an address are left out, and the page points at the Report form alone |
| `BEHIND_CLOUDFLARE` | unset | `true` | Trust Cloudflare's address ranges and read the visitor from `CF-Connecting-IP`. **Required behind Cloudflare**: without it every visitor looks like a Cloudflare edge, so per-IP rate limits are shared by strangers and IP hashes name Cloudflare. See `config/initializers/cloudflare.rb` |
| `UMAMI_SCRIPT_URL` / `UMAMI_WEBSITE_ID` | unset | `https://umami.example.com/script.js` / `1e2aadcd-...` | Optional page-view analytics on the landing, help and terms pages, and nowhere else. Both or nothing; the script's origin is added to those pages' `script-src` and `connect-src` only. The URL must be absolute http(s): boot fails on anything else |
| `CF_ZONE_ID` / `CF_API_TOKEN` | — | `0a1b2c...` / `v1.0-...` | Purge the CDN on update. The job no-ops without them, and in single-origin mode |

**Database, if you are not using `DATABASE_URL`**

| Variable | Default | Example |
|---|---|---|
| `DB_HOST` | `localhost` | `artifacto-db` |
| `DB_PORT` | `5432` | `5432` |
| `DB_USER` | `artifacto` | `artifacto` |
| `ARTIFACTO_DATABASE_PASSWORD` | — | `a-long-random-string` |

## Deploy

Any Docker host works — the image reads everything from env vars, so there is no
`master.key` to ship. The smallest deploy that runs is single-origin mode:
`SECRET_KEY_BASE`, the three `AR_ENCRYPTION_*` keys, `IP_HASH_SECRET`,
`ADMIN_PASSWORD`, `DATABASE_URL`, `REDIS_URL` and `SIDEKIQ_IN_PUMA=true` — plus
`BEHIND_CLOUDFLARE=true` if Cloudflare is in front. No hostname is configured anywhere, so the app
answers on whatever domain the platform gives it. Read **Single-origin mode**
above before leaving it that way.

Generate the six secrets (`SECRET_KEY_BASE`, the three `AR_ENCRYPTION_*`,
`IP_HASH_SECRET`, `ADMIN_PASSWORD`), one run each:

```bash
bin/rails secret
```

`config/deploy.yml` still describes a Kamal deploy onto one small box: Postgres
and Valkey run as accessories next to the app, and Sidekiq runs inside Puma.

**Give the app an `https://` domain before you trust any form on it.** In Coolify
that is the scheme in the Domains field: with `http://` it only builds a port-80
router, never requests a certificate, and Traefik answers 443 with
`no available server`. Meanwhile `FORCE_SSL` defaults to on, which pairs
`assume_ssl` with `force_ssl`, so Rails believes every request already arrived
over TLS and marks the session cookie `Secure`. A browser discards a `Secure`
cookie from an `http://` origin, which empties the session and fails CSRF
verification — every form returns 422 while the pages themselves look fine.

So: use `https://` and leave `FORCE_SSL` alone. Set `FORCE_SSL=false` only for a
deploy that genuinely has no TLS in front of it, and expect no secure cookies.

**Networking.** kamal-proxy takes every host that reaches it, because it has to
answer for the app's own hostname and for every artifact subdomain. Let's Encrypt cannot issue
that wildcard over HTTP-01, so TLS terminates at Cloudflare and the last hop runs
through a Cloudflare Tunnel (`tunnel` accessory). The box needs no certificate and
no inbound port. Point both public hostnames at `http://kamal-proxy:80` in the
tunnel's config.

### Cloudflare

Both zones, free plan. The live instance runs single-origin, so only the app zone
exists there; the content-zone rules apply once `CONTENT_HOST` is set.

**App zone**
- Set `BEHIND_CLOUDFLARE=true` on the app, or every rate limit counts Cloudflare's
  edge addresses instead of visitors.
- WAF managed rules on; rate limiting rule on `POST /api/v1/*`.
- **Turn Bot Fight Mode off.** It blocks `curl`, which breaks the skill — this is
  the most common cause of mysterious 403s here.

**Content zone**
- Wildcard `*` record, proxied. Universal SSL covers one level of subdomain.
- Cache rule: cacheable, edge TTL respects origin.
- **Configuration rule for the whole zone: Rocket Loader OFF, Auto Minify OFF,
  Email Obfuscation OFF, Mirage OFF.** These inject Cloudflare's own JavaScript
  into the HTML, which corrupts artifacts and adds a script the policy does not
  expect. Not optional.
- Consider submitting the zone to the [Public Suffix List](https://github.com/publicsuffix/list).
  Once accepted, browsers refuse zone-wide cookies there, closing the last way one
  artifact could interfere with another.

After deploying, confirm Cloudflare did not rewrite a body:

```bash
curl -s https://<slug>.<content-host>/ | gunzip | sha256sum
```

Compare against `Artifact#served_html` for that slug. A mismatch means Rocket
Loader is on.

## Comments

Readers annotate an artifact in place: click **Comment** in the wrapper bar, click a
spot in the page, type. A pin appears there and stacks into a thread on repeat
visits. **Hide pins** takes the whole overlay off the page for as long as the tab
stays open, so the artifact can be read without them. **All comments** in the same bar opens a side panel listing every one of
them — including the ones whose anchor no longer resolves — and deletes any of
them against the artifact's edit token, which the panel asks for once and keeps
in `localStorage`. No account — whoever holds the link can comment.

**×** at the end of the bar closes it and hides the pins, giving the artifact the
whole window; a small button in the bottom corner brings both back. The URL gains
`?fullscreen=1`, and a link carrying that opens the artifact that way.

The name box beside the comment body is optional and unverified: it is stored as
`comments.author`, returned by the API, and remembered in `localStorage` so the
same reader does not retype it on the next artifact. Nothing checks it, so it
labels a thread and nothing more.

The wrapper page and the artifact never share a document, so the whole feature
runs over the `postMessage` channel opened by `app/javascript/artifact_agent.js`:

| Direction | Message | Payload |
|---|---|---|
| artifact → app | `artifacto:ready` | — |
| artifact → app | `artifacto:anchor` | the clicked element's selector, a text quote, the click's position inside that element, click coordinates |
| artifact → app | `artifacto:positions` | where each anchor currently sits, re-sent on scroll and resize |
| app → artifact | `artifacto:mode` | comment mode on/off |
| app → artifact | `artifacto:anchors` | the selectors and quotes to resolve |

**Comment bodies never cross into the artifact.** The frame is asked where things
are and nothing else; every body is fetched, stored and rendered on the app origin,
with `textContent`, so reader text can never become markup in either zone.

**The pin goes back where the click was.** A selector on its own only ever names an
element, and an element only has a corner — click the middle of a page and the
anchor is `<body>`, whose corner is the corner of the page. So the frame also
reports where in the element's box the click landed, as a fraction of it, and
`comments.anchor_x` / `anchor_y` store that. A fraction rather than pixels, so the
same spot survives a change of window width. Comments written before this are
`null` and still pin to the corner.

**Re-anchoring.** A `PUT` replaces the artifact body, so the stored `nth-of-type`
chain usually stops resolving the moment the agent updates the page. That is why
the quote is stored next to it. The quote also decides on the *happy* path: a
selector that still resolves is not proof it resolves to the same thing — insert
one paragraph and `body > p:nth-of-type(2)` points at different text — so the
element it finds only counts if it still contains the quote. Otherwise the frame
searches for the deepest element that does — over rendered text only, since
`textContent` includes the source of any `<script>`, and an artifact that builds
its own page contains the very words the reader quoted out of it. Pins say which happened: blue
resolved and still says the same thing, violet re-anchored on the quote, red
could not be placed at all and parks in the top-left corner rather than
disappearing. Nothing acknowledges an anchors message, so the pins are the receipt: the page
asks again while any of them is unplaced, and a frame that still says nothing
gets the red treatment. That covers both a hook older than the current protocol
and an artifact declining to answer about criticism of itself.

**A PIN covers the comments too.** A stored quote is up to 200 characters lifted
straight out of the page, so the comment endpoints take the same short-lived
signed token the content zone does — minted on the wrapper page once the PIN has
been entered, and passed as `?t=`. The edit token outranks it: whoever published
the artifact set the PIN, so `Authorization: Bearer` reads and deletes without
one.

**Changing the hook is a two-part change.** The script is spliced into the body at
write time, so a stored row keeps whatever version it was written with. Bumping
`AgentInjector::VERSION` therefore has to come with a backfill —
`Artifact#refresh_agent_hook!` over existing rows, the way
`db/migrate/*_refresh_agent_hook.rb` does. Skip it and old artifacts keep a hook
the overlay cannot talk to, and a Markdown artifact is served a `csp_hash` that
does not match its own inline script, which blocks the script outright.

### For the agent that wrote the artifact

This is the loop the product exists for: publish, get read, get told what is wrong,
fix it, `PUT` the same URL.

```bash
curl -sS "$BASE/api/v1/artifacts/$SLUG/comments"
curl -sS -X DELETE -H "Authorization: Bearer $TOKEN" "$BASE/api/v1/artifacts/$SLUG/comments/$ID"
```

Reading needs nothing; deleting needs the edit token. `skills/artifacto/SKILL.md`
documents both.

### Admin area

`/admin` is behind Devise now, not HTTP Basic. Users have one of two roles,
`user` (the default) and `admin`, and only `admin` gets past
`Admin::BaseController`. Everyone else is redirected to `/`.

There is no public signup and no password reset: publishing needs no account, so
both would be unauthenticated, unrate-limited endpoints buying nothing.
`/users/sign_in` is the only Devise route, linked as **sign in** in the landing
page's footer. Admins land on `/admin` after it, everyone else on `/account`.
`/admin/help` explains the area to whoever runs it.

- `bin/rails db:seed` creates `ADMIN_EMAIL`, or resets its password if the
  address already has an account, and makes it an admin. `bin/docker-entrypoint`
  runs it as part of `db:prepare` the first time the database is created.
- Later accounts come from **Add a user** on `/admin/users`, always as a plain
  user; promoting is a second click.
- `/admin` is a dashboard: artifact, user, engagement, moderation and storage counters,
  plus a 14-day bar of new artifacts.
- `/admin/users` lists every account with its artifact count, flips roles and sets
  **max expiration**, the longest lifetime that account's artifacts may have
  (`users.max_ttl_days`, 1–3650, empty for the usual 30). An admin cannot demote
  themselves, so the last one out cannot lock the door.
- `/admin/artifacts` shows cards with a small preview, or a table with
  `?view=table`. Previews are framed with `sandbox=""`, so no upload can run a
  script on the page abuse is handled from, and asked for with `?preview=1`, so
  they are not counted as views.

### API tokens

Optional. A signed-in user creates them on `/account` and sends one as
`Authorization: Bearer art_…` on `POST /api/v1/artifacts`; the artifact then belongs
to the account (`artifacts.user_id`) and the account's max expiration applies, on
that upload and on every later update or extension. Only a SHA-256 of the token is
stored, so it is shown once. An unknown or revoked token is a 401, never a silent
anonymous upload. Uploading from the landing page while signed in is attributed the
same way, through the session and its CSRF token.

An API token is not an edit token: changing an artifact still takes its own.

### Moderation

Comments are the first user text served from the app's own origin, and
`blocked_hashes` does not cover them — that list is about artifact bytes. What
holds the line instead:

- 20 comments per IP per hour (Rails' `rate_limit`, so Redis-backed and surviving deploys)
  and 500 per artifact.
- 2 000 characters, stored as text, rendered as text.
- `author_ip_hash` on every row, the same HMAC used for artifacts.
- A PIN-locked artifact needs its unlock token before comments can be read or written.
- `/admin/comments` lists the most recent 200 and deletes any of them.

**Comments and single-origin mode are a bad pair.** In single-origin mode your app
domain already serves attacker-supplied HTML; a commenting surface on the same
domain adds attacker-supplied *text* under your brand, with a form that invites it.
A content domain moves both off your brand, if that matters for your instance.

## Abuse

Upload is open to anyone with no key, so assume the service will be found.

**What the serving policy already makes impossible.** A credential-harvesting form
cannot submit (`form-action 'none'`, which covers `mailto:` too). `fetch` and
friends go nowhere (`connect-src 'none'`). No remote payload can be pulled in
(`default-src 'none'`). The viewer cannot be redirected or handed a file: the
sandbox allows neither top-level navigation, nor popups, nor downloads. The one
exit left is the frame navigating itself, which the sandbox attribute keeps
jailed — see above.

**What is left, and what answers it.**

| Remaining vector | Mitigation |
|---|---|
| Illegal or abusive images, embedded as base64 | Report button → `/admin` → block, which adds the file hash *and* every embedded image hash to `blocked_hashes`. Re-uploading the same bytes then fails with 451, in any wrapper |
| Text-only scams, hate, doxxing | Report and manual review. No automated classifier yet |
| Abusive comments | Rate limited per IP, capped per artifact, deleted from `/admin/comments`. See **Comments** above |
| Anything at all | 14-day TTL bounds exposure; `noindex` keeps it out of search |

`blocked_hashes` is exact SHA-256, so a single flipped byte evades it. Perceptual
hashing (PhotoDNA/NCMEC for images) is the upgrade path, and is the only real
answer for CSAM. Note that Cloudflare's CSAM scanner cannot help here: our images
are inlined as `data:` URIs, not separate requests, so nothing sees them but us.

If abuse outgrows manual review, the two levers, in order of effect: require an API
key on upload (`REQUIRE_API_KEY` is reserved for it), and classify text and images
at upload in a background job.

**Uploader identity.** `creator_ip_hash` is an HMAC used for banning. The raw IP is
stored separately, encrypted with Active Record Encryption, and scrubbed 30 days
after upload (`Artifact::IP_RETENTION`) so a lawful request about a specific
artifact can be answered. Say so in your privacy policy.

**Before going public**: `/terms` carries the acceptable-use rules, the privacy
notice and the takedown process, linked from the landing page and every
artifact's Report menu. Set `ABUSE_EMAIL` if you want it to name an inbox — the
page leaves the contact out otherwise — and edit it if your instance promises a
response time. A
server in Germany puts you under the EU DSA, which requires a notice-and-action
mechanism and a point of contact. Hetzner suspends machines on abuse complaints
faster than you will read the mail, so response time is an operational requirement.

## Backups

There are none, deliberately. Artifacts live at most 30 days and the agent that
produced one can produce it again.

That stops being true once accounts matter to you: a raised max expiration keeps an
artifact for up to ten years, and accounts and API tokens cannot be produced again.
Object storage is where the Postgres dumps would go:
<https://secure.backblaze.com/b2_buckets.htm>.

## Not built yet

- A list of your own artifacts on `/account`, and editing them without the edit
  token. Until then that token is shown exactly once and cannot be recovered: lose
  it and the link is permanent and unchangeable until it expires.
- Owner controls on the wrapper page. Extending expiry and deleting are API-only,
  so anyone holding the edit token has to reach for `curl`.
- Threaded replies. Comments sharing an anchor render as one thread; there is no
  parent/child relationship behind that.
- Version history and rollback.

## More from the author

- [prunto](https://github.com/igorkasyanchuk/prunto): self-hosted image host so AI agents can put screenshots in PRs.
- [specdrop](https://github.com/igorkasyanchuk/specdrop): task specs for AI agents: write a Notion-like spec, share a link, get results back.
- All projects: [igorkasyanchuk.com](https://www.igorkasyanchuk.com/)
