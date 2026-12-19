<!-- SPDX-License-Identifier: Apache-2.0 OR MIT -->

# Example Shell API

A tier-2 plugin: a `/bin/sh` script that Drawing Room runs in a sandbox with no network. It asks the host to fetch the pages of a made-up product API (the host fills in the API key), and sends a product for each line it reads. After each page that has another after it, it sends a `state` cursor (`page=<n>`), and a run whose `read` hands one back resumes there, as a catalog read over several runs does. Its manifest names the API as its feed address (`program.feeds`), since its terms allow only the source's feed.

`tests/basic/` holds the recorded responses (`responses.jsonl`), the settings (`settings.json`) and the products the program should make (`expected.jsonl`). `exchange.jsonl` is the recorded conversation between the host and the program, which the repository's tests replay without starting a process; rewrite it, with `expected.jsonl`, by running `atelier plugins check Fixtures/plugins/example-sh-api --trust --write-expected` on a Mac.

Everything in this folder is made up: the hosts are on `example.com` and nothing here is a real merchant's. See `docs/plugins/manifest.md`.
