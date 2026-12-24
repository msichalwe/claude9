# What is new

## 0.13

**Nine speaks up when something needs you.** One line in the notch, with one button, as a rule a few times a day. You can answer in words, too: “yes” does what the button does, “not now” sends the line away.
- **What needs you.** Once you have said yes to it, Nine looks about every three hours at what is new in Messages, Apple Mail and your calendar: somebody waits for your answer, two appointments are at the same time, one was moved. `anything for me?` looks at once. Short pieces of what people you know have written go to your Claude for that; what strangers write goes neither to Claude nor onto the notch.
- **Keep an eye on it.** “Tell me when the export is done”, “let me know when Anna answers” (in Messages or Apple Mail), “ping me when the flight to Oslo is below 80 €”, “tell me when the battery is full”. For something on the web your Claude looks four times a day, for a month at most, and that counts towards your limits. `what are you watching?` shows them on a card (four at most), `stop watching the flight` ends one.
- **Work that Nine has prepared by itself** comes as such a line too, and no longer as a card over your windows. What you have asked for still ends with a card. While you are in a call, show something full screen or mirror your display, the card of a plan waits until that is over, and what Nine had offered and you said yes to comes as a line without names. (That you share your screen without a call, it cannot notice.)
- It waits while you type, talk, present or are in a call. Only what you have asked to be told comes at once. In a call or on a mirrored display it says only “News about something you’re waiting for.”, and its button shows the rest.
- What you have answered does not come back. What you have seen and not answered comes once more at most, on another day. `only when I ask` switches off everything but what you have asked for yourself. (The daily learning has a switch of its own: C9 menu › *What I Know About You* › *Learn What Is New Once a Day*.)

**`what are you doing?`** One card: what runs, what waits for you, what it keeps an eye on, what was done today. It is in the C9 menu too, as *What Nine Is Doing…* (it was called “Pending”). “Offer Help by Itself” and “Work by Itself” are now together under *What Nine Does by Itself*.

