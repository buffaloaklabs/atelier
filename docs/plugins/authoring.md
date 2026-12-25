<!-- SPDX-License-Identifier: Apache-2.0 -->

# Writing, testing and sharing a catalog plugin

This guide takes you from an empty folder to a plugin other people can install in Drawing Room. It covers both kinds of plugin, how to test one without touching the network, how to share it, and what happens when you publish a new version. Every name in it is made up: hosts end in `example.com` and the makers do not exist.

The other documents in this folder are references:

- `manifest.md`: every key of `plugin.json`, the field mappings, the paths, pagination, pages and the host's ceilings.
- `format.md`: the standard catalog format, version 1, which every plugin's records end up in.
- `protocol.md`: the protocol a tier-2 program speaks, version 1.
- `samples/example-feed/`: a complete tier-1 plugin with a test case.

## What a plugin is

A plugin translates one source's catalog into Drawing Room's standard catalog format and says what the source's terms allow. Drawing Room owns everything after the translation: it stores the products, judges their style, suggests them for the owner's rooms and enforces the terms.

There are two kinds:

- **Tier 1, a manifest.** A folder with a `plugin.json` that says where the feed is, how to read it and how its fields map to catalog fields. Drawing Room fetches and translates. Nothing in the folder runs. Use tier 1 whenever you can: it handles CSV, TSV, JSON and XML feeds, pagination, POST requests with a JSON body (GraphQL included), and product pages read for their JSON-LD.
- **Tier 2, a program.** A folder with a `plugin.json` and a program that Drawing Room runs in a macOS sandbox with no network of its own. The program asks Drawing Room to fetch for it and sends back products. Use it only when a source needs logic a manifest cannot express, such as a signed request or a cursor the client must compute.

A plugin is a separate work under the license you choose. It talks to Drawing Room only through the documented manifest, format and protocol.

## Tier 1, from an empty folder

### 1. Make the folder and the manifest

```sh
mkdir example-lamps
cd example-lamps
```

Write `plugin.json`. This one reads a CSV feed with an `id`, a `title`, a `link`, a `price` such as `129.00 USD` and a width in inches:

```json
{
  "manifestVersion": 1,
  "id": "example-lamps",
  "name": "Example Lamps",
  "version": "1.0.0",
  "license": "MIT",
  "tier": 1,
  "terms": {
    "termsVersion": "2026-12-01",
    "mayStoreProducts": true,
    "mayKeepPhotos": false,
    "mayKeepModels": false,
    "mayShowInApp": true,
    "refreshDays": 7,
    "removalDeadlineDays": 2,
    "automatedAccess": "feed",
    "attribution": "Products from Example Lamps"
  },
  "network": {
    "hosts": ["feeds.example.com"],
    "maxRecords": 5000
  },
  "feed": {
    "url": "https://feeds.example.com/lamps.csv",
    "format": "csv",
    "defaultUnit": "in",
    "fields": {
      "itemID": "id",
      "name": "title",
      "pageURL": "link",
      "category": "type",
      "offers.amount": { "column": "price", "pattern": "^([0-9.]+) [A-Z]{3}$", "group": 1 },
      "offers.currency": { "column": "price", "pattern": "([A-Z]{3})$", "group": 1 },
      "dimensions.width": "width"
    }
  }
}
```

The keys that matter most:

- `id` is the plugin's permanent name: 1 to 40 lowercase letters, digits and hyphens. It names the folder the plugin's catalog files go in and the Keychain items its secrets live in. Pick it once and never change it; an update with a different `id` is refused.
- `terms` is what the source's terms allow. Read the source's own terms and state them honestly; "The terms block" below says what Drawing Room does with each field.
- `network.hosts` lists every host the plugin may reach. The feed's address and every photo address must be on one of them.
- `feed.fields` maps catalog fields to columns. `itemID`, `name` and `pageURL` are required.

