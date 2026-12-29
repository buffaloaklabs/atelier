<!-- SPDX-License-Identifier: Apache-2.0 OR MIT -->

# Drawing Room test catalog

A made-up product catalog for trying Drawing Room's catalog plugins against a real `https` address. It is not a store and nothing in it is for sale: 44 made-up furniture products from made-up makers (`Example ...` and `Made-up ...`), with product pages and photos on one host, `drawingroom-test-catalog.buffaloak.workers.dev`. No real brand, product or photograph is in it, and its GTINs are in GS1's restricted-circulation range (`20000...`).

- `public/feed.csv` is the feed, in the columns of `docs/plugins/samples/example-feed`: sizes in inches, prices such as `1899.00 USD`, a category path such as `Furniture > Living Room > Sofas`.
- `public/photos/photo-1.png` to `photo-6.png` are 64 by 64 drawn blocks of color, enough for the style judge to open. Product pages (`/products/<slug>`) do not exist and answer 404; Drawing Room never reads them.
- `public/index.html` says what the site is.
- `plugin/` is the plugin that reads the feed, `drawingroom-test-catalog`, with a `tests/basic` case that `atelier plugins check` runs offline.

## Awkward rows, on purpose

| Row | What it tests |
|---|---|
| `TC-0038` Sofa With No Listed Size | no dimensions: kept, size unknown, never suggested for a size |
| `TC-0039` Chair With Width Only | only a width: size unknown |
| `TC-0040` Imported Coffee Table | a price in euros: stored, never read as the price |
| `TC-0041` Table, Tray and Stand Set | a quoted comma and quoted quotes in the title and description |
| `TC-0042` Phone Stand | an unmapped category (`Gadgets > Misc`): the kind proposer is asked |
| `TC-0043` Beeswax Candle | not furniture (`Home > Candles`) |
| `TC-0044` Rug With No Price | no price, and a photo address that answers 404 |

A GTIN is empty on every fifth row.

## Deploy

The owner deploys it to Cloudflare Workers static assets under the `buffaloak` profile:

```sh
cd Tools/TestCatalog
npm run deploy
```

That runs `cf deploy ./public --profile buffaloak`. It has no dependencies and no Worker code. Nothing here deploys itself, and no test reaches the address: the tests use a stand-in network.

## Try it end to end

Everything goes in a scratch data directory, so the owner's data is never touched. The stand-in model answers the style judge and the kind proposer with made-up answers, so no real model is called and nothing is charged (decision 934).

```sh
export ATELIER_DATA_DIR=$(mktemp -d)
swift run atelier plugins check Tools/TestCatalog/plugin
swift run atelier plugins install Tools/TestCatalog/plugin --yes
swift run atelier plugins run drawingroom-test-catalog
swift run atelier suggestions index drawingroom-test-catalog --model stand-in --kind-model stand-in
swift run atelier suggestions status
swift run atelier suggestions for living-rect good sofa-1
swift run atelier plugins remove drawingroom-test-catalog --yes
```

`check` makes no request. `install` copies the plugin into `$ATELIER_DATA_DIR/plugins/` and asks before it does, which `--yes` answers. `run` makes one request, for the feed. `index` judges each piece of furniture with the stand-in model, which reads no photo, so it does not make a request, and records the judgments under the model name `stand-in`. With a real judge it downloads each photo it judges, one request each, all to the same host. `suggestions for` needs the fixtures, so run it from the repository.

## License

Apache License 2.0 or MIT License, at your option (SPDX `Apache-2.0 OR MIT`): `LICENSE` and `LICENSE-MIT` in `docs/plugins/`. Copyright 2026 Buffaloak LLC. The feed, photos and page are made up and claim no other copyright (decision 932).
