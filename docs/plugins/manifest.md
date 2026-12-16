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
| `format` | `csv` or `tsv`. (`xml` and `json` are named in the schema and refused: not supported by this version.) |
| `delimiter` | One character, in place of a comma or a tab. |
| `defaultUnit` | `in`, `cm`, `mm`, `ft` or `m`: the unit a bare number takes in a size. |
| `headers` | Request headers, a value may hold a `{key}` slot. `Host`, `Content-Length` and the like are the host's. |
| `fields` | Catalog field name to where its value comes from. |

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
| `itemID`, `name`, `pageURL` | Required. A row without one is skipped. `pageURL` must be a public `https` address with no IP address or credentials; it may be on any host, since it is a link and is never fetched. |
| `maker`, `category`, `description` | Text as written. `category` is the path (`Furniture > Living Room > Sofas`). |
| `identifiers.gtin`, `.mpn`, `.asin`, `.sku` | An identifier; `mpn` is read with the `maker`. |
| `dimensions.width`, `.depth`, `.height` | A size with its unit (`86 in`, `213 cm`). A bare number takes the unit; with no unit to give it, it is dropped. |
| `offers.amount`, `offers.currency` | Both, or neither. The amount is a plain decimal and the currency three capital letters. Only US dollars are read as the price. |
| `photos` | Addresses, each on a declared host. One that is not is dropped and the record kept. |
| `evidence.<key>` | The source's own style, material or color, verbatim (`evidence.material`). |

A duplicate `itemID` keeps the first. A row with the wrong number of fields is skipped. `source` is always the manifest's `id`, and each offer is stamped with the fetch time; the plugin supplies neither.

## What a run writes

`atelier plugins run <id>` fetches the feed and writes `suggestions/sources/<id>/<yyyyMMdd-HHmmss>.catalog.jsonl`, a full snapshot, and keeps the newest three. The snapshot is `complete` only when the feed was read to its end with at most half its rows invalid; a run cut short (`--limit`, `maxRecords`) or mostly invalid is written incomplete and drops no product the feed no longer lists. A response that is not a feed (an error page, an empty body) or a feed with no valid product writes nothing. Then `atelier suggestions index <id>` indexes it.

## Testing offline

Put a case in `tests/<case>/feed.csv` (or `feed.tsv`), and optionally `tests/<case>/expected.jsonl`, one product a line as `atelier plugins check` writes them (`--write-expected` writes the file from what the translator makes now; read it before you trust it). Then:

```sh
atelier plugins check path/to/plugin
```

It validates the manifest, translates each case without any request, reports the columns read and not read and the rows skipped, and names the first line of `expected.jsonl` that differs. Exit 0 is clean, 1 a finding or a difference, 2 a usage error. `--fixtures <dir>` reads the cases from another folder, and `--json` prints the report.

## Installing, trust and removal

`atelier plugins install <folder or https git address>` copies the plugin into a read-only folder Drawing Room owns, shows what it is and what it may reach and asks. A git address must be `https`; submodules are not fetched. Acceptance records the hashes of the files, the hosts and the terms version; if any file of the copy later differs, the plugin will not run until it is removed and installed again. `atelier plugins remove <id>` deletes the plugin's products, photos, judgments, catalog files, secrets and settings. Drawing Room enforces the terms a plugin states; it does not verify them.

## License

This page and the manifest's schema are under the Apache License 2.0 (`LICENSE`), as the rest of `docs/plugins/` is (decision 929).

## Testing a plugin in Drawing Room's own tests

A test in the Drawing Room repository that needs a working plugin builds one with `MockCatalogPlugin` (`Sources/AtelierPluginTestSupport/`; decision 935) instead of writing a folder by hand: its products, its manifest, its feed and a stand-in network that serves it, and `installAndRun` to leave its catalog file in a data directory. Authors outside the repository check a plugin with `atelier plugins check`.