**A better first start.** Nine asks one question: whether it may get to know you. After your yes macOS asks whether Claude9 may read your calendar and your contacts, one after the other. Nine shows you what it has learned, and asks for Messages and Mail later. Notes, and when and where you took photos, it reads only after `learn me`, or if you have already let Claude9 into those apps. The same yes lets it look a few times a day for what needs you, and learn once a day what is new; both can be switched off in the C9 menu, under *What Nine Does by Itself* and *What I Know About You*. Until then it notes [what every program on a Mac can see](docs/safety-and-privacy.md#what-is-kept-on-your-mac), such as your name on it and the apps you use most, and the names of the windows, files and pages you have open. (That last one can be switched off in the C9 menu, under *Remember What I Work On*.) `learn me` begins at once, too: there is no card to answer first any more.

**Fewer questions**
- In a test with 268 invented commands (1,548 steps) an unfinished 0.13 asked 142 times without need: the command had already said so, or the step only sounded dangerous. Now it asks in none of them. (The test took for granted that Claude had understood each command. When Claude cannot be reached and only the fixed rules decide, it still asks 64 times.)
- `Publish` and then `Publish now`, a dialog with several steps, an app that asks back after ⌘⏎: all of that is one deed now. Clearing the filters of a shop needs no question at all.

**Safer**
- A yes covers what you said and no more: “send it to Ana” does not allow a public post, and “delete the draft” does not allow emptying the Bin or closing an account.
- A command that Claude wants to type into Terminal is read first. If it deletes something you did not ask for, you are asked, even if you have allowed Terminal.
- “OK”, “Yes” and “Continue” are judged by what the window asks.
- A message to a person who is called Claude, or a comment on a page with the name of an assistant in its title, no longer passes as a chat with an assistant.
- A voice that is not surely yours can neither say yes to Nine nor start `learn me`.
- Another program needs your yes, once, before it looks into an app for mail, chats, calendars, contacts, notes or photos, saves or records the screen, or takes what you type into the notch.
- The log, and what other programs can follow, hold no typed words any more, and far less of what stands in your windows. The names of files and websites that Claude opens are still in both, and other programs still see the titles of most windows. (Logs of earlier versions hold more; you can delete them.)
- A program called `claude` is shown as *Claude Code* only when it carries Anthropic's own signature. (Every other program is shown by the name that whoever wrote it has chosen.)
- No other program can put code of its own into Claude9 while it runs.

**Surer clicks**
- With two buttons of nearly the same name Nine presses the one that was meant. When it cannot tell, it presses nothing until Claude has picked one.
- Stop also stops what had just begun.

**Keys**
- Esc twice pauses Claude also when you have just typed in that app yourself.
- When macOS keeps ⌃Space for changing the keyboard language, Claude9 notices it and takes the next free one, ⌃⌥Space or ⌃⇧Space. The C9 menu shows which.

**Also new**
- `tools/signing-certificate.sh`: a certificate of your own. With it macOS asks for the permissions one last time and keeps them when you build a newer version.
- Nine notices a newer build and offers to restart.
- Buttons that send, delete or pay are recognised in 24 languages besides English.
- What you keep Claude9 out of stays out in more places: in the Share menu of other apps, in Spotlight and Mission Control, for the media keys, and when two apps have the same name. What Nine had prepared from it goes away, too. Claude9 still sees the website of such an app in a browser.

## 0.12

**Faster answers**
- A whole web page is read in one go, as soon as its text stands still, instead of screen by screen. Advertisements that are still loading are no longer waited for.
- Cards fill while Claude is still writing them, and carry its closing sentence.

**Surer clicks**
- After you press *Allow*, the button is looked up again: if it has changed in the meantime, nothing is pressed.
- After waiting for something, a label is looked up in the new picture of the window, never in the old one.
- A button is no longer mistaken for another one with the same word in its long description.
- About thirty more repairs to reading, clicking and typing.

**Fewer questions**
- What you have told Claude to do is not asked about again, and that is now judged by a small second Claude instead of by rules for words. It reads only what you wrote and the answer you replied to. On 1,459 test sentences in six languages it was right about 98 times in 100; the old rules 51 times. “Weg damit”, “let Noor know I'm late” and a plain “yes” to “Shall I send it?” are enough now.
- When an app asks back (“Delete 3 files?”), your yes covers that too.

**Safer.** Checking the pages of this repository against the code turned up things that were not as they should be. They are repaired:
- Single words of a command allowed too much: “what does this message say?” allowed one message to be sent. Now only an instruction counts, not a question, a quote or something you want written down.
- Any program that called itself Claude9's own Claude got what your running command allowed. Now only the Claude that Claude9 itself has started does.
- Other programs could use the camera, record the screen and read files through Claude9 without a question. Now you are asked once for each program, and C9 menu › *Other Programs* shows them and takes a yes back.
- Another program could take back or stop what Claude had done for you. Now only what it has done itself.
- The switches that the tests use were in the app itself, where any program could have set them. Now they exist only in a separate build for tests.
- *Allow* in a notification of macOS is yours to press, as in its windows.
- Buttons that send, delete or pay are recognised in 17 more languages.
- After loading Apple's speech model *Always Listen* was switched on, even if you only wanted to hold the key.

**Also new**
- `keep out of WhatsApp`: an app that Claude9 neither reads nor uses, and what it had noted about it is forgotten.
- C9 menu › *What I Know About You* › *Learn What Is New Once a Day*.
- An icon of its own, so that you find it in the lists of System Settings.
- Pinned widgets are there again after a restart.
- When a job in the background makes macOS ask for a password, a card says so and offers *Do Without*.
- Several notes at once: “note Groceries: milk”, “note Ideas: a boat”.

## 0.11

**A schedule.** “Every weekday at 8 summarise my unread mail”, “when a new PDF lands in Downloads, summarise it”. `show my plans` lists them.

**It remembers what you had open.** Names, addresses and times, never contents, for 21 days. “Open that page about lamps again”, “forget the last hour”.

**Work by itself.** Now and then it offers to prepare something useful. It never sends, deletes or buys anything in this way.

**A smaller notch.** Every card is one row: Nine, one line of words, at most one coloured button. Key hints, counts and the dividing line are gone. Copy, pin and close come up beside the notch while the pointer is on the card.

**Fixed**
- The last short word of an answer could be swallowed.
- A click on a suggestion did nothing.

**Also new:** start at login, timers that can be paused and survive a restart.

## 0.10

**Talking is a conversation.** Details: [How it listens](docs/how-it-listens.md). What was wrong before:
- A pause of 0.8 seconds ended every sentence, finished or not, and there was no setting for it.
- After each sentence Claude9 stopped taking what you said, unless its answer ended with a question mark. The microphone was on, but without its name you were ignored, and nothing showed it.
- While an answer was read out, everything you said was dropped, so you could not interrupt.
- The microphone did not come back after an emergency stop or a locked screen.

**Typing goes on.** The field stays open after every answer and while it works. What was wrong before:
- Sending closed the field, unless it was pinned.
- The answer came as a card without a field, and opening the field threw the answer away.
- Any loss of the keyboard, even for a moment, closed the field.

**One key.** Esc pauses, ⏎ goes on, Esc again stops. ⌃⌥M mutes. ⌃⌥⌘. stops everything.

## 0.9

- **It waits for you.** A step that is yours (paying, signing in, a code) is handed over, and it carries on by itself when it sees that you are done. `continue`, `pending`, `never mind`.
- Answers as cards: squads, tables, charts, places, plans. “Who is …?” from Wikipedia.
- Suggestions that fit what is in front of you.
- Steps for Microsoft Excel: tables, totals, charts, checks.

## Earlier

The notch with Nine, visible hands, 50 widgets on glass, the live view, hearing, pictures and recordings, *learn me*, background jobs, the direct way into macOS, the MCP server.
