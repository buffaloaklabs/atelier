# Catalog plugins: the format and the protocol

Drawing Room reads merchants' catalogs through plugins (decisions 910 to 914). A plugin translates a merchant's own format into Drawing Room's standard catalog format, either as a declarative manifest that Drawing Room runs or as a separate program that speaks a JSON protocol.

## License

Unlike the rest of Drawing Room, which is under the GNU AGPL v3, the following are under the Apache License 2.0 (`LICENSE` in this folder; decision 929), so anyone may write, share or sell a plugin under any license, with Apache 2.0's patent grant:

- everything in this folder, `docs/plugins/`, including the format and protocol documents;
- the sample plugins under `samples/`, as they are added, which are dual-licensed: you may use them under either the Apache License 2.0 or the MIT License (`LICENSE-MIT` in this folder), at your option (SPDX `Apache-2.0 OR MIT`), so they can be copied into projects under almost any license, GPLv2-only ones included;
- `schemas/CatalogLine.schema.json`, the standard catalog format's JSON Schema, and `schemas/PluginManifest.schema.json`, the manifest's.

## Writing a plugin

- `authoring.md` is the guide: from an empty folder to `plugins check` passing, testing, tier 2, sharing as a folder or an https git repository, how updates are accepted again, and what the host enforces of the terms. Start there.
- `format.md` is the catalog format, version 1, as a published specification; `protocol.md` is the tier-2 protocol, version 1. A test in the repository fails when either drifts from the code.
- `manifest.md` is the author's reference for a plugin, a folder with a `plugin.json`: every key, the field mappings, the host's ceilings and URL rules, and `atelier plugins check`; and for a tier-2 plugin, a program Drawing Room runs in a sandbox, its manifest, the protocol version 1 it speaks and how to test it. `Fixtures/plugins/example-sh-api/` in the repository is a made-up `/bin/sh` example.
- `samples/example-feed/` is a complete made-up plugin with a test case. Start from it.
- `Tools/TestCatalog/` in the repository is a made-up catalog hosted on a real `https` address, with its plugin, for trying `install`, `run` and `suggestions index` end to end (decision 932); it is under `Apache-2.0 OR MIT` too.
- `schemas/CatalogLine.schema.json` is the format a plugin's records end up in; the manifest's mappings fill its fields.

A plugin is installed from a folder or an `https` git address with `atelier plugins install`, which shows its name, license, hosts and terms and asks before it copies anything. Drawing Room enforces the terms a plugin states and does not verify them.

Drawing Room's own code that reads, translates, checks and runs plugins stays under the AGPL. A plugin is a separate work: it talks to Drawing Room only through the documented format, manifest and protocol.

Copyright 2026 Buffaloak LLC. Licensed under the Apache License, Version 2.0; you may not use these files except in compliance with the License. You may obtain a copy of the License at <https://www.apache.org/licenses/LICENSE-2.0>. Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
