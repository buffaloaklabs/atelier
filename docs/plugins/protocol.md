<!-- SPDX-License-Identifier: Apache-2.0 -->

# The Drawing Room plugin protocol

Protocol version: 1

Catalog format version: 1

This is the protocol a tier-2 catalog plugin, a program, speaks with Drawing Room, the host. It is written from Drawing Room's code as it is (decisions 960 to 977) and a test in the repository fails when the version or the list of message types here drifts from the code. The records a program sends are lines of the catalog format, `format.md`; the manifest that declares the program is in `manifest.md`; `authoring.md` is the guide.

In this document "the host" is Drawing Room, "the program" is the plugin's executable, "must" is a rule the host enforces, and every limit is the host's, which no manifest can raise.

## Overview

The host starts the program once per run, in a sandbox with no network. The program reads the host's messages on its standard input and writes its own on its standard output. It asks the host to fetch for it, one request at a time, from the hosts its manifest declares, and sends back catalog records. The host checks every record, writes the catalog file and decides whether the run was complete.

A run is one of two kinds:

- **read**: fetch the source's catalog and send its products and deletes;
- **check**: confirm the settings work, without sending records. A program that does not offer `check` is simply not asked.

## Transport

- One JSON object a line, UTF-8, ended by a line feed (`\n`). A line holds at most 1,048,576 bytes (1 MiB), counted without its line feed, in either direction.
- The program writes only messages on standard output. Anything else there (a line that is not a JSON object, a message with no `type` or an unknown one, a required field missing or of the wrong kind) is a protocol error that ends the run. An optional field of the wrong kind is ignored as if absent (`check.message`, `progress.estimatedTotal`, `header.source`), so `"fatal": 1` is not fatal.
- Standard error is free-form logging. The host keeps the first 64 KiB, at most 20 lines of at most 300 characters, with every secret removed, and shows them as notes on the run.
- A JSON number is never read as a boolean or a boolean as a number: `"complete": 1` is not `true`. A whole number must be written without a fraction.
- Messages that answer the host's request may carry `"id"`: when present it must equal the request's `id`, or the run ends. A `fetch`'s `id` is the program's own (see `fetch`).
- The host reads as fast as it can. A program that writes faster is not failed: the pipe fills and the program's write waits.

## Sequence

```
host     hello
program  hello
host     read  (or check)
program  fetch            ┐
host     response         │ repeated, one fetch outstanding at a time,
program  header?          │ with records sent at any point after read
program  product | delete │
program  progress | state | problem | error
program  done             (a check run answers with check instead)
host     shutdown         (or cancel, when the host ends the run)
```

1. The host writes `hello` first. The program answers `hello` within 10 seconds.
2. The host writes one request, `read` or `check`, with `id` 1.
3. During a `read`, the program may ask for any number of `fetch`es, one at a time, each answered by `response` or `fetchError`, and send records and notes in any order. It ends with `done`.
4. During a `check`, the program may fetch, and ends with its own `check` reply. It may not send records or `done`.
5. After `done` or the `check` reply the host writes `shutdown`, and the program must exit with status 0 and write nothing more. If the host ends the run for any other reason, it writes `cancel`.

## Messages from the host

| `type` | Fields | When |
|---|---|---|
| `hello` | `protocols`: the versions the host speaks, `[1]`; `formatVersions`: the catalog formats it reads, `[1]`; `host`: `"drawing-room/1"` | First, once. |
| `read` | `id`: `1`; `settings`; `state`: `null`; `limit`: the most records wanted, or `null`; `offline`: `true` when the host answers fetches from recorded responses (`atelier plugins check`) | After the handshake, for a read run. |
| `check` | `id`: `1`; `settings` | After the handshake, for a check run, only when the program listed `check` in its capabilities. |
| `response` | `id`: the fetch's `id`; `status`: the HTTP status; `headers`: a map of text; `body`: the body as text, or `bodyBase64` in its place when the body is not UTF-8 text or holds a NUL | The answer to a `fetch`. |
| `fetchError` | `id`: the fetch's `id`; `kind`: `refused`, `tooLarge`, `timedOut`, `unreachable` or `canceled`; `message` | The answer to a `fetch` that produced no response. |
| `cancel` | none | The host is ending the run early. |
| `shutdown` | none | After `done` or a `check` reply: the run is over; exit. |

`settings` maps every setting the manifest declares to its value: a non-secret setting's text (empty when the owner set none), and for a secret only `{"secret": true, "set": true}` or `{"secret": true, "set": false}`. A secret's value is never sent to the program.

A `response` carries at most 64 headers, each value cut to 2,000 characters, with every header whose name holds a secret dropped and every secret removed from the values. Its body is at most 524,288 bytes (512 KiB), with every secret removed from the bytes, in each written, percent-encoded, base64 and JSON-escaped form. A larger response is a `fetchError` of kind `tooLarge`; so is a response whose message would not fit in one line. A redirect is followed by the host only to a declared host, at most five times; the `status` is that of the last hop.

