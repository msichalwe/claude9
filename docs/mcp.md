# For other AI programs: the MCP server

*This page is for people who connect programs to each other. You do not need it to use Nine.*

Claude9 is also an [MCP](https://modelcontextprotocol.io) server. Any client on the Mac can use it: Claude Code, the Claude app, your own agent.

```bash
claude mcp add --scope user claude9 -- "/full/path/to/Claude9.app/Contents/MacOS/Claude9" --mcp
```

(C9 menu › *Copy “claude mcp add” Command* has it with the right path.) For clients that want JSON:

```json
{ "mcpServers": { "claude9": { "command": "/full/path/to/Claude9.app/Contents/MacOS/Claude9", "args": ["--mcp"] } } }
```

`Claude9 --mcp` is a small program that passes bytes on to the running app through a socket. It opens the app when it is not running. The app holds the permissions.

## The tools

| Tool | |
|---|---|
| `see` | The controls of an app's window as text, from a warm cache. Works while the app is in the background. With `scope: "page"` everything that is written on a web page or in a document, also what is scrolled away: up to 24,000 characters at a time, `from` gives the next part, `query` leaves only the lines with those words and the ones around them. |
| `click` | A control by id or by name, or a point. A control that can be pressed directly is pressed directly, even when something covers it. When only pointer events are left, it is refused if another part of the same app lies over it. |
| `type` | Into a control, or where the keyboard is. Never into a password field. |
| `key` | A key or a shortcut, to that app only. |
| `scroll` | By lines or by pages. |
| `wait` | For a change, for words to come or go, for some time. With `user` it hands a step to the person and returns when they are done, when they say not now, or when the time is up (2 minutes; `timeout_ms` allows up to 15). |
| `screenshot` | One app's window, even when covered, or the display. Needs the permission *Screen & System Audio Recording*. |
| `mac` | What macOS does directly: files, windows, sound, display, calendar, reminders, music, camera… `help` lists it. |
| `open_app` | Without bringing it to the front, unless you want that. |
| `batch` | Up to 50 steps in one call. Stops at the first that fails. (`batch` and `listen` cannot be steps.) |
| `events` | What has happened since you last asked. Can wait for the next thing. |
| `listen`, `say` | Take what the person types into the notch, and answer there. |
| `status` | Permissions, stop, lock, the selected app. |

`click`, `type`, `key`, `scroll` and `open_app` work **in the background** by default: the person's pointer does not move and their app stays in front. `foreground: true` uses the real pointer and keyboard. Some actions of `mac` do change what is in front: `open` (unless you give it `background: true`), `show`, `side by side`, `show in finder`, `tabs` when it switches to one, `mail draft`, `call`, and `music` when it searches in Spotify. A session that takes the person's commands (`listen`) works in front, where they can see it.

`expect_app` on `click`, `type`, `key` and `scroll` is a seat belt: nothing happens when the target is not the app you meant.

Claude9's own Claude has a set of its own, made for speed: `do`, `see`, `look`, `card`, `job` and `remember`. It can change at any time. A client that adds `--agent` after `--mcp` sees it too, but gets none of that Claude's permissions: the person is asked before such a client starts a background job or adds to what Claude9 knows.

## An example

The arguments of `batch`:

```json
{ "steps": [
  { "tool": "open_app", "args": { "name": "TextEdit" } },
  { "tool": "key",      "args": { "keys": "cmd+n", "expect_app": "TextEdit" } },
  { "tool": "type",     "args": { "text": "He jumped. Nine didn't.", "expect_app": "TextEdit" } },
  { "tool": "see" }
] }
```

The app of a step stays selected for the next ones, so `see` needs no name here.

## Taking commands from the notch

1. The person chooses C9 menu › *Claude for Typed Commands* › *A Claude session I connected*. A client cannot change that. (While Claude Code is not signed in on this Mac, a session that waits in `listen` gets what the person types without this choice.)
2. Tell that session *“listen for Claude9 commands”*. It waits in `listen`, gets what the person types at the moment they press Return, and answers with `say`. `listen` comes back after a minute without a command (`wait_ms`, at most 10 minutes); then it is called again.

Everyday phrases such as “open Notes” are still done by Claude9 itself, at once. When the session does not take a command, Claude9's own Claude does it after a while.

## What a client cannot change through Claude9

- The questions before sending, deleting and paying, the apps that are never touched, the ones the person keeps Claude9 out of, the locked screen and the emergency stop apply to every client.
- What the person says to Claude in the notch counts as permission only for the Claude that Claude9 itself has started. A program that only says it is that one gets no more than any other.
- Before Claude9 itself hands a client messages, calendar entries, contacts, files, the clipboard, a picture from the camera or a recording, the person is asked. The question names the app, or the file, that runs at the other end, not the name the client gives itself. (An app can be called anything.) A yes holds until that program ends or the person takes it back (C9 menu › *Other Programs*). After a no nobody is asked again for ten minutes, neither by that program nor by another one that the same script or terminal starts. The answer to the call says whether the person said no, has not answered yet or was not asked again, so the client can go on without.
- The same one question comes before it looks into an app that holds what is most a person's own: mail, chats, calendars, contacts, notes, photos and a few more, as far as Claude9 knows them by name. Until the yes such an app is left out of pictures of the whole screen too, and `windows` gives no titles for it. Seeing other windows, taking pictures of them and following which apps are in use needs no question: that is what the client was connected for. A mailbox on a web page counts as a window of the browser, and a notification with the beginning of a message as one of macOS. Connect only programs you trust.
- A client can take back only what it has done itself, and stop only background jobs of its own. It can also end a screen recording (once the person has let it in), a text that is being read aloud, and `keep awake`, whoever began them.
- It gets nothing of what Claude9 knows about the person or of their conversation in the notch. The session that takes their typed commands gets those commands, once the person has let it in, and nothing more. In `events` a client reads its own steps in full. Of all others it learns what kind of step it was, in which app, and the name of the button, menu entry, file or website, but not what was typed. It also reads the titles of windows as they change, except in apps for mail, chats, calendars, contacts, notes and photos.

A program that has a shell, as Claude Code has, can still change Claude9's settings and files, as it can those of any app.

More in [Safety and privacy](safety-and-privacy.md).
