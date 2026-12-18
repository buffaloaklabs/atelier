<!-- SPDX-License-Identifier: Apache-2.0 OR MIT -->

# Example Shopify JSON

A made-up store shaped like a Shopify store's public `/products.json`: the records are at `products`, each with an `id`, a `title`, a `handle`, `body_html`, a `vendor`, a `product_type`, `variants[]` with a `price` and a `sku`, and `images[]` with a `src`. The feed gives no page address, only the `handle`, so `pageURL` is built with a `template` (decision 1100): `https://shop.example.com/products/{handle}`. The price is the first variant's, and the currency a `constant`, since the feed names none. The host asks for `limit=250` and sets `page` from 1, and the first page with no product ends the feed.

`recorded/` holds the responses the repository's tests serve: two pages of products and an empty third page. The `several-handles` test case holds a product whose `handle` is a list, which has no page link and is skipped, and one with no `handle`.

Everything in this folder is made up: the hosts are on `example.com`, the maker does not exist and nothing here is a real merchant's. See `docs/plugins/manifest.md`.
