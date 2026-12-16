<!-- SPDX-License-Identifier: Apache-2.0 OR MIT -->

# Example User Pages

A made-up shop whose terms allow no automated access at all: no feed, no crawl. The plugin reads only the product pages the owner sends to Drawing Room with Send to Drawing Room, from what Safari captured, and never fetches anything (decision 999). `feed.pages.from` is `user`, `feed.url` names the site, and `feed.fields` read the page's JSON-LD product as one JSON record, here the shop's own `material` and `color`, which the generic reading leaves out. `tests/basic/page.html` is a saved page for `atelier plugins check`.

Everything in this folder is made up: the hosts are on `example.com`, the maker does not exist and nothing here is a real merchant's. See `docs/plugins/manifest.md`.
