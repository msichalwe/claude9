<p align="center"><img src="docs/images/hero.jpg" width="820" alt="He jumped. Nine didn’t. A screaming skydiver next to Nine, a small orange creature that looks out of the notch of a Mac, above the cards Weather, To-do and Translator"></p>

<h1 align="center">Claude9</h1>

<p align="center"><b>Nine lives in the notch of your Mac and lets Claude, the AI, use the Mac for you.</b><br>
Say or type what you want. Nine does it in front of you, and gives you the pointer back.</p>

<p align="center">
<a href="#try-it">Try it</a> · <a href="docs/things-to-say.md">Things to say</a> · <a href="docs/safety-and-privacy.md">Safety and privacy</a> · <a href="CHANGELOG.md">What is new</a>
</p>

> Free and open source, made by one person, not by Anthropic or OpenAI. It needs a Mac with Apple silicon and a paid Claude plan or an API key, and for now you build it yourself with a few lines in Terminal.

**Claude9** is the app. **Nine** is the small orange creature; when it sleeps, it curls up into a 9. **Claude**, the AI made by Anthropic, does the thinking. And the one who is screaming? [He is a joke about Skydive](#and-skydive), the helper from OpenAI that uses your computer for you.

Nine knows which window is in front. Tell it what you want, and it swims to the right button and presses it. Nothing that it sees is sent anywhere until you ask for something or say yes to one of its questions.

![The notch, moving: somebody types “write a haiku about the sea in TextEdit”, Nine opens TextEdit, writes and answers; then it points out two appointments at the same time](docs/images/notch.webp)

*This is the real notch. Only Claude is played by a stand-in, who thinks faster than the real one.*

![Six moments: Nine rests in the notch; a sentence is typed; it writes in TextEdit; it answers; it says that two appointments are at the same time; it asks before it clicks Send in Mail](docs/images/notch.png)

*Three orange dots mean that it is working. The button with the square stops it.*

## What it does

**It uses your Mac like you do.** Nine opens apps, clicks, types, scrolls, drags and uses menus, and shows you each step. Grab the mouse and it lets go; let go and it carries on.

**You can talk with it.** Press **Control-Space** (⌃Space) and type, or hold the two keys and talk. Nine hears you only while you hold them, unless you switch on *Always Listen* (menu **C9** at the top right of the screen, under *Voice*). Then it hears “stop”, “wait” and “no, I meant…” while it works. When it thinks that you are talking to somebody else, it sends nothing. It can be wrong now and then: [how it listens](docs/how-it-listens.md).

**Some steps stay yours.** Paying, signing in, a code from your phone: it hands them to you, watches for you to finish, and carries on by itself.

**There is a schedule.** “Every weekday at 8 summarise my unread mail.” “When a new PDF lands in Downloads, summarise it.”

**It speaks up when something needs you.** After your yes it looks at your mail, messages and calendar and tells you: somebody has been waiting for your answer since Monday, two appointments are at the same time. Or you tell it what to keep an eye on: “Ping me when the flight to Oslo is below 80 €.” It is one line in the notch, as a rule a few times a day. What you have not asked for waits while you type or talk. Say `only when I ask`, and it keeps quiet.

**Nine knows what you had open.** “Open that page about lamps again.” For 21 days it remembers, on your Mac, which windows, files and web pages you had open and when, but never what was in them. This is on from the start; you can switch it off in the C9 menu, under *Remember What I Work On*.

**Big work goes to a second Claude.** It writes code, does research and makes documents and videos in the background. It can work with your files, run commands and use the web, but it is not shown your screen. The result is put into *Documents › Claude9*, and Nine tells you.

**Answers you can look at.** A football team, a table, a chart or a place comes as a card beside your windows. There are also 54 widgets: weather, agenda, timer, translator, currency, to-do…

![Answers and widgets on glass](docs/images/cards.jpg)

*Examples with invented data.*

## Try it

There is no finished app to download yet: your Mac puts it together itself, with a few lines in Terminal. (Press ⌘Space, type *Terminal* and press Return. Paste a line, press Return, wait until it is done. If macOS warns of *Possible Malware*, as it does with lines from websites: compare yours with this page, and press *Paste Anyway* only if you trust it.)

**You need** a Mac with Apple silicon (M1 or later) and macOS 26.6 or newer; the Apple menu › *About This Mac* shows both. You also need a paid Claude plan (Pro or bigger): the free one does not include Claude Code. If you use an API key instead, sign in to Claude Code with your Anthropic Console account; then you pay for what Nine uses.

**First,** get these two:

1. Apple's free developer tools, version 26.6 or newer. Type `xcode-select --install`, press *Install* in the window that opens, and wait until it is done. If Terminal answers that they are already installed, look for newer ones in System Settings › General › Software Update. (You do not need the whole of Xcode. If you have it, update it in the App Store, open it once and accept its licence.)
2. Claude Code, through which Nine talks to Claude. [This guide for beginners](https://code.claude.com/docs/en/terminal-guide) shows how to install it and sign in. Then type `exit` to get back to Terminal. Claude9 does not read or keep your Claude credentials.

**Then** copy these four lines. They take a few minutes. At the very end macOS asks for the password of the “login” keychain, for something called `codesign`, so that Claude9 keeps its permissions when you build a newer version. Type the password with which you log in to your Mac, and press *Allow*, not *Always Allow* ([why](docs/how-it-works.md#building-and-changing-it)).

```bash
git clone https://github.com/msichalwe/claude9 && cd claude9
tools/signing-certificate.sh
./build.sh
open build/Claude9.app
```

Now Nine looks out of the notch, and you can close Terminal.

1. macOS asks for **Accessibility**. That is how Nine reads windows and presses buttons. Press *Open System Settings* and switch on *Claude9* in the list (the blue icon with the orange face).
2. Nine asks one question: *Shall I get to know you?* If you say yes, it reads your calendar, your contacts, what you typed to Claude Code and, once you have allowed that too, your messages and mail. (Notes, and when and where you took photos, only if you let Claude9 into those apps.) Pieces go to Claude, at once and then a few times a day. In return Nine writes like you, knows who Anna is and tells you what needs you. If you would rather not, do nothing: the line goes away and comes back once, on another day. (Your name and the apps you use most it notes anyway, as any program on a Mac could.)
3. Press **⌃Space** and type *what's on my screen?* (If that changes your keyboard language, the C9 menu shows which keys to press instead.)

macOS asks for most other permissions when Nine first needs them. After **Screen & System Audio Recording** quit Claude9 and open it again. For Messages and Mail Nine asks you itself: press *Open Settings*, switch on *Claude9* in the list (**Full Disk Access**) and choose *Quit & Reopen*. *Quit Claude9*, *Open Claude9 When I Log In* and all settings are in the C9 menu. The app lies in your home folder, under *claude9 › build*.

### First things to say

| Say or type | What happens |
|---|---|
| `open TextEdit and write a haiku about the sea` | It does it in front of you |
| `15% of 240` · `dark mode` · `take a selfie in 3 seconds` | Done at once, without asking any AI |
| `what's Chelsea's current squad?` | It looks it up and shows a card |
| `anything for me?` | It looks at what is new and names only what needs you (once you have let it get to know you) |
| `keep out of Photos` | It neither reads nor uses that app any more |

More: [Things to say](docs/things-to-say.md).

### Keys

| | |
|---|---|
| **⌃Space** (Control-Space) | Open the field. Hold it to talk. |
| **Esc** | Pause, while it works in front of you. Return goes on, Esc again stops. (If you have just typed or clicked in that app, press it twice.) |
| **⌃⌥⌘.** (Control-Option-Command-Period) | **Emergency stop.** Nothing is read or done until **you** press Resume. Try it once: another app can have these keys. (French and Belgian keyboards need ⇧ too.) |

## What it will not do without you

- **Pay.** You do that yourself. It presses *Pay* only when you have clicked *Allow* on a question about exactly that, each time anew.
- **Send or delete,** unless your own words asked for just that. “Send Ana the file” sends it; “what does this message say?” sends nothing.
- **Read passwords,** neither in password fields nor in the password managers it knows.
- **Answer permission questions,** neither macOS's nor Claude's own. Those are yours.
- **Use your screen while it is locked.** Background work goes on.

It recognises these moments by the names of buttons, and a small extra Claude judges what your words have told it to do. Both can get one wrong. For things that matter, choose C9 menu › *Ask Me First* › *Before every action*. Background jobs are told not to send, buy or delete, but nothing asks you in between.

**What leaves your Mac:** when you ask for something, your words, what Claude needs to see for it (the text in a window, sometimes a picture of it) and a little of what Nine knows about you and of what you had open go to Anthropic, through your own Claude Code. If you let Nine get to know you, pieces of your messages, mails and calendar go there too, by themselves, a few times a day. Close what it should not see, or keep it out of that app. The weather, currency and “about” cards ask public services on the web. Claude9 has no server, no account and no analytics of its own. The details are in [Safety and privacy](docs/safety-and-privacy.md).

## How fast is it?

Simple commands happen at once. For everything else you wait one to three seconds until Claude's first step.

Whole tasks, timed once or twice with versions 0.11 and 0.12 (examples, not a promise):

| | |
|---|---|
| Look up a football team on the web and show all 30 players on a card | 9 seconds |
| Fill in a booking form with 15 answers, without sending it | about half a minute |
| Repair a small program whose tests fail | 39 seconds |

## And Skydive?

Skydive is OpenAI's helper in the ChatGPT app. It is good, and it is the reason this exists. [OpenSkydive](https://github.com/Mars-CRM-Agent/OpenSkydive) is good too, and Nine's clicks in the background use a technique that is described in its source code.

- **Nobody has raced Claude9 against them yet,** so there is no “faster than” here.
- **What you get here:** Claude, in the notch, with a conversation that goes on while it works, a schedule, and answers on cards, all of it open source. (So is OpenSkydive, and it works with Claude as well.)
- **What they do better:** more people have tried them, on more machines, and neither has to be built first. Both also run on Windows (OpenSkydive as a preview), and OpenSkydive on older versions of macOS.

Claude9 was made without looking inside the ChatGPT app. [NOTICE](NOTICE) says where ideas came from.

## Where it is weak

- One person's project, tested on one Mac (macOS 26.6).
- The voice part has only been tested with synthetic voices, and it noticed a stranger's voice in fewer than half of the sentences. In the rest it goes by the words, and that can go wrong. When unsure it does nothing until you say its name.
- Plans run only while the Mac is awake and Claude9 is open.
- Claude makes mistakes. Watch it, and remember the emergency stop.
- The interface is in English. Claude understands other languages, but what is done at once works in English, and partly in German.

The full list is in [How it works](docs/how-it-works.md#limits).

## Questions

**Do I need a notch?** No. Without one Nine sits at the middle of the top edge.

**Can I go on working while it does something?** At first it borrows your pointer. Switch off *Work Where I Can See It* in the C9 menu, and it works in the background with a pointer of its own.

**Does it use up my Claude plan?** All that Nine asks Claude counts against the plan or API key that Claude Code is signed in with: your commands (they go to Opus, a big Claude, unless you choose a smaller one in the C9 menu), the work in the background, and what Nine looks up by itself after your yes. How much of a plan a day takes has not been measured yet. (But if you open Claude9 from a Terminal in which `ANTHROPIC_API_KEY` is set, that key pays.)

**Is that allowed?** Anthropic lets people use their plan in Claude Code, which is what Claude9 starts, and asks makers of other programs to use API keys ([their rules](https://code.claude.com/docs/en/legal-and-compliance)). Nobody there has looked at Claude9. With an API key you are on the safe side.

**⌃Space does nothing, or changes my keyboard language.** Something else has that key. If it is macOS, the C9 menu shows other keys that work instead. To get ⌃Space back, switch off *Select the previous input source* in System Settings › Keyboard › Keyboard Shortcuts › Input Sources, and open the C9 menu once. If the menu shows ⌃Space, it is another app: give that one another shortcut.

**It says that it has no permission, but I switched it on.** That happens after a build without the certificate. Switch it off and on again.

**The build stops with an error.** If Apple's tools are missing or too old, its first line says so, and what to do. (If you have Xcode, update that instead.) If it is something else, please report it with the last lines that Terminal shows.

**Can it take something back?** `undo that` takes back what it did directly in macOS. Inside an app press ⌘Z yourself. A message that was sent is sent.

**How do I get a new version?** In Terminal type `cd claude9`, then `git pull`, then `./build.sh`. macOS asks for the password for `codesign` again, and then Nine offers to restart. (If you have moved the app, move the new one there too.)

**Can other AI programs use it?** Yes, through MCP, a common way for AI programs to use other programs: [how to connect them](docs/mcp.md).

**How do I get rid of it?** [Like this.](docs/safety-and-privacy.md#how-to-get-rid-of-it)

**It did something wrong.** Please report it: *Issues* at the top of this page, then *New issue* (you need a free GitHub account). The log helps: C9 menu › *Show Action Log*. Nothing that you typed is in it, but it can name files, websites and people: look through it first. (A security hole goes [here](SECURITY.md) instead.)

## The film

<p align="center"><a href="https://www.youtube.com/shorts/7w_sYI1UCSo"><img src="docs/images/film.jpg" width="720" alt="Three stills of the film: a clay skydiver who screams, Nine asleep in the notch while a card translates the scream into Spanish, and the words 54 WIDGETS. Click to watch it on YouTube."></a></p>

He jumped. Nine didn't. [Watch it on YouTube](https://www.youtube.com/shorts/7w_sYI1UCSo) (38 seconds, with sound).

It is all digital clay: scripts in Blender model every figure, the music is computed too, and Claude wrote both. No stock, no generated footage. The scenes of the app are simulated and shortened. In the film your mouse has the day off, and Nine asks before it sends. In the app it borrows your pointer at first, and does not ask when your own words already told it to.

## Helping

A sentence that went wrong, an app it cannot use, a phrase in your language: [all of that helps](CONTRIBUTING.md).

## Licence

[MIT](LICENSE). The weather comes from Open-Meteo, whose free service is only for non-commercial use ([NOTICE](NOTICE)). Built with Claude Code, but not affiliated with, endorsed by or sponsored by Anthropic or OpenAI. Claude and Claude Code are trademarks of Anthropic, PBC; other product names belong to their owners.
