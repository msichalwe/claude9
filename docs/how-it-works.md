# How it works

*For people who want to look inside, or change something. You do not need it to use Nine.*

One Swift program, about 80,000 lines, no dependencies. AppKit, Accessibility, ScreenCaptureKit, SpeechAnalyzer and a Unix socket.

```mermaid
flowchart LR
  you([You]) -- type, talk --> notch[Notch<br>Nine, field, answers]
  notch -- everyday phrases --> instant[Instant<br>no AI]
  notch -- everything else --> brain[Claude, kept running<br>low effort, quick]
  brain -- "do, see, look, card, job, remember" --> tools[Tools]
  other[Other AI programs<br>over MCP] --> tools
  instant --> tools
  tools --> safety{Safety<br>asks, refuses, stops}
  safety --> engine[Engine<br>warm list of controls, live view]
  safety --> hands[Hands<br>pointer, keyboard, macOS itself]
  brain -- big work --> jobs[Background Claude<br>own folder, thinks longer]
  plans[Plans, things that happen] --> brain
  plans --> jobs
```

## Seeing: a stream, not screenshots

Most of what an assistant needs to know about a screen is text: which buttons there are, what they are called, what stands in the fields. macOS has all of that ready for screen readers. Claude9 reads it through **Accessibility** and keeps it warm: apps say when something changes, and only the changed window is read again. So it already knows the screen when you begin to type. An unchanged window costs a fraction of a millisecond.

**A whole page at once.** For a web page or a document Claude gets what is written on it in one step, also what is far below the edge of the window: headings, lists, tables with their rows, links and buttons (up to 24,000 characters at a time; long menus are shortened). No scrolling, no pictures. When it has just opened the page, Claude9 waits until the text on it stands still. Pages say “loaded” one to six seconds later than that, because of advertisements and trackers, and that is time you would spend waiting.

What has no controls (video, maps, games, drawings) comes from a **live view** of the screen, at most 15 pictures a second, and only when something moves. Claude gets one picture of it when it needs to look, and words in pictures can be clicked like buttons.

## Acting

Claude gives several steps in one call (`do`). Claude9 begins with the first while Claude is still writing the third. After every step it waits for what the step changed instead of for a fixed time.