`itemID` must be unique in the feed and the same from run to run. A feed that covers several merchants, such as an affiliate network's, may repeat a product `id` from one merchant to the next. Join the column that names the merchant's catalog with the `id`:

```json
"itemID": { "columns": ["adId", "id"], "join": ":" }
```

A row's item ID is then `9001:GQ-1`, and a row missing either part is skipped. Do not use the page address instead: it changes with a redesign or a tracking parameter. `manifest.md` has the rules for `join`.

A mapping names one of four sources: a `column` (a bare string is short for one), several `columns`, a `constant`, or a `template`. A feed that gives only part of a page address, such as a Shopify store's `/products.json`, which gives each product's `handle`, builds the address with a template:

```json
"pageURL": { "template": "https://shop.example.com/products/{handle}" }
```

Each `{…}` is filled with that column's or path's one value, percent-encoded, and a product whose `handle` is missing is skipped. A template is allowed on `pageURL`, `affiliateURL` and `photos`, and must start with `https://` and the host. `manifest.md` has the rules and a whole Shopify example.

### 2. Add a test case

A test case is a saved copy of the feed and, once you trust it, the products it should make:

```sh
mkdir -p tests/basic
```

Write `tests/basic/feed.csv` with a few rows, including the awkward ones a real feed has: a missing size, a price in another currency, a quoted comma.

```csv
id,title,link,type,price,width
L-1,Example Arc Floor Lamp,https://shop.example.com/p/L-1,Lighting > Floor Lamps,349.00 USD,40
L-2,"Example Lamp, Small",https://shop.example.com/p/L-2,Lighting > Table Lamps,89.00 USD,
L-3,Example Wall Lamp,https://shop.example.com/p/L-3,Lighting > Wall Lamps,79.00 EUR,6
```

Keep test data made up, or use data you have the right to publish.

### 3. Check it

```sh
atelier plugins check .
```

`plugins check` makes no request. It validates the manifest against the host's rules (the ids, hosts, limits, URL slots, mappings and patterns), translates each case in `tests/`, reports the columns it read and did not read and the rows it skipped and why, and, when a case has an `expected.jsonl`, names the first line that differs. Exit 0 is clean, 1 is a finding or a difference, 2 is a usage error. `--json` prints the report as JSON.

Fix every error it reports. A warning does not block installing, but read it.

### 4. Record what the plugin makes, and read it

```sh
atelier plugins check . --write-expected
```

This writes `tests/basic/expected.jsonl` from what the translator makes now, one product a line in the catalog format. Read every line before you trust it: check that sizes have units, that prices are read, that the row with euros has its offer stored but would not be read as the price, and that nothing is guessed. From now on, `atelier plugins check .` compares against it and fails when the plugin's output changes, which is what you want before you share a new version.

### 5. Try it for real, if you may

`atelier plugins install .` installs the folder as a person would (see "Installing" below), and `atelier plugins run example-lamps` fetches the feed once and writes a catalog file. Only run it against a source whose terms allow you to.

## Testing

A plugin's tests live in `tests/<case>/`, one folder a case. For tier 1 a case holds one input:

| File | What it is |
|---|---|
| `feed.csv`, `feed.tsv` | A CSV or TSV feed. |
| `feed.json`, `feed.xml` | A JSON or XML feed, read at the manifest's `rowPath`. For a pages plugin, `feed.xml` is a sitemap. |
| `page.html` | A saved product page, read for its JSON-LD as the crawler reads one. |
| `expected.jsonl` | Optional: the products the case should make, as `--write-expected` writes them. |

A case is translated as one page of the feed: pagination, a POST and a crawl are not run offline, so add a case for one page of each kind you read. `--fixtures <dir>` reads the cases from another folder, so you can keep large or private samples out of the plugin you share.

For tier 2 a case holds the responses the program's requests get; see "Tier 2" below.