### Fetch error kinds

| `kind` | Meaning |
|---|---|
| `refused` | The host would not send the request: an address that is not `https` on port 443, a host the manifest does not declare, an IP address in any notation, credentials or a fragment in the address, a method other than `GET` (or `POST` when the manifest sets `allowsPost`), a `GET` with a body, a body over 65,536 bytes, a header the host sets itself or with a line break, or a redirect it will not follow. |
| `tooLarge` | The response was larger than the limits above. |
| `timedOut` | The request took longer than the manifest's `timeoutSeconds` (at most 30). |
| `unreachable` | The request failed on the network. |
| `canceled` | The run was canceled while the request was out. |

## Messages from the program

| `type` | Fields | When |
|---|---|---|
| `hello` | `protocol`: `1`; `formatVersion`: `1`; `id`: the manifest's `id`; `version`: the manifest's `version`; `capabilities`: `["read"]`, or `["read", "check"]` | The answer to the host's `hello`. |
| `fetch` | `id`: the program's text for the request, 1 to 64 bytes; `method`: `GET` or `POST`; `url`; `headers` (optional): a map of at most 32 text values; `body` (optional): text, for a `POST` only | Any time during a request, when no fetch is outstanding. |
| `check` | `ok`: `true` or `false`; `message` (optional): text, cut to 500 characters | The answer to a `check` request. |
| `header` | `source`, `termsVersion`, `terms`, `formatVersion`: all optional | Optional, during a `read`: restates the catalog header. |
| `product` | a catalog product line's fields (`format.md`) | During a `read`, one record. |
| `delete` | `itemID`: non-empty text | During a `read`: the source no longer lists this item. |
| `state` | `cursor`: text of at most 4,096 bytes | During a request: where the program got to. |
| `progress` | `done`: a whole number; `estimatedTotal` (optional) | During a request. |
| `problem` | `message`: text, cut to 500 characters | One record skipped, or anything the owner should read. |
| `error` | `kind`: `auth`, `rateLimited`, `unavailable`, `badRequest` or `internal`; `message`: text, cut to 500 characters; `fatal` (optional): `true` or `false`, default `false` | A request failed. |
| `done` | `count`: the `product` and `delete` messages sent; `complete`: `true` or `false`; `fetches`: the `response` and `fetchError` answers read | The end of a `read`. |

### `hello`

The program must answer with `protocol` 1 and `formatVersion` 1, its manifest's `id` and `version` exactly, and a `capabilities` list. A program that does not list `read` cannot be run; one that does not list `check` is not asked to check. A second `hello` ends the run.

### `fetch`

The program names the request with an `id` of its own and waits for the answer that carries the same `id`; only one fetch is outstanding at a time. The address and headers are checked as described under `fetchError`. The host sets `Host`, `Content-Length`, `Transfer-Encoding`, `Connection`, `Upgrade`, `TE`, `Trailer` and `Expect` itself; a header name is letters, digits and hyphens.

A `{key}` slot in the `url`, a header value or the `body` that names a setting the manifest declares is filled by the host after the request leaves the program: percent-encoded in the address, as written in a header or the body. This is how a program uses a secret it never sees: write `"Authorization": "Bearer {apiKey}"`. A brace that does not name a declared setting stays as written.

A run may ask for at most 10,000 fetches and read at most 2,000,000,000 bytes of answers; past either the host stops the run, incomplete. The host paces requests at the manifest's `requestsPerSecond` (at most 10); the time spent waiting and fetching does not count toward the program's silence limit.

### `header`

Optional. If it names a `source`, `termsVersion` or `terms`, each must equal what the host writes from the manifest (the manifest's own terms, not the owner's tightenings), or the run fails; a `formatVersion` other than 1 ends the run. The host writes the catalog file's header itself either way.

### `product`

The message's fields, apart from `type` and `id`, are one product line of the catalog format and are read as a catalog file's lines are. The host then:

- sets `source` to the manifest's `id`, whatever the program wrote;
- sets each offer's `seenAt` to the time the run started;
- skips the product, counting it invalid, when it does not read (a missing `itemID`, `name` or `pageURL`, an unknown top-level field, a size without a unit), when its `itemID` was already sent in this run, or when its `pageURL` is not a public `https` address;
- drops an `affiliateURL` that is not a public `https` address, and a photo or model whose address is not `https` on a declared host, keeping the product.

Nothing is guessed: a field the program does not send stays out.

### `delete`

Removes `itemID` from the snapshot. It counts toward `count` and toward the record limit like a product. An `itemID` already sent in the run, as a product or a delete, is counted invalid.

### `state`, `progress`, `problem`, `error`

Notes. `state`'s cursor is kept for the run but not saved between runs in version 1, so a `read`'s `state` is always `null`. `progress` is read and not shown. `problem` and `error` messages are shown to the owner, with secrets removed, at most 1,000 notes a run. An `error` with `fatal: true` ends the run. A run may send at most 10,000 `state`, `progress`, `problem` and `error` messages in all; past that the run fails, so report progress every few hundred records and not for each.

