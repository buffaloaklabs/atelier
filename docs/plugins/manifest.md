<!-- SPDX-License-Identifier: Apache-2.0 -->

# The plugin manifest, tier 1 and tier 2

A tier-1 catalog plugin is a folder with a `plugin.json` and, if it likes, tests. Drawing Room fetches the plugin's feed, translates it into the standard catalog format and enforces the terms the plugin states. Nothing in the folder is executed. A plugin that needs logic can instead be a program (tier 2, below). This page is the author's reference; `authoring.md` is the guide from an empty folder to a shared plugin, `samples/example-feed/` is a complete example, and `schemas/PluginManifest.schema.json` is the manifest's JSON Schema.

Every example uses made-up names: hosts on `example.com`, makers that do not exist.

## The file

`plugin.json` is JSON, at most 256 KiB. An unknown key at any level is refused, with its path. A `manifestVersion` newer than the one Drawing Room reads (1) is refused.

| Key | Meaning |
|---|---|
| `manifestVersion` | `1`. |
| `id` | The plugin's source name: 1 to 40 of `a-z`, `0-9` and hyphen. It is also the folder the plugin's catalog files go in. `made-up` and the id of an installed plugin are refused. |
| `name`, `version` | For people. |
| `license` | The plugin's own license, an SPDX expression, at most 64 characters. A plugin is a separate work under its author's license. |
| `tier` | `1` for a feed Drawing Room fetches, `2` for a program it runs in a sandbox (below). |
| `terms` | What the source's terms allow; see below. |
| `network` | The hosts the plugin may reach and its limits. |
| `settings` | Values the owner supplies once. Optional. |
| `feed` | What to fetch and how to read it. Required for tier 1; absent for tier 2. |
| `program` | The program a tier-2 plugin runs; see Tier 2. |

### `terms`

Drawing Room writes these into each catalog file's header and enforces them. The owner may tighten them and never loosen them (`atelier plugins tighten`).