Good cases are small and awkward. Ten rows that each break one thing teach you more than ten thousand ordinary ones: a row with no size, a size with no unit, a price in another currency, an unmapped category, a page link on another host, a photo on an undeclared host, a duplicate `itemID`, and for JSON or XML a record with a missing branch.

### A source that allows no automated access

Some sources allow no feed and no crawl, only a person browsing. A plugin can still carry their terms and read the pages its user sends to Drawing Room from Safari: set `"automatedAccess": "none"` and `"pages": { "from": "user", "extract": "jsonld", "maxPages": 1 }`, give `feed.url` as the site's address and `format` as `json`, and map any extra fields from the page's JSON-LD product (`"evidence.material": "material"`). Drawing Room fetches nothing, not even photos: each page is read from what was captured and added to the plugin's catalog, and its products are judged from their text. Only `feed.url`'s host is claimed; the page's address is kept without its query or fragment, or the JSON-LD product's own `url` in that form when it is `https` on the page's host. Test it with a saved page, `tests/<case>/page.html`, which `plugins check` reads exactly as a sent page is read. `Fixtures/plugins/example-user-pages/` in the Drawing Room repository is a complete example. Only one installed plugin may read a given host; if two do, the pages go to neither.

## Tier 2, a program

Start from `Fixtures/plugins/example-sh-api/` in the Drawing Room repository, a complete made-up `/bin/sh` program with its recorded tests.

### The manifest

```json
{
  "manifestVersion": 1,
  "id": "example-api",
  "name": "Example API",
  "version": "0.1.0",
  "license": "MIT",
  "tier": 2,
  "terms": { "termsVersion": "2026-12-01", "mayStoreProducts": true, "mayKeepPhotos": false,
             "mayKeepModels": false, "mayShowInApp": true, "refreshDays": 7, "automatedAccess": "feed" },
  "network": { "hosts": ["api.example.com"], "maxRecords": 5000 },
  "settings": [{ "key": "apiKey", "label": "API key", "secret": true, "required": true }],
  "program": { "executable": "bin/plugin", "interpreter": "/bin/sh",
               "feeds": ["https://api.example.com/v1/items"] }
}
```

A tier-2 manifest has a `program` and no `feed`. `interpreter` is for a script, and its real location must be in `/bin`, `/usr/bin` or a Homebrew keg; leave it out for a compiled program, which must be a Mach-O file signed at least ad hoc (`codesign --sign - bin/plugin`). `feeds` names the source's published feed or API: under `"automatedAccess": "feed"` the program may fetch only those addresses (with any query), `robots.txt`, and the addresses their answers give, and without one it does not run. `manifest.md` has the details and `protocol.md` the messages.

### What the program does

The program reads one JSON object a line on standard input and writes one a line on standard output. It answers Drawing Room's `hello`, then, for a `read`, asks Drawing Room to fetch each page it needs (`fetch`), reads each `response`, sends a `product` for each record and ends with `done`. It never sees a secret: it writes `{apiKey}` where the key belongs in a request, and Drawing Room fills it in after the request leaves the program. It has no network, no home folder, and can write only a scratch folder.

Drawing Room checks each host's `robots.txt` before it fetches a page for the program, and refuses a disallowed one with a `fetchError` of kind `refused`; you need not read `robots.txt` yourself, though you may, and Drawing Room then reads the same answer. Record a `robots.txt` in your test cases (a 404 allows everything) for each host your program fetches pages from other than its feed addresses: a check with none recorded cannot read it and refuses every page of that host.

A catalog too large for one run (an hour, 10,000 fetches, 2 GB of answers) can be read over several runs. Send `{"type":"state","cursor":"..."}` after the records it covers, at most 4,096 bytes of your own text, such as the next page or the last item read; end a run that left some of the catalog unread with `done` and `complete: false`. The next run's `read` carries `"state": {"cursor": "..."}` and resumes there; the run that reaches the end sends `complete: true`, and Drawing Room writes the products of every run of the pass and drops the rest. The cursor is forgotten when the pass ends and when the plugin is updated or removed, so a `read` whose `state` is `null` starts from the beginning.

