<!-- SPDX-License-Identifier: Apache-2.0 -->

# The tier-1 plugin manifest

A tier-1 catalog plugin is a folder with a `plugin.json` and, if it likes, tests. Drawing Room fetches the plugin's feed, translates it into the standard catalog format and enforces the terms the plugin states. Nothing in the folder is executed. This page is the author's reference; `samples/example-feed/` is a complete example, and `schemas/PluginManifest.schema.json` is the manifest's JSON Schema.

Every example uses made-up names: hosts on `example.com`, makers that do not exist.

## The file

`plugin.json` is JSON, at most 256 KiB. An unknown key at any level is refused, with its path. A `manifestVersion` newer than the one Drawing Room reads (1) is refused.

| Key | Meaning |
|---|---|
| `manifestVersion` | `1`. |
| `id` | The plugin's source name: 1 to 40 of `a-z`, `0-9` and hyphen. It is also the folder the plugin's catalog files go in. `made-up` and the id of an installed plugin are refused. |
| `name`, `version` | For people. |
| `license` | The plugin's own license, an SPDX expression, at most 64 characters. A plugin is a separate work under its author's license. |
| `tier` | `1`. `2` (a program) is refused: "program plugins need a later Drawing Room". |
| `terms` | What the source's terms allow; see below. |
| `network` | The hosts the plugin may reach and its limits. |
| `settings` | Values the owner supplies once. Optional. |
| `feed` | What to fetch and how to read it. Required for tier 1. |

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
| `attribution` | Words the source requires near its products. Until the studio displays them, a source with an attribution is hidden in the studio. |

### `network`

| Key | Meaning |
|---|---|
| `hosts` | Required. Each a lowercase DNS name with at least one dot: no wildcard, no port, no IP address in any notation, no `localhost`, `.local`, `.internal` or `.home.arpa`. The feed's URL and every photo address must be on one. |
| `requestsPerSecond` | At most 10. Default 1. |
| `maxBytes` | At most 1,000,000,000. Default 200,000,000. The largest response. |
| `maxRecords` | At most 1,000,000. Default 50,000. A feed with more is read to this many and the snapshot is written incomplete. |
| `timeoutSeconds` | At most 30. Default 30. |
| `maxDocumentBytes` | At most 67,108,864 (64 MiB), and never above `maxBytes`. The largest JSON or XML response parsed; default the ceiling. |

No manifest can raise these ceilings. A fetch follows at most 5 redirects, each to a declared host over `https`.

### `settings`

```json
"settings": [{ "key": "feedToken", "label": "Feed token", "secret": true, "required": true }]
```

`key` is a letter then up to 31 letters or digits, unique in the plugin. A value fills a `{key}` slot in the feed's URL or headers, nowhere else. A secret is kept in the macOS Keychain as `plugin.<id>.<key>` and is never shown, logged, written to a file or stored in a URL; a secret is at least 6 characters. Set one with `atelier plugins set <id> <key>` (it reads one line from standard input). A non-secret value is `atelier plugins set <id> <key> --value <text>`. A required setting with no value stops a run and names the key.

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

An object names exactly one of `column`, `columns` or `constant`, and may add:

- `split`: cut each cell at this text and trim the pieces (`photos` only, like `columns`).
- `pattern` and `group`: one regular expression applied to the cell, taking the capture group `group` (the first group, or the whole match when the pattern has none). The author anchors it. It is at most 200 characters, is applied to at most 1,000 characters of the cell (a longer cell leaves the field out), and may not use a backreference, a lookahead or lookbehind, or a group that holds a quantifier or an alternative and is itself repeated (`^(a+)+$`, `(a|aa)*`): those can make a matcher run without end.
- `unit`: for a dimension, in place of `defaultUnit`.

A column is found by name, trimmed and in any case. A cell that is empty leaves the field out; nothing is guessed.

The fields a mapping may fill:

| Field | Notes |
|---|---|
| `itemID`, `name`, `pageURL` | Required (a pages plugin needs `pageURL` alone). A row without one is skipped. `pageURL` must be a public `https` address with no IP address or credentials; it may be on any host, since it is a link and is never fetched. |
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

