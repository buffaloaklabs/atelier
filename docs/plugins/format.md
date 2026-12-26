<!-- SPDX-License-Identifier: Apache-2.0 -->

# The Drawing Room catalog format

Catalog format version: 1

Every catalog plugin's records end up in this format, whether Drawing Room translates a feed (tier 1) or a program sends them (tier 2, `protocol.md`). Drawing Room writes it to `suggestions/sources/<id>/<yyyyMMdd-HHmmss>.catalog.jsonl` and reads it back to build its suggestion index. It is written from Drawing Room's code as it is (decisions 910 to 917 and 946), and a test in the repository fails when the version, the line types or the product fields listed here drift from the code. `schemas/CatalogLine.schema.json` is the same format as a JSON Schema.

Every example uses made-up names: hosts on `example.com`, makers that do not exist.

## The file

- JSON Lines: one JSON object a line, UTF-8, each line ended by a line feed. A byte order mark at the start is ignored.
- A line holds at most 1,048,576 bytes (1 MiB). A longer line is skipped with a problem naming it.
- The first line is the `header`. Then any number of `product` and `delete` lines.
- Each line has a `type`: `header`, `product` or `delete`.
- A file's name orders it: the newest catalog file of a source is the one whose name sorts last.

## Line types

| `type` | What it is |
|---|---|
| `header` | Who the records are from, what the source's terms allow, and whether the file is complete. First, once. |
| `product` | One product the source lists. |
| `delete` | The source no longer lists an item. |

### `header`

```json
{"type": "header", "formatVersion": 1, "source": "example-furniture", "termsVersion": "2026-12-01",
 "complete": true, "fetchedAt": "2026-12-15T06:00:00.000Z",
 "terms": {"mayStoreProducts": true, "mayKeepPhotos": false, "mayKeepModels": false, "mayShowInApp": true,
           "refreshDays": 7, "removalDeadlineDays": 2, "automatedAccess": "feed",
           "attribution": "Products from Example Furniture"}}
```

| Field | Meaning |
|---|---|
| `formatVersion` | `1`. A file whose header names another version is not read. |
| `source` | The source's name: 1 to 40 of `a-z`, `0-9` and hyphen. It is the plugin's `id` and the folder the file sits in; a header that names another folder's source is refused. |
| `termsVersion` | The version of the terms, non-empty text. |
| `complete` | Whether the pass that wrote the file read the source to its end. Only a complete file may drop products it does not list. |
| `terms` | What the source's terms allow: `mayStoreProducts`, `mayKeepPhotos`, `mayKeepModels`, `mayShowInApp` (booleans), `refreshDays` and `removalDeadlineDays` (whole numbers of at least 1, or absent for no limit), `automatedAccess` (`none`, `feed` or `allowed`) and `attribution` (text, or absent). The meanings are in `manifest.md`. |
| `fetchedAt` | When the data was fetched, an ISO 8601 time in UTC: for a file whose products were fetched at different times, the oldest. Optional; written by Drawing Room. |
| `laterFetches` | A list of `{"fetchedAt": "...", "itemIDs": ["...", ...]}`: the products fetched later than `fetchedAt`, by when. A product in none was fetched at `fetchedAt`; a group no later than `fetchedAt` is not read. Optional; written by Drawing Room for a program plugin's catalog read over several runs (decision 1154) and for any run that stopped early and kept the last snapshot's other products (decision 1866), and left out when it would make the header longer than a line may be, in which case every product counts as fetched at `fetchedAt`. |

Drawing Room writes the header itself, from the manifest the owner accepted and the owner's tightenings; it is the only authority for a source's terms. Unknown keys in a header are ignored. A header that is not on the first line, or does not validate, makes the whole file unreadable.

### `product`

```json
{"type": "product", "source": "example-furniture", "itemID": "EX-1042", "name": "Example Harbor Sofa",
 "maker": "Example Furniture Co.", "identifiers": [{"kind": "mpn", "value": "HS-84"}],
 "category": "Furniture > Living Room > Sofas",
 "dimensions": {"width": "84 in", "depth": "37 in", "height": "34 in"},
 "offers": [{"amount": "1899.00", "currency": "USD", "seenAt": "2026-12-15T06:00:00.000Z"}],
 "pageURL": "https://shop.example.com/p/EX-1042", "photos": [{"url": "https://img.example.com/EX-1042.jpg"}],
 "options": [{"name": "Fabric", "values": ["Oat", "Slate"]}]}
```

The fields a product line may hold besides `type`; any other top-level field refuses the line:

| Field | Meaning |
|---|---|
| `source` | The source's name. Drawing Room sets it to the plugin's `id` whatever is written. Required. |
| `itemID` | The source's own identifier for the product, non-empty, unique in the file and the same from run to run. When the source's ID repeats across merchants, build it from more than one field, as a tier-1 manifest's `join` does (`9001:GQ-1`). Required. |
| `name` | The product's name, non-empty. Required. |
| `pageURL` | The product's page, a public `https` address. Its identity link. Required. |
| `affiliateURL` | An address the owner may open in place of `pageURL`, such as a tracking link; public `https`. Optional. |
| `identifiers` | A list of `{"kind": "gtin" \| "mpn" \| "asin" \| "sku", "value": "..."}`. An `mpn` is read together with `maker`. |
| `maker` | The maker's name, as written. |
| `category` | The category path as written (`Furniture > Living Room > Sofas`). |
| `description` | The source's description. Drawing Room reads lettered size phrases from it when `dimensions` gives none. |
| `dimensions` | `{"width": "84 in", "depth": "37 in", "height": "34 in"}`, each optional. A size must carry its unit (a letter, or an inch or foot mark); a bare number refuses the line. |
| `offers` | A list of `{"amount": "1899.00", "currency": "USD", "availability": "...", "seenAt": "..."}`. `amount` is a plain decimal in text (no thousands separator), `currency` an ISO 4217 code. Only the newest US dollar offer is read as the price. |
| `photos` | A list of `{"url": "...", "license": "..."}`. |
| `models` | A list of `{"url": "...", "license": "...", "format": "glb" \| "usdz", "detail": "..."}`. |
| `options` | A list of `{"name": "Fabric", "values": ["Oat", "Slate"]}`: the axes a product comes in. |
| `variants` | A list of `{"choices": {"Fabric": "Oat"}, "identifiers": [...], "offers": [...], "photos": [...], "dimensions": {...}}`. |
| `evidence` | A map of the source's own style, material or color fields, verbatim (`{"material": "Oak"}`). |
| `extra` | A map of text Drawing Room stores and never reads. |

Version 1 indexes the base record only: `models`, `options`, `variants` and `extra` are validated and stored, and not read by the index, the matcher or an import. Nothing is guessed: a field that is absent stays absent.

### `delete`

```json
{"type": "delete", "source": "example-furniture", "itemID": "EX-1042"}
```

`itemID` is required. `source` is set to the plugin's `id` whatever is written. A delete removes the item from the snapshot at once.

## Reading rules

Drawing Room reads a file a line at a time, so one bad line costs one line. A line is skipped, with a problem that names its line number, when it is over the line limit, is not a JSON object, is a product with an unknown top-level field, a size without a unit, or an empty `itemID`, `name` or `pageURL`, or is a second header. A second product with an `itemID` already read is skipped and the first kept. A `source` that is not the folder's is set to it and counted.

## Snapshots

Every file Drawing Room writes is a full snapshot of the source: the last snapshot, plus what the pass read, minus its deletes. A pass that read the source to its end, with at most half its records invalid and no limit given, writes `complete: true`, and products it did not list are dropped. A pass cut short (a limit, a cap, a failure part way) writes `complete: false`, upserts what it read and drops nothing. Drawing Room keeps the newest three catalog files of a source and leaves any file with another name alone.

A plugin that reads the pages the owner sends (`from: "user"` in `manifest.md`) writes a snapshot each time pages are added: `complete: false`, the last snapshot with the new pages' products upserted, carrying forward only the products the suggestion index still lists. Its header's `fetchedAt` is the oldest time any of its products was sent, never when the snapshot was written, so indexing the file can expire a product early and never late.

Drawing Room stamps each product it indexes with its fetch time (its `laterFetches` time, else the header's `fetchedAt`) and the header's `termsVersion`, and with an expiry `refreshDays` after that time, past which it is out of date. A reader that ignores `laterFetches` stamps every product with `fetchedAt`, which can expire a product early and never late.

A program plugin's catalog may be read over several runs, a pass (`protocol.md`, `state`): each run writes a snapshot `complete: false` with the products read so far, each with its own fetch time, and the run that ends the pass writes `complete: true` with the products of all its runs.

## Versioning

This document is version 1, the only version. A later version will change `formatVersion`; a file whose header names a version Drawing Room does not read is not read at all, rather than read in part.

## License

This document and `schemas/CatalogLine.schema.json` are under the Apache License 2.0 (`LICENSE`), as the rest of `docs/plugins/` is (decision 929).