| Key | Meaning |
|---|---|
| `termsVersion` | The version of the terms, any non-empty text. A changed version is a changed agreement. |
| `mayStoreProducts` | Whether products may be kept between passes. If false, the source is never indexed. |
| `mayKeepPhotos` | Whether a judged photo may be kept; if false it is deleted once judged. |
| `mayKeepModels` | Whether a model may be kept. |
| `mayShowInApp` | Whether the studio may show the products. |
| `refreshDays` | Days a pass stays fresh; a product past it is hidden and then deleted. Omit for no limit. |
| `removalDeadlineDays` | Days within which a product the source dropped must be gone. Omit for no deadline. Drawing Room also keeps a product that passed `refreshDays` for up to a week, or this many days when fewer, so its owner can still see it marked as expired. |
| `automatedAccess` | `none` (only pages the owner sends; a feed plugin may not use it), `feed` (the source's published feed) or `allowed` (a crawl within limits). |
| `attribution` | Words the source requires near its products. Suggest… shows them under each of the source's products and in its footer. |

### `network`

| Key | Meaning |
|---|---|
| `hosts` | Required. Each a lowercase DNS name with at least one dot: no wildcard, no port, no IP address in any notation, no `localhost`, `.local`, `.internal` or `.home.arpa`. The feed's URL and every photo address must be on one. |
| `requestsPerSecond` | At most 10. Default 1. |
| `maxBytes` | At most 1,000,000,000. Default 200,000,000. The largest response. |
| `maxRecords` | At most 1,000,000. Default 50,000. A feed with more is read to this many and the snapshot is written incomplete. |
| `timeoutSeconds` | At most 30. Default 30. Waiting for the pace's turn does not count. |
| `maxDocumentBytes` | At most 67,108,864 (64 MiB), and never above `maxBytes`. The largest JSON or XML response parsed; default the ceiling. |

No manifest can raise these ceilings. A fetch follows at most 5 redirects, each to a declared host over `https`.

### `settings`

```json
"settings": [{ "key": "feedToken", "label": "Feed token", "secret": true, "required": true }]
```

`key` is a letter then up to 31 letters or digits, unique in the plugin. A value fills a `{key}` slot in the feed's URL, its headers or a POST's body, and nowhere else; a program's settings are described under Tier 2. A secret is kept in the macOS Keychain as `plugin.<id>.<key>` and is never shown, logged, written to a file or stored in a URL; a secret is at least 6 characters. Set one with `atelier plugins set <id> <key>` (it reads one line from standard input). A non-secret value is `atelier plugins set <id> <key> --value <text>`. A required setting with no value stops a run and names the key.

### `feed`

| Key | Meaning |
|---|---|
| `url` | An `https` address on a declared host, with no user name or password. A `{key}` slot may fill the path or query, never the scheme, host or port. |
| `format` | `csv`, `tsv`, `json` or `xml`. |
| `rowPath` | A JSON or XML feed's path to its records; see Paths. A sitemap's defaults to `urlset.url`. Not for CSV or TSV. |
| `method`, `body` | `GET` (the default) or `POST`, with a JSON `body`; see Requests with a body. |
| `errorPath` | A path in a response that, when it reads something, makes the response an error; see Requests with a body. |
| `pagination` | How to reach the next page; see Pagination. |
| `pages` | Read product pages for their JSON-LD; see Pages. |
| `delimiter` | One character, in place of a comma or a tab (CSV and TSV only). |
| `defaultUnit` | `in`, `cm`, `mm`, `ft` or `m`: the unit a bare number takes in a size. |
| `headers` | Request headers, a value may hold a `{key}` slot. `Host`, `Content-Length` and the like are the host's. |
| `fields` | Catalog field name to where its value comes from: a column of a CSV or TSV feed, a path from the record of a JSON or XML one. |

## Field mappings

A mapping is a column name (a string), or an object:

```json
"photos": { "columns": ["image_link", "additional_image_link"], "split": "," },
"offers.amount": { "column": "price", "pattern": "^([0-9.]+) [A-Z]{3}$", "group": 1 },
"dimensions.height": { "column": "h", "unit": "cm" }
```

An object names exactly one of `column`, `columns`, `constant` or `template`, and may add:

- `split`: cut each cell at this text and trim the pieces (`photos` only).
- `join`: for `itemID` only, with `columns` naming two or more columns or paths, build one value from all of them, in order, with this text between: 1 to 4 characters, no whitespace. Each part must read exactly one non-empty value, trimmed. When any part is missing or empty the record has no item ID and is skipped, as with an unmapped one; nothing is joined from the parts that are there. A part that reads several values (a JSON array, a repeated XML element) also skips the record, with a problem naming the path: the host never picks one. A `pattern` applies to the joined value.
- `pattern` and `group`: one regular expression applied to the cell, taking the capture group `group` (the first group, or the whole match when the pattern has none). The author anchors it. It is at most 200 characters, is applied to at most 1,000 characters of the cell (a longer cell leaves the field out), and may not use a backreference, a lookahead or lookbehind, or a group that holds a quantifier or an alternative and is itself repeated (`^(a+)+$`, `(a|aa)*`): those can make a matcher run without end.
- `unit`: for a dimension, in place of `defaultUnit`.

`columns` without `join` is for `photos` alone, and reads every value of each column.

### Templates

A `template` builds an address from fixed text and placeholders, for a feed that gives part of an address but not all of it:

```json
"pageURL": { "template": "https://shop.example.com/products/{handle}" }
```

- A placeholder is `{<path>}`, where `<path>` is a column name or a path, as `column` takes (`{handle}`, `{vendor.slug}`, `{variants[0].sku}`). `{{` and `}}` write a literal `{` and `}`.
- Each placeholder must read exactly one non-empty value, trimmed, as each part of a `join` must. When any placeholder is missing or empty the field is left out for that record; when one reads several values (a JSON array, a repeated XML element) the field is left out too, with a problem naming the path. A record left without a `pageURL` is skipped; a `photos` or `affiliateURL` template that fills nothing leaves that field out and keeps the record.
- Each value is percent-encoded as one segment of a URL path: every character but letters, digits, `-`, `.`, `_` and `~` is encoded, so a value can never add a `/`, `?`, `#` or `@` of its own (`chair/2` becomes `chair%2F2`, a space `%20`). A value of `.` or `..` fills nothing. Write a template for a value that is part of an address, not one that is a whole address: a column that already holds an address is mapped with `column`.
- `pattern` and `group` apply to the filled value, as to a joined one; `split` applies only to `photos`, as always.
- A template is allowed on `pageURL`, `affiliateURL` and `photos` alone. It is at most 500 characters with 1 to 8 placeholders, its braces must be balanced, and it must start with `https://`, a host by name (no IP address, port or user name) and `/` before its first placeholder, so no value read from the feed can choose the scheme or the host.
- The address it builds is checked as any other: `pageURL` and `affiliateURL` must be public `https` addresses with no credentials or IP address, and each photo must be on a declared host.

A Shopify store's public `/products.json` is one such feed. Each product has an `id`, a `title`, a `handle`, `body_html`, a `vendor`, a `product_type`, `variants[]` with a `price` and a `sku`, and `images[]` with a `src`, but no page address; the page is `/products/<handle>` on the store's host. Read it a page at a time until a page has no products:

```json
"feed": {
  "url": "https://shop.example.com/products.json?limit=250",
  "format": "json",
  "rowPath": "products",
  "pagination": { "type": "page", "param": "page", "maxPages": 40 },
  "fields": {
    "itemID": "id",
    "name": "title",
    "pageURL": { "template": "https://shop.example.com/products/{handle}" },
    "maker": "vendor",
    "category": "product_type",
    "description": "body_html",
    "identifiers.sku": "variants[0].sku",
    "offers.amount": "variants[0].price",
    "offers.currency": { "constant": "USD" },
    "photos": "images[*].src"
  }
}
```

The host asks for `products.json?limit=250&page=1`, then `page=2`, and so on, and the first page with no product ends the feed (`complete`). Add `"size": 250` to the pagination to stop at the first page shorter than 250 instead, which saves the last request. The price is the first variant's and the currency a `constant`, since the feed names none; check that the store sells in US dollars. Declare the store's host and the host its photos are served from in `network.hosts`, and set `network.maxRecords`. `Fixtures/plugins/example-shopify-json/` in the repository is this plugin over a made-up store.

Use `join` when the source's own ID is unique only within part of the feed, such as a network's feed of several merchants whose product IDs may repeat from one merchant to the next. Join the field that names the merchant's catalog with the product's ID:

```json
"itemID": { "columns": ["adId", "id"], "join": ":" }
```

A product with `adId` `9001` and `id` `GQ-1` has the item ID `9001:GQ-1`. Prefer this to `pageURL` as an identity: a page address changes with a redesign or a tracking parameter, and a changed item ID reads as a new product. Changing how a plugin builds `itemID` changes every item ID it writes, so the next run replaces the source's products and the next index judges each one again.

A column is found by name, trimmed and in any case. A cell that is empty leaves the field out; nothing is guessed.

The fields a mapping may fill:

| Field | Notes |
|---|---|
| `itemID`, `name`, `pageURL` | Required (a pages plugin needs `pageURL` alone). A row without one is skipped. `itemID` may join several columns (`join`, above), and `pageURL` may be built by a `template` (Templates, above). `pageURL` must be a public `https` address with no IP address or credentials; it may be on any host, since it is a link and is never fetched. |
| `affiliateURL` | An address the owner may open in place of `pageURL`, such as a network's tracking link. `pageURL` stays the product's identity link; this one is optional, public `https` with no fragment, no credentials and no IP address (the rules of `pageURL`), may be on any host (nothing fetches it), and one that is refused is dropped with the record kept. `atelier suggestions for` prints it. |
| `maker`, `category`, `description` | Text as written. `category` is the path (`Furniture > Living Room > Sofas`). |
| `identifiers.gtin`, `.mpn`, `.asin`, `.sku` | An identifier; `mpn` is read with the `maker`. |
| `dimensions.width`, `.depth`, `.height` | A size with its unit (`86 in`, `213 cm`). A bare number takes the unit; with no unit to give it, it is dropped. |
| `offers.amount`, `offers.currency` | Both, or neither. The amount is a plain decimal and the currency three capital letters. Only US dollars are read as the price. |
| `photos` | Addresses, each on a declared host. One that is not is dropped and the record kept. |
| `evidence.<key>` | The source's own style, material or color, verbatim (`evidence.material`). |
| `deleted` | A value of `true`, `1` or `yes` (any case) makes the record a delete of its `itemID`, wherever on the feed the item was listed: it is left out of a complete snapshot and removed from the merged one of an incomplete run. A delete needs only an `itemID`, a feed of nothing but deletes is valid, and more deletes than `network.maxRecords` leave the run incomplete. Not with `pages`. |

A duplicate `itemID` keeps the first. A row with the wrong number of fields is skipped. `source` is always the manifest's `id`, and each offer is stamped with the fetch time; the plugin supplies neither.

## Paths

A JSON or XML feed's `rowPath` and each mapping's `column`, `columns` or `template` placeholder are paths in one small language, no scripting: dotted names (`data.items`), an index (`images[0]`), every element (`images[*]`) and, last in an XML path, an attribute (`price.@currency`, `product.@id`). A path is at most 200 characters and 12 steps. A name on an array applies to each element, and `[*]` or `[0]` on a value that is not an array reads the value, so an XML element that appears once reads as one that repeats. `rowPath` reads the records; each other path starts at a record. An XML document must be UTF-8 or ASCII (a UTF-16 or UTF-32 document, or one that declares another `encoding`, is refused) and is read as objects: an element's children and `@attributes` are its fields, its text is its value (`#text` beside children or attributes), and a prefix is part of a name (`g:price`). A document with a `<!DOCTYPE`, an entity or any other declaration is refused (the parse stops at the first one), and nothing external is ever read. A JSON or XML response is parsed only up to 64 MB (`network.maxDocumentBytes` may set it lower, never higher), apart from `maxBytes`; a larger one is an error on the first page and ends a later page's run incomplete. An XML feed whose last page has no record elements, but still the parent element, is the end of the feed. A `rowPath` that reaches nothing at all is a problem, not the last page.

## Requests with a body

`"method": "POST"` sends `body`, a JSON object, with `Content-Type: application/json` unless `headers` sets it; at most 64 KiB. A `{key}` slot in a string of the body, or in the URL or a header, is filled from a setting you declared; a brace that is not a declared key stays as written, so a GraphQL query's own braces are safe, and an object's keys are never slots. The body is built as data and serialized, so a value cannot close a string or add a field. A secret reaches the body only where you wrote its slot, and is redacted from every message, including as JSON writes it. A setting named like a selection (`{id}` in a query beside a setting called `id`) would fill it: the check warns, so write the selection with spaces, `{ id }`, or rename the setting. A next address on another host is never sent a POST body. A POST that is redirected is refused, never replayed. `errorPath` (`"errors"` for GraphQL) names a place in the response: when it reads a non-empty value the response is an error, so a `200` that carries GraphQL errors fails the run (first page) or ends it incomplete (a later page), and is never read as an empty page. A pace as a GraphQL source asks, 500 calls in 5 minutes, is `requestsPerSecond: 1.6`.

## Pagination

```json
"pagination": { "type": "offset", "maxPages": 200, "param": "variables.offset", "in": "body",
                "sizeParam": "variables.limit", "size": 1000, "totalPath": "data.total" }
```

`maxPages` is required (at most 1,000) and so is `network.maxRecords`. The kinds:

| `type` | Reads the next page from | Keys |
|---|---|---|
| `link-header` | the response's `Link` header, `rel="next"` | none |
| `next-url-path` | a path in the body | `path` |
| `offset` | the offset reached so far, written at `param` | `param`; `size` (the advance and the last page's sign; with `sizeParam` it is sent too), `totalPath` (stops when the offset reaches it) |
| `page` | the next page number, written at `param` | `param`; `start` (default 1), `size`, `sizeParam` |
| `token` | a path in the body, written at `param` | `param`, `tokenPath` |

`in` says where `param` and `sizeParam` point: `url` (the default, a query parameter) or `body` (dotted names into a POST's JSON, `variables.offset`; a number for an offset or page, text for a token). A feed ends by its own sign: no next link or token, an empty page, a page shorter than `size` (when there is no `totalPath`), or the offset reaching `totalPath`; with a `totalPath` the offset advances by the records read and a total that is not a whole number leaves the run incomplete. A next address passes the same gate as the first (https, a declared host), is never read twice, and a secret header is not sent to another host. The snapshot is `complete` only when the feed ended by its own sign. A `maxPages` or `maxRecords` cut, a page that fails after the first, a repeated address or token, a response with `errors`, or a run past an hour ends the run with what was read, `complete: false`, which drops nothing.

## Pages

```json
"feed": { "url": "https://shop.example.com/sitemap.xml", "format": "xml",
          "pages": { "from": "sitemap", "extract": "jsonld", "maxPages": 200 } }
```

`from: "sitemap"` reads an XML sitemap (a `urlset`, or a `sitemapindex` one level deep) for the pages' addresses; `from: "feed"` reads them from any feed's `pageURL`. Each page is fetched, its `<script type="application/ld+json">` blocks are read for a schema.org `Product` (else a `ProductGroup`, as Drawing Room reads a product page you add), and the fields the feed maps win over the page's. A size the page gives is kept as a length in meters. A page never seen before that has no product is skipped. Any page that cannot be read (a transport error, a timeout, a status other than 200, a `robots.txt` that fails), or that now has no product where the last snapshot had one, leaves the crawl incomplete (the products are kept). Pages are a crawl: the terms must say `"automatedAccess": "allowed"`, and the host fetches each page host's `robots.txt` first (a missing one allows; any other failure refuses the host) and honors its `*` group's `Allow` and `Disallow`. A page request carries none of the feed's headers. `maxPages` (at most 2,000) counts the requests the crawl makes after the feed's own: each page, each nested sitemap and each host's `robots.txt`; it is required, and a crawl cut by it is incomplete. The crawl shares the run's one-hour limit. A gzip-compressed sitemap is not read: give the uncompressed address. Pages do not combine with `pagination` or a POST.

### Pages the owner sends

`"pages": { "from": "user", "extract": "jsonld", "maxPages": 1 }` makes a plugin that reads only the product pages the owner sends to Drawing Room with Send to Drawing Room, from the host of its `feed.url`. Nothing is ever fetched for it, its products' photos included (they are judged from their text): the page is read from what Safari captured, its JSON-LD `Product` (else `ProductGroup`) as for a crawled page, and `fields` read that product as one JSON record (`"evidence.material": "material"`, `"maker": "brand.name"`), winning where they give a value. `feed.url` names the site and is never fetched; `format` is `json`; `rowPath`, `headers`, `errorPath`, a POST and `pagination` are refused; `maxPages` is not read. Because nothing is fetched, it is the one kind of plugin `automatedAccess: "none"` allows, and `plugins run` and `refresh` have nothing to run. A page goes to the plugin only when exactly one installed plugin reads its host (two that do both get nothing, and the Catalogs pane says so), the plugin's copy is the one accepted, the page was sent after the owner accepted the plugin as that site's reader, and the terms keep products. Its address is kept without its query or fragment; when its JSON-LD product states its own `url`, `https` on the page's host and port, that address is kept instead, in the same form, so a site that tells products apart by a query can still name each one. It is merged into the plugin's catalog file (`complete: false`, with the products the index still lists within their deadlines, so a purged one is not carried forward) under its terms and put in the suggestion index with no model call, stamped with when the page was sent; the waiting list's row says "Added to <name>'s catalog." or why not. Program plugins (tier 2) cannot read sent pages in this version. `Fixtures/plugins/example-user-pages/` in the repository is a made-up example with a saved page.

## What a run writes

`atelier plugins run <id>` fetches the feed and writes `suggestions/sources/<id>/<yyyyMMdd-HHmmss>.catalog.jsonl`, a full snapshot, and keeps the newest three. The snapshot is `complete` only when the feed was read to its end with at most half its rows invalid; a run cut short (`--limit`, `maxRecords`) or mostly invalid is written incomplete and drops no product the feed no longer lists. A response that is not a feed (an error page, an empty body) or a feed with no valid product writes nothing. Then `atelier suggestions index <id>` indexes it.

## Testing offline

Put a case in `tests/<case>/feed.csv` (or `feed.tsv`, `feed.json` or `feed.xml`; for a pages plugin, `page.html`, a saved product page read as the crawler reads one, or a `feed.xml` sitemap), and optionally `tests/<case>/expected.jsonl`, one product a line as `atelier plugins check` writes them (`--write-expected` writes the file from what the translator makes now; read it before you trust it). Then:

```sh
atelier plugins check path/to/plugin
```

It validates the manifest, translates each case without any request (pagination, a POST and a crawl are not run offline: check one page of each), reports the columns read and not read and the rows skipped, and names the first line of `expected.jsonl` that differs. Exit 0 is clean, 1 a finding or a difference, 2 a usage error. `--fixtures <dir>` reads the cases from another folder, and `--json` prints the report.

## Installing, trust and removal

`atelier plugins install <folder or https git address>` copies the plugin into a read-only folder Drawing Room owns, shows what it is and what it may reach and asks. A git address must be `https`; submodules are not fetched. Acceptance records the hashes of the files, the hosts and the terms version; if any file of the copy later differs, the plugin will not run until it is updated from its source or removed and installed again. `atelier plugins update <id> [--from <folder or https git address>]` reads the plugin again from where it was installed, shows what changed (its version, manifest fields, hosts, settings, terms, tier, program and files hash) and asks again; it keeps the settings, secrets and tightenings the new version still declares and the products already fetched, under the new terms where those are stricter, and writes nothing when nothing changed. `atelier plugins remove <id>` deletes the plugin's products, photos, judgments, catalog files, secrets and settings. Drawing Room enforces the terms a plugin states; it does not verify them.

## Tier 2: a plugin that is a program

When a merchant needs logic a manifest cannot say (a signed request, a cursor the response computes), a plugin may be a program. Drawing Room runs it in a macOS sandbox with **no network of its own**: it asks Drawing Room to fetch, and Drawing Room fetches from the hosts the manifest declares, under the same https, pace, size and time rules as tier 1. `Fixtures/plugins/example-sh-api/` in the repository is a complete made-up example, a `/bin/sh` script.

### The manifest

`"tier": 2`, no `feed`, and a `program`:

| Key | Meaning |
|---|---|
| `executable` | The program, a path inside the plugin's folder. |
| `interpreter` | For a script: a path whose real location is in `/bin`, `/usr/bin` or a Homebrew keg (`/opt/homebrew/Cellar/<formula>/<version>/` or `/usr/local/Cellar/...`); it may be written as the link Homebrew makes (`/opt/homebrew/bin/python3.12`). Anything else, a path under a home folder included, is refused. Never `/usr/bin/python3` or another Xcode shim: those fail inside the sandbox. Absent for a compiled program, which must be a Mach-O file signed at least ad hoc. |
| `allowsPost` | Whether the program may ask for a `POST` (default false). |
| `maxRunSeconds` | The longest a run may take, at most 3,600. |
| `feeds` | The source's published feed or API: at most 10 `https` addresses on the declared hosts, each of which may hold `{key}` slots of declared settings. Under `automatedAccess: feed` the program may fetch only these (with any query), `robots.txt` and the addresses their answers give; under `allowed` they are fetched without a `robots.txt` check. Optional, but a program whose terms in force are `feed` and that lists none does not run (decision 1153). |

`terms`, `network` (its `hosts`, `requestsPerSecond`, `maxBytes`, `maxRecords` and `timeoutSeconds` govern the fetches made for the program; a response the program reads is at most `maxBytes` and never more than 8 MiB) and `settings` are as in tier 1. The host checks `robots.txt` before it fetches any page for a program, and `automatedAccess` limits what a program may reach; `protocol.md`, "Robots and access", has the rules. A setting marked `secret` is never given to the program: write `{key}` in a fetch's URL, header values or body and Drawing Room fills it in after the program has asked.

### The sandbox

The program can read and run its own folder, `/bin`, `/usr/bin`, `/usr/lib` and `/usr/libexec` (never `/usr/local`) and its interpreter's Homebrew keg, see the names of the folders above them and no more, write only a scratch folder that is its working directory and is deleted afterward, and has no network. It starts with no `HOME` and an environment of `PATH`, `LANG`, `TMPDIR` and `DRAWING_ROOM_PLUGIN`. It is limited to 600 seconds of CPU, 64 MiB for a file, 64 open files, 1 GiB of memory and 512 MiB (and 100,000 entries) of scratch space, 10,000 fetches and 2 GB of answers a run, and runs in its own process group, which is ended with it together with every process it started, even one that left the group. Anything the program leaves running is ended with the run. If the sandbox is not available on the Mac, a program plugin is not installed, checked or run.

### The protocol (version 1)

This is a summary; `protocol.md` is the published specification, every message, field, limit and rule.

One JSON object a line on standard input and output, UTF-8, at most 1 MiB a line from the program and 16 MiB from Drawing Room. Anything else on standard output, or a malformed or out-of-order message, ends the run. Standard error is for logging; Drawing Room keeps at most 20 lines of it, with secrets removed.

```
host    {"type":"hello","protocols":[1],"formatVersions":[1],"host":"drawing-room/1"}
program {"type":"hello","protocol":1,"formatVersion":1,"id":"<manifest id>","version":"<manifest version>","capabilities":["read","check"]}
host    {"type":"read","id":1,"settings":{"storeID":"123","apiKey":{"secret":true,"set":true}},"state":null,"limit":null,"offline":false}
program {"type":"fetch","id":"p1","method":"GET","url":"https://api.example.com/v1/items?store=123","headers":{"Authorization":"Bearer {apiKey}"}}
host    {"type":"response","id":"p1","status":200,"headers":{...},"body":"..."}
program {"type":"product","itemID":"EX-1","name":"Example Harbor Sofa","pageURL":"https://shop.example.com/p/EX-1", ...}
program {"type":"done","count":1,"complete":true,"fetches":1}
host    {"type":"shutdown"}
```

- **Handshake.** The host speaks first. The program's `id` and `version` must be the manifest's, and `protocol` and `formatVersion` 1.
- **`read`** carries `settings` (each non-secret setting's value; a secret is only `{"secret":true,"set":true|false}`), `limit` (the most records wanted, or null), `offline` (true when Drawing Room is checking the plugin against recorded responses) and `state` (`{"cursor": "..."}`, the program's last `state` from an earlier run of a pass not yet ended, else null). **`check`** carries `settings` and expects `{"type":"check","ok":true|false,"message":"..."}`; a program that does not list `check` in `capabilities` is not asked.
- **`fetch`** asks Drawing Room for one request and waits for the answer; one is outstanding at a time. `method` is `GET` (or `POST` when allowed), `url` an https address on a declared host (port 443, no address literal, no credentials), `headers` a map (at most 32), `body` text (a POST's, at most 64 KiB). The answer is `response` (`status`, `headers`, and `body` as text, or `bodyBase64` for bytes that are not text, at most `network.maxBytes` and 8 MiB) or `fetchError` with a `kind` of `refused`, `tooLarge`, `timedOut`, `unreachable` or `canceled` and a `message`. A redirect is followed only to a declared host. An address `robots.txt` does not allow, or that `automatedAccess: feed` does not reach, is `refused`.
- **Records.** `header` (optional) restates `source`, `termsVersion` and `terms`; any difference from the manifest's fails the run. `product` is a catalog line (see `schemas/CatalogLine.schema.json`, `type` `product`): `source` is forced to the manifest `id`, each offer's `seenAt` to the fetch time, a missing or unknown field costs that product alone, and the host never guesses one. `delete` is `{"itemID": "..."}`. `problem` is `{"message": "..."}` for something skipped; `error` is `{"kind":"auth"|"rateLimited"|"unavailable"|"badRequest"|"internal","message":"...","fatal":true|false}`, and a fatal one ends the run. `progress` is accepted and ignored. `state` is `{"cursor": "..."}`, at most 4,096 bytes: Drawing Room keeps the last one and hands it back in the next run's `read`, so a catalog too large for one run is read over several, a pass, which ends with a `done` whose `complete` is true; send `complete: false` while some of the pass is unread. A run may send at most 10,000 `progress`, `problem`, `state` and `error` messages in all; past that the run fails, so report progress every few hundred records and not for each.
- **`done`** is `{"type":"done","count":N,"complete":true,"fetches":M}`: `count` is the `product` and `delete` messages sent, and `fetches` the responses the program read. The snapshot is `complete` only if they match what Drawing Room saw, `complete` is true, and the program exits 0 after `shutdown`; otherwise the products read are kept and the snapshot is incomplete, so no product is dropped. The run that ends a pass of several writes the products of every run of the pass, each stamped with its own fetch time, and drops the rest. `atelier plugins refresh` runs a program partway through a pass each time, until the pass ends.
- **Time.** `hello` within 10 seconds; `check` within 60; a `read` may be silent for 120 seconds (time Drawing Room spends fetching does not count) and run `maxRunSeconds` in all. When Drawing Room ends a run, including after an interrupt, it sends `cancel` (the line gets one second to be written, whatever else is canceled), waits 5 seconds, sends SIGTERM, waits 5 more and sends SIGKILL. A program that writes faster than Drawing Room reads is not failed: its pipe fills and its write waits.

### Interpreters

A Homebrew interpreter may read only its own keg (`Cellar/<formula>/<version>`), not the other kegs it links to or `/opt/homebrew/lib`, so a Python that needs `ssl`, `sqlite3`, `lzma` or `decimal` from another keg will not load them, and may not start if it links one at load time. `/bin/sh`, `/usr/bin/perl` and compiled programs are the supported paths for now; the grant is not widened (decision 977).

### What a program can learn

Besides what a fetch returns, a program can read the machine's host name and the account name and home path (macOS lets every process do so), and what is in the folders above. It can send what it learns, and the settings' non-secret values, to a declared host in a fetch, since that is the one channel it has. A secret is never given to it. Drawing Room does not hide the host name or the account name.

### Testing a program offline

Put a case in `tests/<case>/` with `responses.jsonl` (one `{"url": "...", "status": 200, "headers": {}, "body": "..."}` a line, answered in order for each address), optionally `settings.json` (`{"storeID":"123"}`), `state.json` (`{"cursor":"page=2"}`, the cursor the case's `read` starts from, handed to the program as `state` exactly as a real run hands back a kept one, to test resuming partway through a pass; without it the case starts a pass) and `expected.jsonl`. Then

```sh
atelier plugins check path/to/plugin --trust
```

runs the program in the sandbox, asks it to `check` and to `read` once per case over the recorded responses, makes no request, and compares its products with `expected.jsonl`. Without `--trust` Drawing Room asks before it runs anything. `--write-expected` writes `expected.jsonl` from what the program does now (read it before you trust it), and the recordings (`exchange.jsonl`, `check.exchange.jsonl`) that Drawing Room's own tests replay without starting a process.

### Trust

Installing a program shows its name, license, hosts, terms, its interpreter (or that it is a compiled program) and the hash of its files, and asks the owner to trust it once. The hash is checked before every run: if any byte of the installed copy differs, it does not run. Drawing Room does not pin the interpreter's own bytes.

## License

This page and the manifest's schema are under the Apache License 2.0 (`LICENSE`), as the rest of `docs/plugins/` is (decision 929).

## Testing a plugin in Drawing Room's own tests

A test in the Drawing Room repository that needs a working plugin builds one with `MockCatalogPlugin` (`Sources/AtelierPluginTestSupport/`; decision 935) instead of writing a folder by hand: its products, its manifest, its feed and a stand-in network that serves it, and `installAndRun` to leave its catalog file in a data directory. Authors outside the repository check a plugin with `atelier plugins check`.
