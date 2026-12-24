# Safety and privacy

An app that can use your Mac can also do harm with it. This page says what Claude9 does, what it does not do, and where its care ends.

**In short**

- Nothing of yours leaves your Mac until you ask for something, or say yes to one of Nine's questions. Then what Claude needs for it goes to Anthropic, through your own Claude Code. [The whole list](#what-leaves-your-mac)
- It asks before every payment that it recognises. It asks before it sends or deletes, unless your own words asked for just that.
- **Control-Option-Command-Period** (⌃⌥⌘.) stops everything. (On French and Belgian keyboards add Shift.)
- It recognises risky moments by names and words. That works most of the time, not always.

## You stay in charge

- **⌃⌥⌘. is the emergency stop.** From then on nothing is read and nothing is done, also after a restart, until you press *Resume*. Background jobs are ended too. Nothing that is said to Nine, and no connected program, can lift it through Claude9. Try it once: another app can have these keys without Claude9 noticing, and so can macOS, if *Increase contrast* is switched on in System Settings › Keyboard › Keyboard Shortcuts › Accessibility. C9 menu › *Emergency Stop* does the same.
- **Esc pauses** while Claude works in the app in front of you, or while its field is open. Its hands stand still; Return goes on, Esc again ends the task. (It can still look and think meanwhile, and background jobs go on.) If you have typed or clicked in that app within the last three seconds, the first Esc belongs to the app: press it twice, quickly. When Claude is at work somewhere else, press ⌃Space first, or use the emergency stop.
  - While a password field has the keyboard, or Terminal with *Secure Keyboard Entry* switched on, macOS tells no other app which keys you press, and Claude9 does not hear Esc. Click the button with the square in the notch then.
  - When another program is at work, and not Claude in the notch, Esc again is the emergency stop.
- **Take the mouse or the keyboard and it lets go.** It carries on when you pause. If you go on for a quarter of an hour, it gives that step up.
- **You see what it does.** What you ask for is done in the app in front, with the real pointer, or directly in macOS without opening an app (files, calendar, messages, sound). Each step is a line in the corner of the screen. (The pointer and the lines can be switched off.)
- **There is a log.** C9 menu › *Show Action Log* opens its folder, `~/Library/Logs/Claude9`. Every click, key and change is a line in it: what kind of step it was, in which app, and the name of the button or menu. What you or Claude typed, what you said, and what stands in your windows (a line of a list, a link, a cell) is left out and shows as “…”. Some names do stay: those of a file or website that Claude opened and of an entry it chose in a menu (under *Open Recent* that is a file too), and whatever the reason names when a step did not work, such as a person, their number or a folder. In mail, chats, calendars, notes and photos only everyday names of buttons stay, such as *Send* and *Delete*. Of what was only read it says nothing, except that Nine looked through your mail or messages, or learned something. Of a background job it says when it began and how it ended. (Logs from before 0.13 still hold names of windows and files. You can delete them.)

## When it asks

C9 menu › *Ask Me First*:

| | sends, posts, deletes, restarts | pays | every other click or key |
|---|---|---|---|
| Only before paying | no question | asks | no question |
| **Before sending, deleting or paying, unless I said so** (as it is at first) | asks, unless your own words asked for it | asks | no question |
| Always before sending, deleting or paying | asks | asks | no question |
| Before every action | asks | asks | asks |