### Testing a program

A case for a program is `tests/<case>/responses.jsonl`, the responses its requests get, one a line, answered in order for each address:

```json
{"url": "https://api.example.com/v1/items?page=1", "status": 200, "headers": {}, "body": "..."}
{"url": "https://api.example.com/v1/items?page=2", "error": "timedOut"}
```

and optionally `settings.json` (the non-secret values, `{"storeID": "123"}`), `state.json` and `expected.jsonl`. `state.json` is `{"cursor": "..."}`, a cursor your program sent in an earlier run: the case's `read` carries it as `state`, as a real run's does partway through a pass, so you can test that your program resumes there. A case without it starts from the beginning, with `state` `null`. Each case is one run and must end complete, so a resuming case records the responses from its cursor to the end of the catalog. Then:

```sh
atelier plugins check . --trust
```

runs the program in the sandbox over the recorded responses, asks it to `check` and to `read` once per case, makes no request, and compares its products with `expected.jsonl`. A secret setting is given a fixed made-up value, redacted like a real one. Without `--trust`, Drawing Room asks before it runs anything, and nothing runs before the answer. `--write-expected` also writes `exchange.jsonl`, the conversation, which you can read to see exactly what your program said and heard.

The sandbox is macOS's, so a program is checked and run on a Mac. If the sandbox is not available, Drawing Room refuses to install, check or run a program plugin.

## The terms block and what the host enforces

The terms are data, stated by you and accepted by the person who installs the plugin. Drawing Room enforces them; it does not verify them, and the install screen says so. State the source's real terms, and when the source changes them, change `termsVersion`.

| Field | What Drawing Room does |
|---|---|
| `termsVersion` | Records it when the plugin is accepted, stamps it on every product, and writes it into every catalog file's header. A new version always asks the owner again on update. |
| `mayStoreProducts` | When false, a run refuses and the source is never indexed. An update that turns it off deletes what was stored. |
| `mayKeepPhotos` | When false, a photo is deleted once it is judged. An update that turns it off deletes the photos already kept. |
| `mayKeepModels` | Recorded; Drawing Room keeps no model from a catalog in this version. |
| `mayShowInApp` | When false, the studio, `atelier suggestions plan` and `atelier edit` hide the products; `atelier suggestions for` still lists them. |
| `refreshDays` | A product is expired this many days after it was fetched: hidden by default, shown only marked as expired with its price as last seen, never as current. When an update or the owner's tightening shortens it, the products already stored expire by the shorter limit at once. |
| `removalDeadlineDays` | An expired product is deleted after a grace of a week, or this many days when fewer. A product the source dropped goes at the next complete run. |
| `automatedAccess` | `none`: nothing may fetch the source, so a feed, crawl or program plugin is refused, and only a plugin that reads the pages its user sends (above, "A source that allows no automated access") may say it; its photos are not fetched either. `feed`: the source's published feed or API only; a program reaches only its `program.feeds`, `robots.txt` and the addresses their answers give. `allowed`: a crawl of product pages, within `robots.txt` and the limits, a program's fetches included. |
| `attribution` | Shown under each of the source's products in Suggest… and in the footer. |

The owner may tighten any of these (`atelier plugins tighten`): stop keeping products, photos or models, hide the products, shorten the refresh or removal days, or forbid automated access. A tightening is kept across updates, applies to the data already stored as soon as it is made, and terms only ever become stricter than yours.

Beyond the terms, the host enforces the network rules on every request, a feed's or a program's: `https` only, port 443, only declared hosts, no IP address in any notation, redirects only to declared hosts and at most five, a pace of at most `requestsPerSecond`, and the byte, time and record limits in `manifest.md`. A tier-2 program's requests go through the same gate.

## Sharing

A plugin is shared as a folder or as an `https` git repository. There is no registry and no zip install.

