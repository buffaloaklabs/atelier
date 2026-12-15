<!-- SPDX-License-Identifier: Apache-2.0 OR MIT -->

# Example Feed

A made-up tier-1 catalog plugin: the smallest plugin that shows every mapping Drawing Room reads from a CSV feed. It maps the columns of the made-up store feed in `Fixtures/suggestions/made-up-feed.csv` (an `id`, a `title`, a `link`, up to two photos, a price such as `1899.00 USD`, a brand, a GTIN, a maker's part number, a category path, sizes such as `86 in` and the feed's own material, color and style) to the standard catalog format. Everything here is made up: the hosts end in `example.com`, the makers do not exist and the GTINs are in GS1's restricted-circulation range.

## What it shows

- `fields` maps each catalog field to a column. A string is shorthand for one column; an object adds `columns`, `split`, `constant`, `pattern` with a capture `group`, and `unit`.
- `photos` reads two columns and splits each on a comma.
- `offers.amount` and `offers.currency` read one `price` column twice, each through one anchored pattern.
- `defaultUnit` gives a size that is a bare number its unit (`84` becomes `84 in`); a size that already has a unit keeps it.
- `network.hosts` lists the only hosts the plugin may reach. The feed's URL and every photo address must be on one of them.
- `terms` says what the source allows. Drawing Room writes it into each catalog file's header and enforces it, and you may only tighten it (`atelier plugins tighten`).

## Try it offline

```sh
atelier plugins check docs/plugins/samples/example-feed
```

This validates `plugin.json` and runs `tests/basic`, which translates `feed.csv` and compares the products with `expected.jsonl`. It makes no request. The feed's address, `feeds.example.com`, is made up, so `atelier plugins run example-feed` would find nothing there; the tests in the repository stand in a made-up network instead.

## License

Apache License 2.0 or MIT License, at your option (SPDX `Apache-2.0 OR MIT`): `LICENSE` and `LICENSE-MIT` in the folder above. Copyright 2026 Buffaloak LLC.
