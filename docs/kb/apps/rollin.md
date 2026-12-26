# Rollin

## What it is
New WhatsApp messages and one-time codes as small bubbles in the menu bar. Messages from one person are bunched together
and wait until they are dismissed; a message icon stays in the menu bar.

- **Catalog:** `id: "rollin"`, symbol `chart.line.uptrend.xyaxis`, no shortcut, `shelf: "Experimental"`. When an
  existing setup first sees it, `Layout.home` puts it on the user's shelf named Experimental (any case) instead of
  Unorganized; without that shelf it stays in Unorganized.
- **Dropdown:** open it from its shelf. Fixed 340×330, Pocket theme. A master **Rollin** switch, then an **Apps** card
  with one switch per feed (WhatsApp, One-time codes), and **Show a sample**, which plays four messages and a code.
- **Bar:** its own `NSStatusItem`, at most 320 pt wide and never past the notch (`measure`). Codes sit at the left end and
  messages at the right end, so they never share space. The item is only as wide as its bubbles, or full width while a
  code waits. Text is 13 pt system font on a 22 pt pill in the label colour at 13%.
- **Message icon:** always at the right end while WhatsApp is on in Rollin, filled with a count when chats wait behind it.
  It opens a list of every chat that is not in the bar, with **Unknown numbers** last and **Dismiss all**; a row opens that chat.
- **People:** at most two (`RollinBar.faces`), the latest ones, as an avatar, first name (a group keeps its name) and a count
  above one. A sender whose name has no letters is a bare number and only ever goes behind the icon, without a bubble.
- **New message:** from a named sender it opens as a live bubble for 3 to 6 s, then folds. One at a time; others queue.
- **Card:** clicking a person opens the last five messages of that chat (more if more than five are new, at
  most 30), theirs on the left and the owner's on the right, with a **New** line above the unread ones, times at gaps of
  15 minutes or more, sender names in groups, and a **Dismiss** button per chat. Clicking the dot again, elsewhere or
  Escape only closes the card. It follows the Pocket theme and scrolls past 460 pt.
- **Codes:** the newest code waits until clicked, which copies it, says Copied and removes it.
- Waiting messages live in memory only, so they are gone after Pocket quits. Reduce Motion turns the animation off.

## Feeds
| Feed | Source | Notes |
| --- | --- | --- |
| `whatsapp` | `WebApp.userContentController`, after Pocket posts the WhatsApp notification | Not shown while the WhatsApp panel is open and focused, the same rule as notifications. Needs WhatsApp turned on in Pocket. |
| `otp` | `OtpWatcher.show` (Messages via `chat.db`, and Gmail accounts from `MailWatcher`) | `syncOtp` runs the watcher when the One-time codes setting is on **or** Rollin wants codes. While Rollin shows codes, the separate green click-to-copy code is not shown. Messages needs Full Disk Access, as before. |

Names are cut at 60 characters and messages at 6000; the bubble shows one line, the card the full text. The same feed, title and body within 10 s show once.
A bunch is one chat, keyed by the chat id in the notification tag (the title when there is none), so a group is one bunch.
To add a feed, give it a `RollinFeed.all` row and call `RollinStore.shared.push("<id>", title:, body:)` where it arrives.

## Where the conversation comes from
`WebApp.recall` runs `whatsAppRecall` (`WhatsAppRecall.swift`) in the WhatsApp page when a message arrives and again when the
card opens. It finds the chat by the id in the notification tag (`true|false_<chat>_<message>…` or the chat id itself), reads
its latest messages from WhatsApp's local database (`WAWebDBMessageFindLocal.msgFindBefore`, about 20 to 50 ms) plus the ones
in memory (`WAWebCollections`), and returns text, side, time and group sender. So messages that came while the Mac was off
are included once WhatsApp has caught up. It never opens the chat, marks it read or sends anything, and nothing is written to disk.
Media shows as a label (Photo, Voice note); view-once content is never shown; locked chats are refused; calls are left out.

These are WhatsApp's private modules and can change without notice. Then the log says `rollin recall failed cause=modules
missing` (or `script error`), and the card shows only what arrived while Pocket was running.

## Unread chats
`WebApp.sweep` runs `whatsAppUnread` 2 s after WhatsApp's unread count changes, a notification arrives or Rollin is turned
on, and gives unread, unarchived chats a dot without opening a bubble: only chats with a message in the past 5 days, newest
first, up to 100 unread messages in total (`RollinStore.recent`; a chat that would pass 100 is skipped). The limit counts
dismissed chats too, so dismissing one never brings in an older one. New messages always show, whatever the limit. The two latest named chats sit in
the bar and the rest behind the message icon. A dismissed chat stays away, also after a restart, until it
has a newer message: `rollin.dismissed` keeps a hash of the chat id and the time, never the id or any text. A dot is not
removed when the chat is read elsewhere.

## Settings
UserDefaults: `rollin.on` (master, default on) and `rollin.feed.<id>` (default on). Turning Rollin or a feed off clears
what is waiting for it. Turning the app off in setup removes the strip and stops feeding it.

## Files
`Sources/Pocket/WhatsAppRecall.swift` (the page script) and `Sources/Pocket/RollinApp.swift`: `RollinFeed`, `RollinMessage`, `RollinLine`, `RollinThread`, `RollinStore` (settings, `push`,
`sample`, `wants`), `RollinBar` (state, `spots` layout, status item, card), `RollinBarView`, `RollinCard`, `RollinApp`, `RollinView`.

## Logs
`rollin attached|detached|switched|feed switched|shown|room|message|recall|recall failed|code shown|code copied|card opened|cleared|hidden|skipped`.
Message text is never logged, only the feed, length and counts.
