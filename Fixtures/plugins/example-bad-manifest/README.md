<!-- SPDX-License-Identifier: Apache-2.0 OR MIT -->

# Example Bad Manifest

A manifest that reads and that the host refuses for several reasons at once: a bad id, hosts that are not public names, a rate over the ceiling, a JSON feed with no `rowPath`, a delimiter, pagination with no `param` and too many pages, a bad path and an unknown field. `atelier plugins check` lists them.

Everything in this folder is made up: the host is on `example.com`, the maker does not exist and nothing here is a real merchant's. See `docs/plugins/manifest.md`.
