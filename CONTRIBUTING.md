# Helping with Claude9

Thank you. Write what you have found as an issue, a public note to this project: *Issues* at the top of the page on GitHub, then *New issue*. (You need a free GitHub account. A security hole goes [here](SECURITY.md) instead.) The most useful things first:

- **A sentence that went wrong.** What you said or typed, what it did, and what you had expected. Sentences are what most of the rules are tested with. Please replace names, addresses and numbers with invented ones.
- **An app in which it does not see or press things.** The name and version of the app, and what the control looks like.
- **How it hears you.** The voice part has only been tested with synthetic voices. How often does it take a talk in the room for a command? How often does it miss you?
- **Everyday phrases in your language.** Most of them only work in English.

## Changing the code

```bash
./build.sh test && python3 bench/selftest.py
```

[How it works](docs/how-it-works.md) says what is where and what each test covers. Please run the tests for the part that you changed, and say in the pull request which ones you ran and on which macOS.

A few rules:

- **Nothing from inside other products.** No decompiled code, no extracted prompts, icons or keys, from the ChatGPT app or any other. Public documentation, what you can see on the screen, and open source with a fitting licence are fine. Say where an idea came from; it goes into [NOTICE](NOTICE).
- **No new question without a good reason.** People stop reading questions when there are too many. And no question less where something is sent, deleted or paid for without the person having said so.
- **When in doubt, nothing is done.** That goes for what was heard, for a button that may have changed, and for a window that came to the front by itself.
- **The notch stays small.** One row, one line of words, at most one coloured button.
- **Nothing personal in tests.** Invented names and data; the real microphone, camera, calendar and messages are never used.
- Swift without packages. Comments in plain English that say why.

By sending a change you agree that it is published under the [MIT licence](LICENSE).