- **In front** (Claude9's own Claude, and a session of yours that takes your typed commands): the real pointer moves to the control and clicks. When you touch the mouse, it lets go and waits. *Work Where I Can See It* in the menu switches this off.
- **In the background** (other programs over MCP): the control's own Accessibility action, or events sent to that one app. Your pointer and your front app are left alone.
- **Without the screen**: more than 60 things go straight to macOS (volume, files, calendar, windows, camera…). Most take milliseconds; a photo takes about a second.

A click is refused when the control is gone, or has another name than it had when Claude read it. When something covers it, Claude9 looks for a part that is free, and then uses the control's own action. If it has none, the click is refused when another app's window lies over it, or when what lies on top would send, delete or pay.

## Answering

A sentence goes to the notch. What is worth keeping in view becomes a card: a list, a table, a chart, a person, a place. A list or a table is on the screen as soon as Claude has written its title, and its rows appear while it is still writing them, so a squad of thirty begins to show after a moment and not at the end. A chart, pictures or a person come when they are complete. The card brings Claude's closing sentence with it, so nobody waits for one more answer.

## Three speeds

1. **Instant.** Everyday phrases are understood while you type them, on your Mac, without any AI. Return only carries them out. When it is not sure, it leaves the sentence to Claude: being wrong is much worse than being slower.
2. **Quick Claude.** One Claude stays running, so that nothing has to start. By default Opus with low effort; you can choose another in the menu. After half an hour without use it ends, and starts again when you open the field.
3. **Background Claude.** For code, research, documents, films. Opus again, with medium or high effort: it thinks longer. It gets a folder of its own (or works in the one you named), and you keep your screen. Quick Claude decides when to hand something over, tells you, and tells you again when it is done. (Sonnet, a smaller one, looks at the web at regular times and does the work that Nine prepares by itself.)

`learn me` is a fourth thing: many small questions to Claude about pieces of text, with secrets taken out first. It is not a job.

## Asking before it matters

Two questions meet before every click, key and direct action. *What would this do?* is judged by the name of the button, the field and the page, in English and by the usual names in 24 other languages (`Elsewhere`).

*Did the person ask for it?* is judged by a second Claude, the smallest and fastest there is (`Meant`). It gets the person's words, their command before that and the answer they reply to, nothing else, has no tools, and says in one line which of sending, deleting, restarting, using a terminal and changing settings they told, how often, and what they refused. It begins the moment a command is sent that could be about such a step, and is done in about a second, before the first click needs it. If there is no answer within five seconds, rules for words decide (`Orders`).

| 1,459 test sentences | judged right | allowed too much | asked without need |
|---|---|---|---|
| rules, as they were in 0.11 | 51 % | 157 | 397 |
| better rules (now the fallback) | 66 % | 50 | 303 |
| small Claude | 98 to 99 % | 3 to 9 | 2 to 11 |

The sentences were written by Claudes that knew neither the rules nor the question, in six languages: typed in haste, spoken, tricky, and foreign. The last line is three runs. Not in the columns: in each of them the small Claude also missed a “don't” four to seven times. That alone allows nothing; Nine then asks. These sentences are not in this repository, so nobody else can repeat this yet. [bench/orders.txt](../bench/orders.txt) holds 278 others, for the rules; new ones are welcome, above all those that go wrong.

Who is at the other end of a connection is not taken from what it says. Your words count only for a process that Claude9 has started itself.

## Talking

Speech becomes text on the Mac. Then a small set of rules decides three things that sound easy and are not: is the sentence over, is it for me, does it steer what is going on? The words, the situation, the voice and the name are weighed, and when in doubt it is not for Claude9. The whole story, with numbers and with the ways that were not taken: [How it listens](how-it-listens.md).

## Waiting for you

When a step is yours, Claude says what you do, which words will show when it has worked, and what it does then. Claude9 watches that window without any AI: words, title, address, the fields that were there for you alone. When it looks done, it wakes Claude, who has a look and carries on. The list outlives a restart. A yes that you clicked does not; what your own command asked for counts again when you say yourself that it goes on.

## Speaking up

Everything Nine brings by itself goes through one door (`Offers`): one line, one button, one at a time. Before a line comes, the thing is looked up again: a letter that was answered in the meantime is not mentioned. It waits while you type, talk, show something full screen, mirror your display or are in a call that uses the microphone. (That you share your screen without such a call, it cannot notice.) Only what you have asked to be told comes at once, in a call or on a mirrored display without names. It folds up again when you do nothing. What you said no to does not come back, and what you have seen and not answered comes once more at most, on another day.

Where the lines come from:

- **Regular looks** (`Rounds`). About every three hours, at the first use of the day, or when you ask. What is new in mail, messages, calendar and reminders is sifted on the Mac by plain rules: who is waiting for whom, which appointments overlap, what was moved. Only what is left, and only from people you know, goes to Claude with one question: what would this person thank you for? Usually nothing. In a simulation of 300 invented days (not in this repository) that made 1.2 lines a day, one day in three without any.
- **Keeping an eye on something** (`Lookout`). A window is read again and again, a few small questions a second to that app, without pictures and without AI. Percentages, spinners, “3 of 8”, words like *done* and *failed* in English and nine other languages, a button that comes alive: a small set of rules decides whether it is over, and prefers to be late rather than wrong. Only when nothing there shows clearly how far it is, Claude gets up to 120 of its texts, once at the beginning, and says which of them to watch. In Terminal it watches the program that is running, not the text. For the web it is a plan with a background Claude that can only search and read, and whatever it says is looked at a second time before you hear of it.
- **Work it could prepare** (`Auto`), from the names and times of what you had open.
- **Trouble on the screen** (`Ideas`): something could not be saved, an error, an app that no longer answers, a battery that is nearly empty, a call that is about to begin, or the same kind of thing copied by hand again and again. It also finds the suggestions under the empty field.

`First` is the first start: which question comes when, and what may be read already. `AtWork` is the card *what are you doing?*.

## What is where

| | |
|---|---|
| `Engine`, `Page`, `Eyes`, `Trail`, `TrailFeed` | controls, whole pages, live view, what you had open |
| `Tools`, `Steps`, `Ahead`, `Hands`, `Input`, `Keys` | the tools, the steps of `do`, early start, pointer and keyboard |
| `Mac`, `Sheet`, `Media`, `ClaudeApps` | macOS itself, Excel, pictures and recordings, Claude's own apps |
| `Safety`, `Meant`, `Orders`, `Elsewhere`, `KeyGate` | questions, what your words allow, names of buttons in other languages, stop, holding still |
| `Quiet` | which apps hold what is most your own, and what stays out of the log and of what other programs hear |
| `Strangers`, `KeptOut`, `KeptWords`, `KeptOutTraces` | who is connected and what they may do; apps to keep out of, the sentences that say so, and what such an app leaves in other places |
| `Agent`, `Hub`, `Parts`, `Jobs`, `Results`, `Mirror`, `Workspace` | the quick Claude, the conversation, its extra tools, background jobs, the files they made, the small live picture of the window Claude works in, Claude9's own window |
| `Plans`, `Runner`, `Unfinished` | schedule, handing over and going on |
| `Offers`, `Rounds`, `Lookout`, `Auto`, `Ideas`, `AtWork`, `First` | what Nine brings by itself, and the first start |
| `Ears`, `Voice`, `Turns`, `Talk`, `Senses` | hearing, voices, sentences, conversation |
| `Mind` | what it knows about you |
| `Instant`, `Local`, `Phrases` | everyday phrases without AI |
| `Island`, `IslandParts`, `EarSign`, `Pet`, `Companion`, `Ticker` | the notch, the sign, Nine, its swim to the button, the line in the corner |
| `Widgets`, `Pinned`, `Answers`, `Draft`, `Gallery*`, `Picker`, `Glass`, `PlansCard` | cards, cards that are still being written, widgets |
| `App`, `main`, `Server`, `Journal`, `Renewal` | the menu, the start, MCP and the socket, the feed of events, a newer build |
| `BenchTarget`, `SensesTest` | what the tests use |

## Building and changing it

`./build.sh` builds the app. macOS ties an app's permissions to its signature, and only a signature with a certificate stays the same over a rebuild. `tools/signing-certificate.sh` makes one on your Mac, once, and `build.sh` then finds it by itself; `SIGN_ID="…"` takes another one, `SIGN_ID=-` none.

That certificate lies in your login keychain, is good only for signing programs, is trusted by no other Mac, and its key cannot be exported. When `codesign` wants to use the key, macOS asks you: *Allow* asks again at the next build. *Always Allow* never asks again, but then every program you run could sign something in Claude9's name, and macOS would give it Claude9's permissions. In Keychain Access you can delete it (“Claude9 Local Signing”).

While Claude9 runs, it looks at its own file twice a minute. If another build lies there that is whole, Nine offers to restart (`Renewal`). When the running one is signed with a certificate, the new one has to be signed with the same. If you moved the app, to Applications for example, every new build has to be moved there too; switch *Open Claude9 When I Log In* off before and on again after. Claude Code is looked for in the usual places, then by your login shell.

The tests want a build of their own. Only that one listens to their switches (typing a command from outside, answering a question, another socket, a stand-in for Claude): in the app you use, any program could set them, so they are not in it at all.

```bash
./build.sh test                # into build/test
python3 bench/selftest.py      # tools and rules, on a small test window
python3 bench/typedtest.py     # typed commands, follow-ups, stop
python3 bench/localtest.py     # everyday phrases, without Claude
python3 bench/rulestest.py     # what your words allow, names of buttons, apps to keep out of, who is connected
python3 bench/asktest.py       # several programs at once: whose question comes first, who may undo what
python3 bench/talktest.py      # conversations, with a stand-in for Claude; what is said goes in as words
python3 bench/chattest.py      # typing back and forth while Claude works, Esc
python3 bench/sensetest.py     # hearing, with sound files in place of the microphone
python3 bench/turntest.py      # follow-ups, handing over, going on
python3 bench/plantest.py      # the schedule
python3 bench/offertest.py     # lines that Nine brings by itself
python3 bench/firsttest.py     # the first start
python3 bench/pagetest.py      # whole pages, pages that load slowly, clicks far down on them
python3 bench/viewtest.py      # the live view
python3 bench/filestest.py     # which files may be used
python3 bench/mediatest.py     # looking at files, writing down recordings
python3 bench/claudetest.py    # Claude's own apps: their permission questions stay with you
python3 bench/cardtest.py      # answers as cards, also while they are being written
python3 bench/widgettest.py    # every widget once
python3 bench/roundstest.py    # the regular looks, on invented mail and messages
python3 bench/watchtest.py     # keeping an eye on a window and on the web, with small windows of its own
python3 bench/renewtest.py     # a newer build in the place of the running one
python3 bench/uitest.py        # the notch, on your real screen, for about a minute
python3 bench/boxtest.py       # the typing box
python3 bench/presstest.py     # real clicks and keys on the notch
python3 bench/bench.py         # times
bench/logic/run.sh             # rules for work it prepares and for apps to keep out of
bench/jobs/run.sh              # background jobs, with a stand-in for Claude

python3 bench/agenttest.py     # a command from end to end with your own Claude; uses a little of your plan
python3 bench/handstest.py     # the real pointer and keyboard, for about 20 seconds
python3 bench/readbench.py     # how long reading your open apps takes; prints only sizes and times
```

Except for the last three, they use a private copy of the app, their own test window, invented data and a stand-in for Claude, so they cost nothing and leave your things alone (`selftest.py` opens Calculator for a moment; `--no-open` skips that). Tests that need the screen want the Mac unlocked and your hands off for a minute.

## Limits

- Chromium and Electron apps ignore clicks that are sent in the background to a bare point; their controls work, and so does the real pointer.
- Apps that tell macOS nothing about their controls (some games, some old or home-made apps) are seen only as pictures. That is slower and less exact.
- A page that first shows a browser check, or that builds itself very late, can be read too early.
- Password fields stay empty: it cannot sign in for you.
- Spaces, several displays and Stage Manager work, but were tested less than one plain display.
- Without a certificate (see [Building and changing it](#building-and-changing-it)) macOS forgets the permissions at every rebuild, although the switches in System Settings › Privacy & Security still stand on: switch Claude9 off and on there, or remove it with − and add it again.
- `learn me` needs Full Disk Access for messages and mail: switch Claude9 on in System Settings and open it again. Photos need a permission of their own. macOS gives them only to an app you started yourself.
- Weather, currency and “about” cards need the network and the services named in [Safety and privacy](safety-and-privacy.md).
- Excel steps are built on Excel's own scripting and are new.
- Whole tasks have never been scored against other products. What was timed is in the [README](../README.md#how-fast-is-it).
