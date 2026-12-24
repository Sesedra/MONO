# Shelf

A temporary place for files, between two windows. Iteration 04. Code: `Sources/MonoShelf/`. What is described here is implemented; [Not verified](#not-verified) lists what only a person can confirm.

## Layout

| File (`Sources/MonoShelf/`) | Role |
| --- | --- |
| `ShelfModel.swift` | Items, statuses, refusals, limits, names. Values only |
| `ShelfFolder.swift` | MONO's own folder, and **the only code that deletes** |
| `ShelfReferences.swift` | Bookmarks: describe a file, find it again, say why it cannot be found |
| `ShelfStore.swift` | Actor: the list on disk, content without a file, sweeping |
| `ShelfService.swift` | The running module: add, remove, undo, order, statuses, panel |
| `ShelfModule.swift` | `ShelfModule` (lifecycle, shortcut, actions) and `ShelfHandle` (the facade) |
| `ShelfDrop.swift` | Files coming in: pasteboard reader, drop receiver, drop view |
| `ShelfDrag.swift` | Files going out, items changing places |
| `ShelfPanel*.swift`, `ShelfDrawings.swift`, `ShelfMotion.swift`, `ShelfThumbnails.swift` | The panel |

In the app shell: `ShelfPane.swift` (settings), `ShelfIslandWidget.swift` (Island widget and drop target).

## The safety rule

Removing an item or clearing the Shelf never deletes or moves an original (D32).

- An item is either `original` (a bookmark) or `owned` (MONO wrote the file, because the content had none). Only `owned` items ever reach the deletion code.
- Files MONO wrote are at exactly `<Shelf>/Files/<UUID>/<name>`. `ShelfFolder.ownedPath` resolves the whole path with `realpath` and accepts that shape and nothing else. A link leading out, a box or the `Files` folder replaced by a link, a name with `..` or `/`, another letter case, and a folder that only shares a prefix are refused.
- A promised folder is deleted with its content; links inside it are removed as links.
- A test reads the sources: no other file of the module may call `removeItem`, `unlink`, `rmdir` or `moveItem`.

Content MONO wrote is deleted when its removal can no longer be undone: after 60 seconds, at the next removal, or when the module stops. At start, boxes that no item refers to are swept. If the list is damaged, what MONO wrote comes back as items instead of being swept; references are lost.

One consequence to know: whatever someone puts by hand *inside* a `<UUID>` folder is treated as MONO's.

## What comes in

For each thing dropped or pasted: the file if there is one, else the promise of one (`NSFilePromiseReceiver`), else the image itself (PNG, JPEG, HEIC, GIF, WebP as they are; TIFF becomes PNG). Text and links are refused, and the zone says so before the release.

MONO answers `.copy`, `.link` or `.generic` to a source, never `.move`: a source told "move" may delete its file.

Promises are called in before the drop returns. Each delivery has its own folder; one that never comes ends after 120 seconds. A name already taken by another written file gets " 2".

Limits (settings): 50 items, 200 MB per written file, 1 GB for all of them. Lowering a limit removes nothing. A drop larger than the room left is accepted in part, and the refusal gives the reason.

`ShelfHandle.add(urls:)` is the way in for the rest of MONO, `add(content:)` for content that has no file. Both return what was accepted and refused.

## What goes out

The operation mask outside MONO is `.copy` alone:

- `.move` and `.delete` would let Finder take the original out of its folder.
- `.generic` lets the destination choose, and Finder chooses a move on the same disk.
- `.link` could leave an alias where a file is expected.

Modifier keys are ignored during the drag, since ⌘ would leave an empty mask. Inside MONO the mask is `.move`, which only changes the order. An application that accepts only links or moves refuses the drop.

## References

Bookmarks are resolved without interface and without mounting (`.withoutUI`, `.withoutMounting`), off the main thread, four at a time, when the panel appears or takes the keyboard and when a disk is mounted or unmounted while it is open. Nothing is looked up at launch. A stale bookmark is made again and saved.

Statuses: available, missing, in the Trash, reference lost, disk not connected. A missing original can be located again; the item keeps its place.

## The panel

⌃⌥S, Command, the menu bar. It is non-activating and holds the keyboard through `KeyboardFocusArbiter`. Unlike MONO's other panels, **it stays when another application is clicked**: that is where files come from and go. It then gives the keyboard up. Another keyboard surface of MONO replaces it. It opens near the top trailing corner, is moved by its title, and follows from one Space to another.

Up to 12 items are tiles; beyond that, plain rows (D36). Black in every appearance.

| Key | Effect |
| --- | --- |
| Arrows, ⇧ arrows | Move, extend |
| ⌥ arrows | Move the items |
| ⌘A | Select all |
| ↩, Space | Open, Quick Look |
| ⌘R, ⌘C | Show in Finder, copy the reference |
| ⌘V, ⌘O | Add from the pasteboard, choose files |
| ⌫ or ⌘⌫, ⇧⌘⌫ | Remove, clear (asks; ↩ confirms) |
| ⌘Z | Undo the last removal (offered on screen for 8 s, works for 60 s) |
| Esc | Close |

After Tab, Space and Return belong to the focused button until the next arrow.

The pasteboard is read only on ⌘V in the panel. Thumbnails come from `QLThumbnailGenerator`, for items on screen, 40 at most, and are dropped when the panel closes.

## Motion

| When | What moves |
| --- | --- |
| Files arrive | Cards fall in and land one after the other, leaning to alternate sides; the tray bounces |
| The pointer is on the pile | The pile opens |
| The pointer is on a tile, a button is down | The card rises; it lifts and leans, and the dragged image leans too |
| A drag is over the zone | The light at the bottom breathes; on an empty Shelf the cards open |
| An empty Shelf appears | Three blank cards fall into place, once |
| Items are removed | Cards drop towards the undo |
| Undo | They come back up from there |

Springs are `MonoMotion`'s. The breathing light is the only loop: a Core Animation layer that exists only during the drag. Reduce Motion turns all of it into short fades. No text is scaled or interpolated. The rows of a long Shelf do not move.

Clearing the whole Shelf replaces the tiles at once: only its undo is animated.

## Privacy

No permission is asked. No global monitor, no hidden window, no timer. Events and the Island's activity carry counts. File names appear on the Island only if the user allows it. The log has counts, never a name or a path. The list and the files are readable by the account only and excluded from Time Machine; they are not encrypted, and a bookmark contains the path of its file.

"Add the Finder selection" is not offered: reading it needs the Automation permission.

## Not verified

- Real drags: from Finder, Safari, Photos and Mail; to Finder, Mail and a browser; reordering; the pile; the drop on the Island. The tests use real pasteboards, stand-in drags and hit tests of the real view tree.
- The look and the smoothness of every movement above.
- Quick Look over a non-activating panel.
- What VoiceOver says, the exit fade, moving the panel, full-screen Spaces.
- Whether macOS asks for access when the Shelf looks again, after a relaunch, at a file of Desktop or Documents, or when ⌘V reads the pasteboard.
