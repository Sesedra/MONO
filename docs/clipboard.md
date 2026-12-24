# MONO Clipboard

A clipboard history stored on this Mac. It records what you copy, lets you find it again and puts it back on the pasteboard. It does not paste into other applications, and the Accessibility permission that MONO Windows asks for from iteration 03 does not change that (decision D19, see [Never pastes](#never-pastes)). Choosing an item copies it; you paste with ⌘V.

Status of this document: everything described is implemented and covered by unit tests unless a line says otherwise. The section [Not verified](#not-verified) lists what only a person at the keyboard can confirm. Known limits are said where they apply.

## Layout

| File (`Sources/MonoClipboard/`) | Role |
| --- | --- |
| `Pasteboard.swift` | `PasteboardAccessing` protocol, `SystemPasteboard` (the only code that touches `NSPasteboard`), type names and markers |
| `PasteboardReader.swift` | Pasteboard to one `ClipboardContent`, or a reason to skip. Privacy checks first |
| `ContentDetection.swift` | Pure functions: colours, links, sensitive-content heuristics |
| `ClipboardMonitor.swift` | The adaptive `changeCount` poll and the timer abstraction |
| `ClipboardStore.swift` | SQLite + FTS5 + blob folder, retention, deadlines, storage health, deletion checked byte by byte in its own files |
| `ClipboardService.swift` | The running module: capture pipeline, pause, events, activities, panel |
| `ClipboardModule.swift` | `ClipboardModule` (lifecycle, shortcut, actions) and `ClipboardHandle` (the facade) |
| `ClipboardSettings.swift` | Persisted, observable preferences |
| `ClipboardPanel*.swift` | History panel: model (testable, no AppKit view), views, window controller |

The settings pane is `Sources/MonoApp/ClipboardPane.swift`. The benchmark tool is `Sources/MonoClipboardBench/`.

## Capture

### The poll, and why it is the one poll in MONO

macOS has no notification for pasteboard changes. The only public mechanism is to read `NSPasteboard.changeCount` and compare. `ClipboardMonitor` does that and nothing else on a tick: one integer read, plus one call to `CGEventSource.secondsSinceLastEventType` (a public counter that needs no permission and reveals nothing about what was typed).

| State | Interval | Leeway | Reason |
| --- | --- | --- | --- |
| User active (an input event in the last 60 s) | 0.5 s | 0.1 s | A copy shows up in the history within about half a second. Two different copies less than 0.5 s apart are rare; when it happens only the second is seen |
| User idle for 60 s or more | 3 s | 1 s | Nobody is copying. Only scripts or Universal Clipboard change the pasteboard. The first tick after the user returns goes back to 0.5 s, so the worst case is one copy noticed up to 3 s late |
| Module off, capture paused, or system asleep (`suspend`) | no timer | | Nothing runs. Tested: no live timer after `stop`, `suspend` or pause |

The timer is a dispatch source on the main queue, re-armed only when the interval changes. Leeway lets the system coalesce the wake-up with others. Its cost on the real app has not been measured separately.

Two rules about what the monitor refuses to see:

- **What was on the pasteboard before capture started is not captured.** Starting the module or ending a pause adopts the current change count. You may have copied a password a minute before switching Clipboard on.
- **What is copied during a pause is never added later**, for the same reason.

After system sleep the previous count is kept, so a copy made just before the lid closed is captured on wake.

### Kinds

One pasteboard change becomes at most one item. Order of decision:

1. **File** when a file URL is present. Finder also publishes the name as text and the icon as an image; the reference is what was copied. Paths only are stored, with a trailing `/` for folders, as one JSON array per item (a path may contain any character, a line break included). The file is never opened, copied, or even looked up: the row's icon comes from the file extension.
2. **Image** when an image type is present and there is no text, or the text is only a URL (browsers add the image's address). Text wins otherwise, because office applications attach a picture of the selection to copied text. PNG, JPEG, HEIC and GIF are stored untouched; uncompressed TIFF is re-encoded as PNG.
3. **Colour** when the whole text is `#RGB`, `#RGBA`, `#RRGGBB`, `#RRGGBBAA`, `rgb()`, `rgba()`, `hsl()` or `hsla()`. `#123` is not a colour (it is usually an issue number): three- and four-digit forms need a letter or must be a grey. The original text is what gets copied back; the normalised hex is published as `ClipboardDidDetectColorEvent`.
4. **Link** when the whole text is one URL (`scheme://host…`, `mailto:`, `www.`).
5. **Text** otherwise. RTF and HTML versions are kept next to the plain text when each is 256 KB or less and "Keep formatting" is on.

Copying something already in the history moves it to the top (SHA-256 of the content, unique index) instead of adding a row.

### No capture loop

When MONO writes an item back it adds a private type, `studio.sedra.mono.clipboard.own-write`, and tells the monitor the new change count in the same synchronous step. Either mechanism alone prevents the loop; both are tested.

### What leaves the module

For each stored item: `ClipboardDidCaptureEvent(itemID, kind)` on the event bus (also when an existing item moves to the top), and, if "Show Copied on the Island" is on, a low-priority `ActivityRequest` with the kind's symbol, the title "Copied" and the coalescing key `clipboard.copy`. Neither carries content. Nothing is published for skipped content.

Logs contain kinds, reasons and counts. Never content, never sizes of skipped content.

## Privacy

### What is never recorded

| Rule | Detail |
| --- | --- |
| Markers from [nspasteboard.org](http://nspasteboard.org) | `org.nspasteboard.ConcealedType`, `TransientType`, `AutoGeneratedType`, and four older application-specific markers. Checked from type names alone: the content is not read |
| Excluded applications | By bundle identifier. Defaults: 1Password (7 and 8), Apple Passwords, Keychain Access, Bitwarden, Dashlane, LastPass, Strongbox, Enpass, Proton Pass, KeePassXC. Editable in MONO Control. The identifiers were written from memory and not checked against installed copies of each application |
| Likely secrets | See below. On by default |
| One-time codes, when the setting says "never record" | See [One-time codes](#one-time-codes). By default they are recorded and removed after five minutes instead |
| Kinds switched off | Per kind |
| Oversized content | Text over 512 KB, images over 8 MB once encoded (both configurable). Skipped, never truncated |
| Refused by macOS | When System Settings ▸ Privacy & Security ▸ Paste from Other Apps says Deny or Ask for MONO (`NSPasteboard.accessBehavior`, macOS 15.4+), MONO does not read and says so in the panel and the settings pane. "Ask" is treated like "Deny" because reading would raise a system prompt on every copy |

Skipped content is not stored anywhere, not even temporarily on disk.

### Source attribution is a guess

MONO attributes a copy to the frontmost application at the moment the poll notices the change (`NSWorkspace.frontmostApplication`), unless the content carries `org.nspasteboard.source`. This is wrong when a background process writes the pasteboard, when you switch application within half a second of copying, and for menu bar utilities that never become frontmost. The exclusion list inherits those errors. An excluded password manager that copies while another application is in front is not excluded; its Concealed marker, if it sets one, still is honoured.

### Sensitive-content heuristics

"Conservative" means few false alarms, not completeness. A refused copy is dropped without a trace in the history: that is the cost of every false alarm, and it is why each rule below targets a shape that ordinary text almost never has. The filter is one setting ("Skip likely secrets", on by default).

| Rule | Matches | Known to miss (false negatives) | Wrongly refuses (false positives) |
| --- | --- | --- | --- |
| Private key | `-----BEGIN … PRIVATE KEY` anywhere in the text, in any block (PEM, OpenSSH, PGP) | A key in another container (PuTTY `.ppk`, JWK); a key written in hexadecimal | None known. Certificates and public keys pass |
| Card number, alone | The whole text is 13 to 19 digits (spaces or dashes allowed), first digit 2 to 6, valid Luhn sum | Cards starting with another digit | Any other number of that length that passes the checksum: one in ten. `2023 2024 2025 2026` is one |
| Card number in a text (iteration 03) | The same number standing on its own inside a longer text, written the way cards are: unbroken, in groups of four with a shorter last group, or 4-6-5 | A number glued to another (`2024 4111 1111 1111 1111`), other groupings, a number attached to letters | A whole paragraph is dropped because it holds such a number: one in ten of the 13- to 19-digit numbers starting with 2 to 6 (a SIRET, a reference). Measured on 2 000 generated sentences: under 12 % of those that hold one |
| Known token shapes | AWS access key IDs, GitHub and GitLab tokens, Slack tokens, Stripe keys, `sk-…` API keys, Google API keys, npm tokens, JSON Web Tokens, `Authorization: Bearer/Basic` headers, anywhere in the text | Any issuer not listed; a token cut by a line break | Documentation that shows a realistic example |
| `sk-…` (narrowed in iteration 03) | Now only when `sk-` does not continue a hyphenated name and what follows holds a digit | A key with no digit (none known) | The CSS name `--sk-skeleton-loading-pulse-animation`, refused in iteration 02, passes |
| AWS secret key with its name (iteration 03) | `aws_secret_access_key`, `SecretAccessKey` and variants, then `=` or `:`, then exactly 40 base64 characters | The 40 characters copied alone: they look like nothing in particular | None known |
| Slack webhook (iteration 03) | `https://hooks.slack.com/services|workflows|triggers/` followed by 20 characters or more | Webhooks of other services | None known: the URL is the credential |
| Bare `Bearer` token (iteration 03) | `Bearer` or `bearer`, white space, 24 characters or more of the token alphabet holding at least a letter and a digit | Tokens under 24 characters or without a digit | A realistic example in documentation. `Bearer <token>` and `Bearer YOUR_ACCESS_TOKEN` pass |
| Credential in a URL query (iteration 03) | `?` or `&`, then `api_key`, `access_token`, `auth_token`, `client_secret`, `secret_key` or `private_key` with 16 characters or more, or `password`, `passwd`, `pwd` with 8 or more; the value must mix letters and digits | `token=`, `key=`, `sig=`, `signature=`: they are in every share link, so they are not rules. Pre-signed download links therefore pass | A link you meant to keep whose query uses one of those names: it is dropped. It is also a credential for whoever holds it |
| URL with a password | `scheme://user:password@host` | A password containing `/` or `@` unencoded | None known. `ssh://git@host` and ports pass |
| Random token | The whole text is 32 to 512 characters of the base64 alphabet mixing upper case, lower case and digits, with character entropy ≥ 4.2 bits and a class change on at least half of its neighbouring characters | Under 32 characters; hexadecimal; with punctuation; about a tenth of random 32-character tokens | A random identifier that is not a secret (a session id copied from a log) |
| Google Drive identifier (exception, iteration 03) | 33 or 44 characters of the URL-safe alphabet starting with `1`, copied alone, are **not** taken for a random token | A random secret of exactly one of those lengths that starts with `1` (one in 64) now passes | The Drive identifier refused in iteration 02 passes |

The random-token rule, simulated on 20 000 generated strings per length: it catches 90 % of random base62 strings of 32 characters, 93 % at 40 and 97 % at 64 (93 to 99 % for base64url). The long identifiers in the test suite pass. The thresholds trade a tenth of short random tokens for not eating long names.

Decided, not filtered:

- **IBAN and other account numbers.** They identify, they do not authenticate, and copying one to pay someone is the reason to copy it.
- **A private key in hexadecimal.** Sixty-four hexadecimal characters are a SHA-256 digest to any rule; with `0x` in front, a transaction hash.
- **Passwords.** `hunter2` has no shape. Only the source application's markers or the exclusion list can keep one out.

Every rule runs in time proportional to the text: no pattern has nested repetition, each starts with a literal, and the two scans written by hand (URL passwords, card numbers) visit each byte once. The tests feed each rule 27 inputs built against it (the longest near-match, repeated) at 32 KB, 128 KB, 512 KB and 2 MB, and bound both the time and its growth. Detection still runs on the main thread: about 50 ms for the largest text accepted by default, in a debug build (QA-C13 in the registry).

The lists of known misses and known false alarms are kept as tests (`documentedFalseNegatives`, `documentedFalsePositives`): a rule that starts catching one of the first, or stops refusing one of the second, fails a test and forces this table to be updated.

### One-time codes

Can a verification code be recognised without the message around it? The question was studied in iteration 03 on a labelled synthetic corpus, because no real one exists that MONO could use (it would be a collection of people's clipboards).

**The corpus** (`OneTimeCodeCorpus` in the tests, deterministic). 20 000 "ordinary number" copies in fourteen categories with assumed shares: order and invoice numbers 14 %, whole numbers 12 %, formatted amounts 10 %, phone numbers 10 %, identifiers and ports 10 %, five-digit postcodes 8 %, values with a unit 7 %, years 6 %, long identifiers (SIREN, SIRET, EAN, tracking) 6 %, PINs and door codes 5 %, dates 4 %, other 4 %, four-digit postcodes 2 %, times 2 %. And 5 000 codes copied alone: six digits 62 %, `123 456` 8 %, `123-456` 4 %, four digits 8 %, five 4 %, seven 2 %, eight 5 %, `1234 5678` 1 %, `G-123456` 2 %, letters and digits 4 %. **These shares are assumptions.** The rates below are exact for this corpus and indicative for real use; what does not depend on the shares is the ranking of the rules and where the false positives come from.

| Rule, on a text copied alone | Codes caught | Ordinary numbers taken for codes |
| --- | --- | --- |
| 4 to 8 digits | 81.5 % | 40.3 % |
| 4 to 8 digits, plus `123 456`, `123-456`, `1234 5678`, `G-123456` | 96.4 % | 41.8 % |
| 5 to 8 digits | 73.4 % | 23.6 % |
| 6 to 8 digits | 69.7 % | 11.6 % |
| 6 to 8 digits, plus the grouped forms and `G-` | 84.6 % | 13.1 % |
| 6 digits | 62.2 % | 5.3 % |
| **6 digits, `123 456`, `123-456`, `G-123456` (shipped)** | **76.1 %** | **6.8 %** |

Where the shipped rule's false positives come from, in this corpus: six-digit dates such as `231226` (25.9 % of the dates), six-digit door codes (23.0 % of the PINs), six-figure amounts typed with an ordinary space, `123 456` (14.7 % of the formatted amounts), six-digit whole numbers (10.1 %), identifiers (7.8 %) and order numbers (7.6 %). Years, postcodes, times, phone numbers, long identifiers and anything with a unit or a currency sign: none.

Seven and eight digits were left out for what they cost: adding them catches 8.5 points more codes and takes 6.3 points more ordinary numbers, eight-digit dates (`20261223`) first among them.

What the other signals are worth:

- **The source application.** A number copied while Messages or an authenticator is in front is far more likely a code. But attribution is a guess (see above): a code that arrives through Universal Clipboard, through a notification's Copy button or in a browser tab is attributed to whatever is in front. The desktop authenticators people use are mostly the password managers already on the exclusion list. And MONO would have to ship bundle identifiers written from memory. Not used.
- **The `org.nspasteboard` markers.** They are the right mechanism and are honoured first, without reading the content. They only help with applications that set them.
- **The message around the code.** When the whole message is copied, the phrase is the signal: "verification code", "code de vérification", "Bestätigungscode" and about forty others in six languages, in a text of 320 bytes or less holding exactly one group of four to eight digits. On 1 000 generated verification messages and 1 000 ordinary messages with a number ("Order 482913 has shipped", "Code postal 75011", "Error code 4821"): 1 000 recognised, 0 false alarms. The templates are mine; a wording not in the list is missed.

**Decision.** The best rule still takes one ordinary number in fifteen for a code. If it skipped, those copies would be dropped in silence. So the default does not skip: it gives the item a **deadline**.

| Setting `clipboard.oneTimeCodes` | What happens to a text that is six digits (or `123 456`, `123-456`, `G-123456`) or a short verification message |
| --- | --- |
| `expire` (default) | Recorded like any text, usable at once, then removed by itself after `clipboard.oneTimeCodeMinutes` (default 5, bounded to 1…60). The row, its index entries and the log go the way a deleted item's do |
| `skip` | Never recorded. Counted with the other skipped secrets |
| `keep` | Recorded like any text. The behaviour of iteration 02 |

- The setting is independent of "Skip likely secrets".
- Copying the same code again moves the deadline. Making the item a favourite cancels it for good. An item that was recorded without a deadline never gets one by being copied again.
- The cost of a false positive is therefore: an ordinary six-digit number disappears from the history five minutes after it was copied, unless it was made a favourite. Nothing is dropped at the moment of the copy.
- The deadline is enforced by the store: a one-shot timer per item (on the continuous clock, so a deadline that passes during sleep is honoured at wake), a check at every listing (an item past its deadline is never returned), at every pruning, and when the store opens. If MONO is not running at the deadline, the item stays on disk until MONO next starts.
- Four- and five-digit codes copied alone are recorded as ordinary text. So are codes made of letters and digits.
- **Not done yet** (registry, QA3-07 and QA3-08): the setting has no control in MONO Control; rows do not show that they will disappear; with "Show latest item preview on the Island" on, the Island can show the code like any other text; the Island's summary is refreshed at the next capture, not at the deadline.

### Pause

Instant, from the panel, the settings pane, the `clipboard.togglePause` action or the facade. Optional automatic resume (5 minutes, 15 minutes, 1 hour). The pause is persisted: it survives a relaunch, and a timed pause that ended while MONO was off or the Mac asleep is lifted at the next start or wake.

### Retention

| Limit | Default | Choices |
| --- | --- | --- |
| Items | 500 | 100 to 5 000 |
| Age (since last use) | 30 days | 1 day to 1 year, or never |
| Largest image | 8 MB | 2 to 50 MB |
| Largest text | 512 KB | 64 KB to 2 MB |
| Total content | 250 MB | 100 MB to 1 GB |

Favourites are exempt from all automatic pruning and do not count towards the limits. Pruning runs at start, after each capture, on wake, when the panel opens and when a limit changes. There is no dedicated timer, so with MONO running untouched for days an item can outlive its maximum age until one of those moments (QA3-29 in the registry). Items with a deadline (one-time codes) are the exception: the store removes each at its own time.

### What deleting guarantees, and what it does not

Deleting is checked in MONO's own files: the tests write marker strings, delete, then read every byte of the folder (database, log, shared-memory file, image folder) looking for the markers and for the lower-cased tails the index would hold, after checking that the same scan finds them before deletion. That is the whole extent of the guarantee. **MONO does not securely erase anything from the disk, and no wording in MONO should suggest it does.**

What each action does to each place content can be:

| Where content is | Delete one item | Clear history (Clipboard on) | Clear history (Clipboard off) | Turn Clipboard off | Erase all local data |
| --- | --- | --- | --- | --- | --- |
| Rows: text, preview, RTF and HTML, paths, source | Row removed; `secure_delete` overwrites its cells and any page it frees with zeros, in place | All rows removed, then the file is rebuilt (`VACUUM`) at its empty size | File unlinked | Kept | Folder unlinked |
| Full-text index (FTS5 shadow tables) | The item's tokens are removed from the index's segments (FTS5 `secure-delete`) instead of being marked deleted | Emptied (`delete-all`), then rebuilt with the file | Unlinked with the file | Kept | Unlinked |
| Free pages inside the database | Stay in the file, zeroed. The file does not shrink | None left after `VACUUM` | — | — | — |
| Write-ahead log (`-wal`) | Folded into the database and truncated to zero bytes (`wal_checkpoint(TRUNCATE)`) after every deletion | Same, before and after `VACUUM` | Unlinked | Folded back and left empty; the file itself stays | Unlinked |
| Shared-memory file (`-shm`) | Never holds content: it is an index of the log | Same | Unlinked | Stays | Unlinked |
| Rollback journal (`-journal`) | Not used: the store runs in write-ahead mode | Not used | Unlinked if one is there | — | Unlinked |
| Image and thumbnail files | Unlinked | Every file of the image folder unlinked, files no row knew included | Folder unlinked | Kept | Unlinked |
| SQLite temporary files | See below | See below | — | — | — |
| MONO's memory | Row leaves the panel and the Island summary; SQLite's page cache and freed strings are not scrubbed | Summaries, panel list and thumbnail cache emptied; same remark | Summaries reset | Summaries dropped | The process is relaunched |
| The system pasteboard | Untouched: it still holds the last thing copied | Untouched | Untouched | Untouched | Untouched |

What each mechanism really does:

- **`PRAGMA secure_delete = ON`** makes SQLite write zeros over deleted cell content and over pages it frees. It overwrites *in the file*: the same file offsets get new bytes. It says nothing about which physical blocks hold them.
- **`wal_checkpoint(TRUNCATE)`** copies the log's pages into the database, then cuts the log to zero length. The log held earlier images of the modified pages, the deleted content among them. Truncation gives those blocks back to the file system; it does not overwrite them.
- **`VACUUM`** (clear only) writes a compact copy of what is left and replaces the database's content with it. After a clear nothing is left, so the copy is an empty schema. The pages the file gives up are released, not overwritten.
- **Unlinking** (image files, and every file when Clipboard is off or all data is erased) removes the name. The blocks are released, not overwritten.
- **Temporary files.** The store sets `temp_store = MEMORY`, so sorts and the copy `VACUUM` builds stay in memory. One kind of temporary file is not covered by that setting: a *statement journal* larger than 64 KB is spilled to an anonymous file in the per-user temporary folder, unlinked as soon as it is created. SQLite needs one only for a statement inside a wider transaction; deleting items runs as a single statement on its own for that reason, and "clear" runs inside a transaction, so it may spill page images of what it is deleting. This paragraph is from SQLite's documentation and source, not from an observation: such a file has no name to look for.
- **Orphans.** An image whose row could not be committed is removed at once, and any file of the image folder that no row points at is removed when the store opens (a crash between the two writes, a deletion whose file removal failed).

The limits, without softening:

- **An SSD with APFS does not overwrite in place.** APFS is copy-on-write and the drive remaps blocks: writing zeros to a file offset, truncating a file or unlinking it does not erase the blocks that held the previous content. They become free and are reused, and trimmed, when the system decides. Until then they hold the data. MONO cannot see, time or force any of that.
- **Snapshots keep everything.** An APFS local snapshot (Time Machine makes them hourly on many Macs) taken while an item existed keeps the folder as it was, deleted items included, until the snapshot expires. MONO sets `isExcludedFromBackup` on the folder; that excludes it from the backup copy, not from a volume snapshot.
- **Backups.** Backups made before the deletion, backup tools that ignore the exclusion flag, disk images and clones keep their copy.
- **Other holders of the same content.** Universal Clipboard may have sent a copy to your other devices before MONO saw it. Any other clipboard manager, and any process that read the pasteboard, has its own copy. The application you copied from still has the original.
- **Memory and swap.** What MONO held in memory may have been paged out; swap is encrypted by macOS, not scrubbed by MONO.
- **The history is not encrypted by MONO.** It is plain SQLite and plain image files. Protection at rest is FileVault's and nothing else's: with FileVault off, anyone with the disk reads the history, deleted-but-not-yet-reused blocks included. Check it in System Settings ▸ Privacy & Security ▸ FileVault. While you are logged in, FileVault does not separate processes: the folder's permissions (`0700`, files `0600`) keep other accounts out, and any process running as you can read the file, as it can read the live pasteboard.

So, in one sentence each: *delete* removes an item from MONO's history and from the bytes of MONO's files; *clear* does the same for everything and compacts the database; *turning Clipboard off* erases nothing; *Erase all local data* unlinks the folder and zeroes nothing; and none of them reaches the previous blocks on the disk, a snapshot or a backup.

Turning Clipboard off stops capture and keeps the history. Clear it first if you want it gone from MONO.

### At rest

- Folder `0700`, database and images `0600`: other accounts on this Mac cannot read them. The folder's mode is put back at every opening.
- The folder is flagged `isExcludedFromBackup`, which Time Machine's backups honour. Local snapshots do not (see above).
- **Not encrypted by MONO.** The system SQLite has no encryption and MONO takes no third-party dependency. FileVault is the only protection at rest, and it is the user's to turn on. Changing this is a product decision.

### Never pastes

Decision D19. MONO Windows asks for the Accessibility permission (when the user first places a window). macOS grants that permission to the application, not to a module: once given, any code in MONO could post a ⌘V or drive the front application. Clipboard must not, and must not start to because the permission happens to be there.

- Clipboard writes an item to the pasteboard (`PasteboardAccessing.write`) and stops. The protocol has no other way out.
- No file of Clipboard posts an event, uses the Accessibility API, sends an Apple event, reads a permission, or imports the modules that could; `MonoClipboard` does not depend on `MonoPermissions`, `MonoWindows` or `MonoShortcuts` in `Package.swift`.
- Granting Accessibility changes nothing in Clipboard's behaviour: it never asks what the status is.
- If pasting into the front application is ever built, it must be behind its own preference, `clipboard.pastesIntoFrontmostApp`, off by default, with its own explanation in the UI. Having the permission for Windows is not consent to that.

`ClipboardPasteBoundaryQATests` holds the checks: a scan of the sources for the sixteen kinds of call it would take (and a test that the scan sees them), the protocol's list of requirements, the package dependencies, the module's actions, and a run with every permission granted. The scan fails as soon as one of those calls appears without that preference. It looks at Clipboard's own files. Since the review of Command and Windows (iteration 03, wave 2) a second test looks at every file of the application: `NoSyntheticInputQATests` in `Tests/MonoAppTests/SourceRulesQATests.swift` fails if any target contains a call that posts an event, performs an accessibility action or drives another application's keyboard, and `ModuleBoundaryQATests` fails if anything outside Clipboard's files reads the history. **Clipboard never pastes into other applications, whatever permissions MONO holds**: with MONO Windows allowed in Accessibility, choosing an item still only writes it to the pasteboard.

### What cannot be guaranteed

- **Applications that do not mark secrets.** A terminal, a web page or a chat window showing a password copies it as ordinary text. Only the heuristics stand in the way.
- **Attribution errors**, described above.
- **Universal Clipboard.** What you copy may already have been sent to your other devices by the system before MONO sees it, and what arrives from them is captured like any copy, attributed to whatever is in front. MONO controls neither.
- **Other clipboard managers** and any process reading the pasteboard at the same time.
- **Erasure from the disk, snapshots and backups**: see [What deleting guarantees, and what it does not](#what-deleting-guarantees-and-what-it-does-not).
- **The Island.** With "Show latest item preview on the Island" on, an excerpt is visible to anyone looking at the screen and in screen recordings. It is off by default.

## Storage and search

`<directory>/clipboard.sqlite` plus `<directory>/blobs/`. The directory is injected (`ClipboardHandle(storageDirectory:)`); the app passes `~/Library/Application Support/MONO/Clipboard`. Tests and tools pass temporary folders.

- Table `items`: kind, content hash, full text, a 240-character single-line `preview`, kind-specific `detail`, sizes, source, `created_at`, `used_at`, `favourite`, and since schema 2 `file_list` (the paths of a file item, as a JSON array) and `expires_at` (a deadline, for one-time codes). Table `rich` holds RTF and HTML. Schema versions go through `SQLiteDatabase.migrate`.
- **Schema 2 (iteration 03).** Schema 1 kept the paths of a file item joined with line breaks in `text` and split them again to write them back, so a file whose name contains a line break came back as two paths (QA-C7). The migration adds the column and converts every existing file row with the rule that read it until now, in one transaction: each row gives back exactly the paths it gave before. A name with a line break that schema 1 had already split cannot be rejoined. `text` is unchanged: it is what the index and the previews read. Going back is possible (read in the code, not tested with a 0.2.0 build): 0.2.0 ignores the two new columns, the file rows it writes have no list and are read through the old rule when 0.3.0 opens the history again, and it does not enforce deadlines.
- `items_fts`: FTS5, external content, `unicode61 remove_diacritics 2`, prefix indexes for 2, 3 and 4 characters, kept in sync by triggers. A query is split on spaces; every word must match as a prefix; accents and case are ignored; the source application's name is searchable. It is not a substring search: `eral` does not find `general`. Queries made only of punctuation fall back to `LIKE` on the preview.
- Lists read the preview, never the full text. Pages are fetched by keyset (`used_at`, `id`), 50 rows at a time, as the selection approaches the end.
- Images: one file per image plus a 256-pixel PNG thumbnail. Thumbnails load when a row appears and sit in an `NSCache` of 120 entries, emptied when the panel closes.

### When the storage fails

A store that cannot be written must not look like a history that records (QA-C8).

- **At opening.** SQLite opens a write-protected file read-only without an error. The store therefore takes the write lock once when it opens, and checks the image folder: a read-only file, folder or volume fails the opening with `ClipboardStoreError.readOnly`, a file that is not a database with `.damaged`, a folder that cannot be created with `.storageUnavailable`, a full disk with `.diskFull`, a file written by a newer MONO with `.newerVersion` (nothing in the folder is then changed or removed). The module then does not start; MONO Control shows "Could not start" with the message. No message quotes a path.
- **While running.** `ClipboardStore.health` (`healthy`, `readOnly`, `diskFull`, `failing`) follows the outcome of every write; `setHealthObserver` is told at each change (once, not once per failed copy); `insert` throws one of `ClipboardStoreError`'s cases; `recheckHealth()` tries the write lock again. A copy refused for what it is (too large, not an image, empty) does not change the health.
- **Not done yet** (registry, QA3-06): `ClipboardService` logs the failed capture and announces nothing, which is right, but neither `ClipboardHandle` nor the panel nor the settings pane shows that captures are failing.

### Measurements

`swift run -c release MonoClipboardBench <folder> [--counts 100,1000,10000]` seeds `<folder>/items-<N>` with synthetic items (62 % text of three length classes, 15 % links, 8 % colours, 10 % files, 5 % generated 320×200 images) and times the store. One run on the development Mac (8 GB, Apple silicon, macOS 27.2.1, release build, other compilations running at the same time):

| | 100 items | 1 000 items | 10 000 items |
| --- | --- | --- | --- |
| Insert, text/link/colour/file | 0.33 ms each | 0.31 ms each | 0.67 ms each |
| Insert, image (with thumbnail) | 6.9 ms each | 4.7 ms each | 8.2 ms each |
| Insert, overall | 1 083 items/s | 1 911 items/s | 953 items/s |
| Open the store | 0.8 ms | 1.1 ms | 2.5 ms |
| First page (50 rows), first call | 0.29 ms | 0.25 ms | 0.66 ms |
| First page, p50 / p95 | 0.17 / 0.20 ms | 0.19 / 0.26 ms | 0.29 / 0.47 ms |
| Next pages, p50 / p95 | 0.16 / 0.23 ms | 0.23 / 0.42 ms | 0.45 / 0.51 ms |
| Search (400 queries), p50 / p95 / max | 0.11 / 0.15 / 0.95 ms | 0.43 / 0.76 / 1.39 ms | 4.5 / 11.9 / 63.8 ms |
| Folder on disk | 0.47 MB | 2.7 MB | 27.8 MB |
| Process footprint after the run | 6.6 MB | 8.0 MB | 7.1 MB |

Reading them: these time the store, not the panel. "First call" follows a close and reopen in the same process, so the file was still in the system cache; it is not a cold-boot number. The footprint is that of the benchmark process, which has no UI. The slowest searches at 10 000 items are two-letter prefixes that match most of the history. Panel rendering and the footprint inside MONO have not been measured on the real app.

## Interface

A floating panel (`MonoFloatingPanel`, `allowsKeyStatus = true`): it takes the keyboard without making MONO the active application, opens centred in the upper part of the screen under the pointer, and closes when it loses key status.

| Key | Action |
| --- | --- |
| Typing | Search (the field has the focus on open) |
| ↑ ↓, ⌃P ⌃N | Move the selection |
| ↩ | Copy the selected item and close |
| ⌘1 … ⌘9 | Copy the nth visible item and close (by key position, so it works on AZERTY) |
| ⌘D | Add to or remove from favourites |
| ⌘⌫ | Delete the selected item |
| ⇥ / ⇧⇥ | Next / previous filter (All, Favourites, Text, Links, Images, Files, Colours) |
| ⌘P | Pause or resume the capture (also the Resume of the banner) |
| esc | Empty the search if there is one, otherwise close |

⌘⌫ deletes the item even while the search field has text, where a text field would normally delete to the start of the line. The panel is transient and its query is reset at every opening, so clearing the field by hand is rare, and deleting the item you just searched for is the flow that matters for privacy. Deletion is immediate and cannot be undone.

Keys are intercepted in the panel's `sendEvent` before the search field sees them, and mapped by `ClipboardPanelKey`, which is unit-tested without a window. Rows are also clickable and have a context menu.

VoiceOver: each row is one element labelled with its kind, content, context and favourite state, with Copy as the default action and "Add to Favourites" and "Delete" as named actions.

Global shortcut: ⌃⌥V (key code 9), registered through `context.shortcuts` as `clipboard.showHistory`, so it appears in MONO Control ▸ Shortcuts by itself.

Actions on `context.actions`: `clipboard.showHistory`, `clipboard.togglePause`, `clipboard.clear`. The last one asks for confirmation in an alert before erasing, because actions are reachable from `mono://action/<id>`.

## For the app shell

```swift
// AppServices
let clipboardSettings = ClipboardSettings(store: preferences)
let clipboard = ClipboardHandle(
    storageDirectory: locations.applicationSupport.appendingPathComponent("Clipboard", isDirectory: true),
    settings: clipboardSettings
)
modules.register(ModuleCatalog.clipboard) {   // availability must be .available
    ClipboardModule(settings: clipboardSettings, handle: clipboard) {
        .live(motion: { settings.motion }, transparency: { settings.transparency })
    }
}
```

The store's part of two contracts is waiting for the service (QA3-06 and QA3-07): `store.setHealthObserver` / `store.health` to show a failing storage, and `store.setExpiryObserver` / `ClipboardItem.expiresAt` to refresh summaries and mark items that will remove themselves.

`ClipboardHandle` (observable, main actor) is what an Island widget reads: `isRunning`, `isPaused`, `pausedUntil`, `availability`, `itemCount`, `latest` (kind and time always; `preview` only when the user enabled it), `recent` (up to ten items, kept current), `revision`. Commands: `recentItems(limit:)`, `copy(_:)`, `setFavourite(_:_:)`, `delete(_:)`, `clear()`, `togglePanel()`, `showPanel()`, `setPaused(_:for:)`, `togglePause()`, `storageByteCount()`.

Settings pane: `ClipboardPane(settings:clipboard:) { /* enable row, failure state, shortcut row */ }`.

## Tests

`Tests/MonoClipboardTests/`, Swift Testing, 204 tests in 22 suites. They use a fake pasteboard, a hand-fired scheduler and temporary folders. Three tests exercise `SystemPasteboard` against a private, uniquely named `NSPasteboard` created and released by the test. No test reads or writes the general pasteboard.

Added in iteration 03, all in `*QATests.swift` files:

| Suite | What it asserts |
| --- | --- |
| `ClipboardStorageQATests` | File lists with any character in a path; the migration of schema 1 rows; images never left without a row; a history that cannot be written does not open; health follows writes |
| `SQLiteWriteAccessQATests` | A write-protected database is detected; a migration's transform is transactional |
| `ClipboardErasureQATests` | What delete, clear, turning off and erasing leave in each file |
| `OneTimeCodeCorpusQATests` | The measured rates quoted above (it fails if they drift by more than a point) |
| `OneTimeCodeDetectorQATests`, `OneTimeCodeBehaviourQATests` | The rule; the three settings through the reader, the store and the running module; deadlines |
| `ClipboardPasteBoundaryQATests` | Decision D19 |
| In `ClipboardPrivacyQATests` | The new detectors, the documented misses and false alarms, linear time on 27 hostile inputs |

Two tests of iteration 02 recorded known issues (`fileNameWithLineBreak`, and `readOnlyDatabase`, which accepted either outcome): both now assert the correct behaviour.

## Not verified

Rendered off screen only (layout and content, no materials): the panel in eight states and the settings pane, dark and light.

Not verified without a person:

- The panel taking keyboard focus over another application, the search field being first responder on open, and focus returning to the previous application on close.
- The ⌃⌥V shortcut, keys inside the real panel, the click-outside dismissal, the panel in full-screen Spaces and on a second display.
- VoiceOver reading of the rows.
- The confirmation alert of `clipboard.clear`, the application chooser in the settings pane.
- Whether this macOS version prompts when MONO first reads the general pasteboard, and what `accessBehavior` reports before the user has chosen. MONO handles Ask and Deny; the default state could not be observed from tests.
- Real pasteboard contents of real applications (Finder, browsers, office suites): the kind rules follow their documented behaviour and were tested with synthetic equivalents.
- Capture across sleep and wake, and Universal Clipboard arrivals.
- CPU and energy cost of the poll in the running app.
- A one-time code disappearing after five minutes in the running app, across sleep, and what the panel and the Island show meanwhile.
- A full disk, a read-only volume and a damaged database in the running app: the store's behaviour is tested with permissions, a blocked write lock and a trigger that aborts, not with a real full or read-only volume.
- Whether SQLite spills a statement journal to a temporary file during "clear" on this system.
- Anything about what remains on the disk, in snapshots or in backups after a deletion: no test can read it, and MONO does not claim it.