### `done`

Ends a read. After it the program must write nothing more, not even a second `done`, and must exit 0 once the host writes `shutdown`.

### Error kinds

An `error` message's `kind`:

| `kind` | Meaning |
|---|---|
| `auth` | The source refused the credentials. |
| `rateLimited` | The source asked the program to slow down. |
| `unavailable` | The source could not answer. |
| `badRequest` | The source refused a request as malformed. |
| `internal` | The program itself failed. |

## Limits and timeouts

| What | Limit |
|---|---|
| `hello` answered | 10 seconds |
| A `check` run's silence | 60 seconds between messages |
| A `read` run's silence | 120 seconds between messages, not counting time the host spends on the program's fetches |
| A run in all | the manifest's `program.maxRunSeconds`, at most 3,600 seconds |
| Records a run | the smaller of `read.limit` and the manifest's `network.maxRecords` (at most 1,000,000); the host cancels the run at the first `product` or `delete` message past that many |
| A line | 1 MiB |
| A response body | 512 KiB |
| Fetches a run | 10,000, and 2,000,000,000 bytes of answers |
| Notes a run | 10,000 `state`, `progress`, `problem` and `error` messages |

When the host ends a run, for a timeout, a cap, a protocol error, a fatal `error` or because the owner interrupted it, it writes `cancel` (giving that one line a second to be written), waits 5 seconds for the program to exit, sends SIGTERM to the program's process group, waits 5 seconds, sends SIGKILL, and ends every process the program started, including one that left the group. After `done` it writes `shutdown` and waits the same way; a program that needs a signal to exit after `shutdown` makes the run incomplete.

## Completion

A read run is **complete**, and its snapshot may drop products the source no longer lists, only when all of these hold:

- the program sent `done` with `complete: true`;
- `done`'s `count` equals the `product` and `delete` messages the host read, valid or not, and its `fetches` equals the answers the host sent;
- no protocol error, no fatal `error`, no timeout and no cap ended the run, and the owner gave no `--limit`;
- the program exited 0 after `shutdown`, without a signal;
- at most half the records it sent were invalid.

Otherwise the run is **incomplete**: the valid records it sent are kept and merged with the last snapshot, and nothing is dropped. A run that sent no valid product and no delete writes nothing. A `check` run never writes a catalog file.

## The sandbox

The program runs under macOS's `sandbox-exec` with a profile the host writes for each run, in its own process group:

- **Files.** It may read and execute its own installed folder (read-only, owned by the host), `/bin`, `/usr/bin`, `/usr/lib` and `/usr/libexec`, and its interpreter's Homebrew keg when it has one; it may see the names, not the contents, of the folders above those. It may write only a fresh scratch folder, which is its working directory and `TMPDIR` and is deleted after the run, and `/dev/null`.
- **Network.** None. Every request goes through `fetch`.
- **Environment.** `PATH=/usr/bin:/bin`, `LANG`, `TMPDIR` and `DRAWING_ROOM_PLUGIN=1`; no `HOME` and nothing else. No file descriptor but its standard input, output and error.
- **Limits.** 600 seconds of CPU, 64 MiB for any file, 64 open files, 1 GiB of resident memory across its processes, 512 MiB and 100,000 entries of scratch space. Passing the memory or scratch limit ends the run.
- **Interpreter.** A script's interpreter must really be in `/bin`, `/usr/bin` or a Homebrew keg (`/opt/homebrew/Cellar/<formula>/<version>/` or `/usr/local/Cellar/...`). A compiled program must be a Mach-O file that `codesign --verify --strict` accepts, at least ad hoc.

If the sandbox is not available on the Mac, the host refuses to install, check or run a program plugin; there is no unconfined fallback.

## What a program can and cannot learn

A program learns:

- what its `read` or `check` request says: the non-secret settings' values, whether each secret is set, the record limit and whether the run is offline;
- the responses to its own fetches, with every secret removed;
- what `system.sb`, the base macOS sandbox profile, lets every process read: the machine's host name, the account name and home folder path, `/private/etc/passwd`, and some system services;
- the contents of its own folder and of the system folders listed above.

A program cannot learn:

- any secret's value, even one it uses in a request;
- the owner's house, rooms, layouts, pieces or other plugins, or their settings;
- the Keychain, the owner's home folder's contents, or any file outside the folders above;
- anything on the network but the answers to its fetches, which reach only the hosts the owner accepted.

A program can send what it learns, and the non-secret settings, to a declared host in a fetch, since that is its one channel. It can also lie about its terms; the host believes the manifest the owner accepted.

## Versioning

The host lists the protocol versions it speaks in its `hello` and the program names one. This document is version 1, the only version. A later version will be listed beside 1 for as long as the host still speaks 1; a program that speaks no version the host lists is refused with a message, and nothing runs.

## License

This document is under the Apache License 2.0 (`LICENSE`), as the rest of `docs/plugins/` is (decision 929).