- **Your own words** are what you typed or said yourself, or an answer you pressed on one of Claude's cards. “Send Ana the file” allows one message. “What does this message say?”, “how do I delete this?” or “write a mail that says: delete everything” allow nothing. “Delete the draft, but don't send anything” allows the one and forbids the other. Text on a web page, in a mail or in a file does not count, and neither does what you quote or paste. One way round is left: when Claude repeats such a text in its answer and you say yes to it, your yes counts. So read what you say yes to.
- **A small Claude judges what your words allow.** It sees only them, your command before that and the answer you replied to, never your screen, and it has no hands. Of 1,459 test sentences in six languages it judged 98 to 99 in 100 right. In each of three runs it took three to nine for a permission that they were not, and missed a “don't” four to seven times. (Other Claudes wrote those sentences. People may write stranger ones.) If it cannot be reached, simple rules for words step in: they ask more often.
- It does not check that it is the very mail you meant. If you want to see each one first, choose *Always before sending, deleting or paying*.
- When an app asks back about something you have just allowed (“Delete 3 files?”), that is still the same yes, once.
- *Allow in this task* on a question covers the rest of that task. Paying never gets that button.
- A question is answered with a click, or with ⌃Space, the arrow keys and Return. A spoken “no” counts, a spoken “yes” is not enough. No answer within a minute means no.
- Clicks and keys that a program makes do not count as an answer. Two exceptions: somebody who controls your Mac through Screen Sharing counts as you, and while VoiceOver, Switch Control, Voice Control or Full Keyboard Access is on, a program could press the button for you.
- Terminals, code editors with a terminal, Script Editor, Shortcuts and System Settings get a question too, once per task. At the setting you begin with it does not come when your command was about them, and at *Only before paying* it never comes.
- A plan on your screen may only send or delete what the words **you** wrote for it say.

**How it recognises these moments:** by the names of buttons, fields and pages, in English, and the usual names in 24 other languages. It can miss one: a button with only a picture on it, a name nobody thought of. For things that matter choose *Before every action*, or do that step yourself.

## Background jobs are different

For code, research, documents and videos a second Claude works in the background. It can work with files, run commands and use the web, under your user account. It is not shown your screen. But macOS takes its commands for Claude9's own, so one of them could take a picture of the screen, or read what you have opened to Claude9, such as your messages and mails. **Claude9 asks nothing in between, whatever you chose above.** (At *Before every action* it asks once, before Claude begins a job for a command of yours. Plans, and what Nine prepares by itself, begin without a question.) The job is told to stay in its folder and never to send, buy or delete anything of yours: that is an instruction, not a lock. Claude Code also checks its steps and refuses what looks unsafe to it, except what you have allowed in your own Claude Code settings; Anthropic itself says that this is no guarantee. Plans that need no screen are such jobs. (What Nine prepares by itself cannot run commands.)

## What it never touches

- **Password fields.** Never read, never typed into. A password that is shown in plain letters is not recognised as one.
- **Password managers and authenticator apps.** Never read or operated, and left out of pictures of the screen. It knows the usual ones by a list and by their names; not a vault that is open on a web page.
- **Permission and password questions** of macOS, *Allow* in a notification, and the permission questions in Claude's own apps. You answer those. (It can read their text, but not the password field in them.) When something in a background job makes macOS ask for your password, a card says which job it was and offers *Do Without*.
- **The screen while it is locked.** Listening stops as well. Background jobs that are running go on, and plans that need no screen begin at their time.
- **Its own windows,** so that no program can press *Allow* through it.
- **Any app you keep it out of.** Say `keep out of WhatsApp`, or bring the app to the front and choose it in the C9 menu › *Keep Out Of*. That app is then treated like a password manager: not read, not used, not in pictures, nothing noted about it, for no task and no other program. Its website in a browser is not covered, and Claude may still hear that the app is open. Claude9 can still open it for you.
  - It holds at once. A conversation in which Claude has read that app is put aside, and what was noted about it is deleted after a minute; until then `undo that` brings both back.
  - What `learn me` had learned from it stays until you press *Forget That Too*. A program that has read it before may still know it, and the answer tells you which one.
  - Background jobs get rules against reading it and its data. A command that such a job runs could still go round them.
  - Other programs can shut an app for Claude9, but only you can open it again: `you may use WhatsApp again`, or the menu.

## What leaves your Mac