**What to put in it:** `plugin.json` at the top, `README.md` saying what source it reads and what that source's terms are, a license file matching the manifest's `license`, and `tests/`. A plugin holds at most 500 files and 20 MiB, plain files and folders only: a symbolic link or a special file is refused. Leave out anything private, such as a real API key, a feed you saved with your own account, or a customer's data.

**As a folder:** send it. The person installs it with

```sh
atelier plugins install path/to/example-lamps
```

**As a git repository:** publish it with `plugin.json` at the repository's root, and the person installs it with

```sh
atelier plugins install https://git.example.com/you/example-lamps.git
```

The address must be `https`, with no user name, port, query or fragment. Drawing Room clones only the default branch's latest commit, does not fetch submodules, removes the `.git` folder and records the commit it installed.

**Installing:** Drawing Room copies the plugin into a read-only folder it owns, checks the manifest, and shows its name, version, license, where it came from, the hosts it may reach, its terms in words, its settings and secrets, the hash of its files and any findings. For a program it also shows the interpreter, the sandbox, what the program may read beyond its folder and its limits. Nothing is installed until the person answers yes. A required setting is set afterward with `atelier plugins set <id> <key>`; a secret is read from standard input and kept in the Keychain.

From then on Drawing Room runs only its own copy, and only while the copy's hash equals the one the person accepted.

## Updates and re-acceptance

When you publish a new version, the person who installed the plugin runs

```sh
atelier plugins update example-lamps
```

or presses Update… on the plugin in Drawing Room's Settings > Catalogs, which shows the same summary and asks the same question (a program plugin is updated from the command line for now).

Drawing Room reads the plugin again from where it was installed: the same folder, or the same git address, checked out again at its newest commit. `--from <folder or https address>` reads it from somewhere else. The new copy is checked as an install is, and Drawing Room shows what changed, old beside new:

- the version, and each manifest field that differs;
- hosts added and removed;
- settings added, removed, or turned secret or plain;
- the terms in words with their versions;
- the tier and the program;
- the hash of the files.

When your new terms would delete fetched data, the summary says how much before the question: the stored products, photos and style judgments that go. Any change to the files asks the person again, and the summary names why: the hosts, the terms version, the terms, the tier, the program, the data the terms delete, or simply the files. `--yes` answers for a script, but never for an update that adds a host, changes the tier or changes the program: those need the person's own yes, or `--accept-new-reach`. An update that changes nothing says so. Until the person says yes, the installed version keeps running, and a run and an update never overlap.

What an accepted update keeps:

- **Settings and secrets** whose key the new version still declares the same way. A setting you removed loses its saved value, and a removed secret is deleted from the Keychain. A setting you turn from plain to secret, or the reverse, loses its value and must be set again, so avoid it.
- **The owner's tightenings.**
- **The products already fetched.** Where your new terms are stricter, they apply to the stored data at once: turning off `mayStoreProducts` deletes the stored products, turning off `mayKeepPhotos` deletes the photos kept, a shorter `refreshDays` moves the stored products' expiry earlier, to their fetch time plus the new days, and a shorter `removalDeadlineDays` deletes expired products past the new grace. Looser terms apply from the next run: a longer `refreshDays` never extends a product already stored.

So, when you publish a version:

- Change `version` every time.
- Change `termsVersion` whenever the source's terms change, even if no field you state changes. It is how the person learns there is a new agreement to read.
- Add hosts only when you need them; each is something the person must accept.
- Keep `id` and setting keys stable.
- Run `atelier plugins check` with your recorded cases first.

The person can always remove the plugin with `atelier plugins remove <id>`, which deletes its products, photos, catalog files, secrets and settings. Pieces they already imported from its suggestions keep their data.

## License

This guide is under the Apache License 2.0 (`LICENSE`), as the rest of `docs/plugins/` is (decision 929). The example manifests and test rows in it may also be used under the MIT License (`LICENSE-MIT`), at your option.