A JSON or XML feed's `rowPath` and each mapping's `column` or `columns` are paths in one small language, no scripting: dotted names (`data.items`), an index (`images[0]`), every element (`images[*]`) and, last in an XML path, an attribute (`price.@currency`, `product.@id`). A path is at most 200 characters and 12 steps. A name on an array applies to each element, and `[*]` or `[0]` on a value that is not an array reads the value, so an XML element that appears once reads as one that repeats. `rowPath` reads the records; each other path starts at a record. An XML document must be UTF-8 or ASCII (a UTF-16 or UTF-32 document, or one that declares another `encoding`, is refused) and is read as objects: an element's children and `@attributes` are its fields, its text is its value (`#text` beside children or attributes), and a prefix is part of a name (`g:price`). A document with a `<!DOCTYPE`, an entity or any other declaration is refused (the parse stops at the first one), and nothing external is ever read. A JSON or XML response is parsed only up to 64 MB (`network.maxDocumentBytes` may set it lower, never higher), apart from `maxBytes`; a larger one is an error on the first page and ends a later page's run incomplete. An XML feed whose last page has no record elements, but still the parent element, is the end of the feed. A `rowPath` that reaches nothing at all is a problem, not the last page.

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

`from: "sitemap"` reads an XML sitemap (a `urlset`, or a `sitemapindex` one level deep) for the pages' addresses; `from: "feed"` reads them from any feed's `pageURL`. Each page is fetched, its `<script type="application/ld+json">` blocks are read for a schema.org `Product` (else a `ProductGroup`, as Drawing Room reads a product page you add), and the fields the feed maps win over the page's. A size the page gives is kept as a length in meters. A page never seen before that has no product is skipped. Any page that cannot be read (a transport error, a timeout, a status other than 200, a `robots.txt` that fails), or that now has no product where the last snapshot had one, leaves the crawl incomplete (the products are kept). Pages are a crawl: the terms must say `"automatedAccess": "allowed"`, and the host fetches each page host's `robots.txt` first (a missing one allows; any other failure refuses the host) and honors its `*` group's `Allow` and `Disallow`. A page request carries none of the feed's headers. `maxPages` (at most 2,000) counts the requests the crawl makes after the feed's own: each page, each nested sitemap and each host's `robots.txt`; it is required, and a crawl cut by it is incomplete. The crawl shares the run's one-hour limit. A gzip-compressed sitemap is not read: give the uncompressed address. Pages do not combine with `pagination` or a POST. Pages the owner sends one by one (`from: "user"`) are not supported yet.

## What a run writes

`atelier plugins run <id>` fetches the feed and writes `suggestions/sources/<id>/<yyyyMMdd-HHmmss>.catalog.jsonl`, a full snapshot, and keeps the newest three. The snapshot is `complete` only when the feed was read to its end with at most half its rows invalid; a run cut short (`--limit`, `maxRecords`) or mostly invalid is written incomplete and drops no product the feed no longer lists. A response that is not a feed (an error page, an empty body) or a feed with no valid product writes nothing. Then `atelier suggestions index <id>` indexes it.

## Testing offline

Put a case in `tests/<case>/feed.csv` (or `feed.tsv`, `feed.json` or `feed.xml`; for a pages plugin, `page.html`, a saved product page read as the crawler reads one, or a `feed.xml` sitemap), and optionally `tests/<case>/expected.jsonl`, one product a line as `atelier plugins check` writes them (`--write-expected` writes the file from what the translator makes now; read it before you trust it). Then:

```sh
atelier plugins check path/to/plugin
```

It validates the manifest, translates each case without any request (pagination, a POST and a crawl are not run offline: check one page of each), reports the columns read and not read and the rows skipped, and names the first line of `expected.jsonl` that differs. Exit 0 is clean, 1 a finding or a difference, 2 a usage error. `--fixtures <dir>` reads the cases from another folder, and `--json` prints the report.

## Installing, trust and removal

`atelier plugins install <folder or https git address>` copies the plugin into a read-only folder Drawing Room owns, shows what it is and what it may reach and asks. A git address must be `https`; submodules are not fetched. Acceptance records the hashes of the files, the hosts and the terms version; if any file of the copy later differs, the plugin will not run until it is removed and installed again. `atelier plugins remove <id>` deletes the plugin's products, photos, judgments, catalog files, secrets and settings. Drawing Room enforces the terms a plugin states; it does not verify them.

## License

This page and the manifest's schema are under the Apache License 2.0 (`LICENSE`), as the rest of `docs/plugins/` is (decision 929).

## Testing a plugin in Drawing Room's own tests

A test in the Drawing Room repository that needs a working plugin builds one with `MockCatalogPlugin` (`Sources/AtelierPluginTestSupport/`; decision 935) instead of writing a folder by hand: its products, its manifest, its feed and a stand-in network that serves it, and `installAndRun` to leave its catalog file in a data directory. Authors outside the repository check a plugin with `atelier plugins check`.