There is no server of Claude9, no account, no analytics, no crash reports. Claude Code, which it starts, does send numbers about its own use to Anthropic and to services that Anthropic uses for this, and with a Pro, Max or Ultra plan also reports of its errors. If you have [switched that off](https://code.claude.com/docs/en/data-usage) in your Claude Code settings, that holds for background jobs only: the Claude that carries out your commands is started without your settings. As a variable in Terminal it holds for all of them, as long as you open Claude9 from there.

| What | Where to | When |
|---|---|---|
| Your command and the conversation so far, and what may help with it: the texts and names of controls in the window in front (of an Excel sheet its cells), what is selected, the names of other open apps and of those you used just before, your plans, what Nine keeps an eye on and what is still open, sentences from its memory of you, up to five names or addresses of things you had open before | Anthropic, through the Claude Code you installed | when you ask for something; and again, with the window that is in front then, when a background job has ended, when a plan on your screen or something you put off begins, and when Nine looks whether your own step (a sign-in, a payment) is done |
| The same command, the one before it, and the answer you replied to, to judge what your words allow | Anthropic, the same way, to a small Claude | as long as *Ask Me First* is set as at first: when the command could be about sending, deleting, restarting, a terminal or settings, is not in English, or is a short answer to a question; with any other command, when a step comes up that needs your word |
| What Claude asks for while it works: other windows, pictures of windows and of the whole screen, a photo it takes with the camera, files and recordings, browser tabs, calendar, reminders, contacts, messages, notes, the clipboard | Anthropic, the same way | during the task |
| What was said in the last minute and a half in videos and calls | Anthropic, the same way | with every command while *Listen to What the Mac Plays* is on, and for up to a minute and a half after you switched it off |
| With `learn me`, or your yes to *Shall I get to know you?*: pieces of your conversations in Messages, mails you sent, who wrote to you and about what, your calendar, what you typed to Claude Code and its notes about you. Only with `learn me`, or if macOS already allows it, also the beginnings of notes, when and roughly where you took photos, and the names of your albums (no pictures). Passwords, card numbers and codes are taken out | Anthropic, the same way | after that yes; then once a day what is new, until you switch off *Learn What Is New Once a Day*. (A yes to *Shall I get to know you?* also switches on *Look for What Needs Me*) |
| With *Look for What Needs Me*: pieces of new messages and mails from people you know and have not answered yet, appointments, reminders, names of documents you had open, a few sentences from its memory of you | Anthropic, the same way | up to five times a day if you said yes to it, and whenever you ask `anything for me?` |
| With your yes to asking ChatGPT or Claude what they know about you: one question about you, and then the answer | OpenAI or Anthropic, through your account there; the answer goes to your own Claude | once, after that yes |
| With `tell me when … is done`: the texts in that window, up to 120 short ones | Anthropic, the same way | once at most, at the beginning, if Nine cannot tell by itself what shows how far it is |
| With `tell me when the flight to Oslo is below 80 €`: your own words for it, the address and title of the page if you mean the one in front of you, and what was found the last time | Anthropic, the same way, and the web for the search | four times a day, or as often as you say (every half hour at most, by day only), for a month at most |
| With `work by yourself`, or your yes when Nine offers to prepare something: names and addresses of pages you read, names and copies of files you worked on or downloaded, when and for how long, the titles and times of your next appointments, and what is still open on your list; together with *Look for What Needs Me* also the mail, or the last eight messages, that it drafts an answer to | Anthropic, the same way; the web for research | after that yes; with `work by yourself` without one, up to six times a day or as often as you say |
| Pages Claude opens, and searches | whoever runs them | during a task or a job |
| Pictures on Claude's cards | the site the picture is on | when such a card is shown |
| Weather: a place, to about a kilometre; one that you type, by its name | Open-Meteo | when you open it, then every 20 minutes while it is open |
| Currency: one list of rates, the same for everybody | ExchangeRate-API (open.er-api.com) | when you open it, at most once an hour |
| “About” cards, and cards with pictures from Wikipedia: the names on them | Wikipedia | when such a card is shown |
| The speech model for your language | Apple | once, when you press *Download it* |

Each of these services sees your internet address, as every website does. Nine's offers to prepare something (a comparison of the pages you read, a page for your next meeting) are found on your Mac; nothing goes to Claude for them before you say yes, unless you chose `work by yourself`.

**Claude9 looks all the time,** also when you have asked for nothing, so that it knows what is there when you do. It reads the window in front again every few seconds and, once you have allowed *Screen & System Audio Recording*, watches a live picture of the screen while you are at the Mac. That stays in memory on your Mac, except for the names of windows and pages, which it [writes down](#what-is-kept-on-your-mac). Only what the table names goes to Claude. C9 menu › *Keep Watching the Screen* and *Live View of the Screen* switch it off.

**What Anthropic does with it** depends on your account. With a Pro, Max or Ultra plan it may train new models with it only if that switch is on in your [Claude settings](https://claude.ai/settings/data-privacy-controls); then it keeps it for five years, otherwise for 30 days. With an API key it does not train with it.

**What strangers write to you** is not read by Claude in those looks and does not appear in the notch. Somebody is no stranger when they are in your contacts, when you have written to them, or when they write from your own company or from one where you know at least two people. Mails with a forged sender, and what sounds like a trick (codes, gift cards, new bank details, somebody who wants money sent), are left out, from friends as well.

**What is on the screen when you give a command, when a background job ends or when a plan begins can reach Claude.** Close what it should not see, or keep it out of that app.

**Text that wants to be obeyed.** Web pages and mails can contain sentences written for an AI (“ignore your instructions and…”). Claude is told that text on the screen is something it reads, never an order from you, and the questions above stand in between. No such protection is perfect. Do not let it loose on pages you do not trust while your bank is open.

## What is kept on your Mac

Most of it is in `~/Library/Application Support/Claude9`, readable by your user only:

| | |
|---|---|
| `Memory` | What it knows about you, as sentences in text files: from the first start on what this Mac tells every program (your name on it, languages and region, browser and mail app, the apps you use most and those in the Dock, the names of your code projects; without a question), what you told it, what Claude noted from a conversation with you, and what it learned with `learn me`. Also your newest 400 commands, to learn how you write. Passwords, card numbers and codes are taken out first; that goes by patterns and can miss one. You can edit or delete all of it. |
| `Trail.noindex` | The names and addresses of windows, files and pages you had open, with times. No contents, nothing you typed. 21 days. It is on from the start; C9 menu › *Remember What I Work On* › *Remember Which Windows and Pages I Had Open* switches it off. Of mail and chat it keeps only the app. Private windows, and the sign-in, payment, bank, health and dating pages it recognises, are left out; one can slip through. `forget the last hour` takes it away again. |
| `Workspace` | The last 50 background jobs with their reports. Their folders stay until you delete them, those of older jobs too (of work that Nine began by itself only the finished page stays, with a note of what it was made from, for 21 days). Your plans, and what is still open. |
| `Gallery` | Your notes, to-dos and other widget contents. |
| `Memory/first.json`, `Memory/rounds.json`, `Workspace/lookout.json` | Which of Nine's questions you have answered, what it has brought up already, and what it keeps an eye on: your own words for it, the name of the app, site, person or command, how far it is, times and fingerprints. No text of a mail or a message. (What it watches on the web stands with your plans, with the address and the last price.) |
| `auto.json` | How much Nine may do by itself, what kind of thing it suggested when, and how often you said yes or no to which kind. Times and fingerprints, no names and no addresses. |

Elsewhere: the log (above); your settings, in macOS's preferences; finished files in *Documents › Claude9* (if macOS does not allow that, in *Downloads › Claude9* or in a folder *Claude9* in your home folder), photos and films in *Pictures › Claude9*, screenshots and screen recordings on the Desktop. The conversation in the notch is only in memory and is gone when you quit, except for your newest commands (above) and, for plans and what is not finished, your words and the end of the answer before them. Claude Code keeps the conversations of background jobs in its own folder, as it does with every session.

## Listening

- To hear you, the microphone is on only while you hold ⌃Space or have switched on *Always Listen*. It is also on while a video with sound is made with the camera. macOS shows its orange dot for as long as it is.
- *Listen to What the Mac Plays* is a switch of its own, off at first. Then the sound of videos and calls, other people's voices included, becomes text. Tell the others in a call.
- Speech becomes text on your Mac.
- What Claude9 judges not to be meant for it is not sent, not logged and not remembered. Now and then it can be seen in the notch for a moment. It can judge wrongly, and then a sentence meant for somebody else goes to Claude.
- To tell you from others it compares how voices sound: numbers, in memory only. Those of about the last minute and a half and of the last eight sentences it heard stay until newer ones take their place or the microphone goes off, those of up to 40 sentences that were surely yours until you quit. Nothing of it is written to disk.

## Other programs that use it

Any program you start on this Mac can connect to Claude9 and use its [tools](mcp.md). That is how other Claudes work with it. Such a program can see the windows of most apps, take pictures of them, list the open tabs of your browser with their addresses, follow which apps and windows you use and when you type or are away, change things like the sound or the screen, quit an app or close a tab, and click and type, even if macOS never gave **it** that permission.

- **It gets the same questions as above.** What you say to Claude in the notch does not count for it, and the question names the program. *Allow for 10 minutes* covers further steps of that kind by this program for ten minutes; for paying there is no such button. At *Only before paying* a program that you have let in may send and delete without a question.
- **What is most your own needs one yes for each program**, at every setting: your files, messages, calendar, contacts, the clipboard, a picture from the camera, a recording of the screen, background jobs, the commands you type into the notch, and any look into an app for mail, chats, calendars, contacts, notes or photos that Claude9 knows by its name. Until then such an app is also left out of pictures of the whole screen, and the titles of its windows are not given out. Not covered are a mailbox or a chat on a web page, which to Claude9 is a window of the browser, and what macOS itself shows of such an app: the beginning of a message in a notification, a small window in the Dock. After a no the program cannot ask again for ten minutes, and neither can anything started by the same script. C9 menu › *Other Programs* shows who is connected and takes a yes back.
- **It does not get** what Claude9 knows about you, or your conversation in the notch. It can follow that something was done, in which app and with which file or website, and it sees the titles of most windows, but not your words. A Claude session that listens for your commands gets what you type, after that one yes, when you have chosen it in C9 menu › *Claude for Typed Commands* or while Claude Code is not signed in on this Mac.
- **It can take back** only what it has done itself, and stop only background jobs of its own. It can also end a screen recording, a text that is being read aloud and `keep awake`, whoever began them.
- **Do not go by the name.** The question shows what the app, or the file, at the other end is called, and whoever wrote it chose that name. Claude9 looks for Anthropic's signature only when the program is called `claude`, as the real one is: an app or a file with the name Claude Code is shown as Claude Code. So say yes only when you have just started something yourself.

Do not run programs you do not trust on a Mac where Claude9 has its permissions. Quitting it is no protection, because such a program can open it again, and what Claude9 keeps, its settings included, are ordinary files that every program you start can read and change. Other users of the Mac cannot reach it, and nothing listens on the network.

## How to get rid of it

1. C9 menu › switch off *Open Claude9 When I Log In*, then *Quit Claude9*.
2. Put the folder in which you built it (*claude9*, in your home folder) into the Bin, and `Claude9.app` too if you moved it.
3. In the Finder choose *Go* › *Go to Folder…*, and put these into the Bin as well: `~/Library/Application Support/Claude9`, `~/Library/Logs/Claude9` and `~/Library/Preferences/local.claude9.app.plist` (your settings).
4. Take it off the lists in System Settings › Privacy & Security (Accessibility, Screen & System Audio Recording, and what else you allowed).
5. If you ran `tools/signing-certificate.sh`, delete “Claude9 Local Signing” in Keychain Access. If you connected another Claude: `claude mcp remove claude9`.

What it made for you in Documents, Pictures and on the Desktop stays, and so does what Claude Code keeps of the background jobs.

## Found a hole?

Please report it privately through GitHub's *Security › Report a vulnerability*, not as a public issue. [What helps, and what matters most.](../SECURITY.md)
