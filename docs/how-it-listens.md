# How it listens

With *Always Listen* on, the microphone hears everything: a sentence for Claude9, a pause to think, a phone call, somebody else in the room. This page says how Claude9 tells them apart, why it does it this way, how well that works, and where it fails.

## Two questions

For every sentence Claude9 asks:

1. **Is it for me?**
2. **Is it finished?**

It acts only when both answers are yes. When it is not sure, it does nothing. A sentence that was wrongly left alone costs you one word (“Claude, …”). One that was wrongly taken does something nobody asked for.

What it judges not to be for Claude9 is not sent and not written down, and it is forgotten after a few seconds. Now and then its words can be seen in the notch for a moment and are taken away again. It can judge wrongly; how often is [below](#how-well-it-works).

## The ways that were looked at

| Way | Why (not) |
|---|---|
| Say its name before every sentence | Certain, but it is not a conversation |
| Listen for a while after each answer (smart speakers do it for about 8 seconds) | Natural when you are alone. With company it takes whatever is said next |
| Hold a key | Certain, but needs a hand. Kept as a choice |
| Recognise your voice | Rarely takes you for a stranger, but notices fewer than half of the strangers, and fewer still in a short command. Not enough alone |
| Judge the words and the situation | “Click the second one” is for a computer, “are you hungry?” is not. Good, but sometimes undecided |
| Watch with the camera whether you look at the screen | The camera would be on all the time |
| Let Claude decide in the cloud | Everything said in the room would leave your Mac. Never |

**What was picked:** words, situation and voice are weighed together, on your Mac. The name is needed only when that leaves a doubt: after a longer silence, with other people in the room, during a call, or while the Mac plays sound.

## When a sentence is finished

- A complete sentence is sent after the pause you chose in the C9 menu › Voice: 0.6, **0.9**, 1.6 or 2.6 seconds.
- A sentence that ends in the air (“OK so now type in the…”) is not sent, however long you think. What you say next is joined to it. After 45 seconds it is put out of sight, after 3 minutes it is forgotten.
- When the end is not clear, it waits one second longer.
- Your words stand in the notch while you speak. Click them, or press ⌃Space, and correct them before they are sent.

People pause for more than half a second in the middle of what they say about as often as not (Heldner & Edlund, 2010). A short fixed pause must cut them off. That was the fault of Claude9 up to 0.9.

## While it works or speaks

- “Stop”, “wait” and “no, I meant…” hold Claude's hands still at once, and act when the word is over: about a second after you began to say it.
- Anything else you say is added to the task it is on.
- When somebody else says “stop”, it often stops too: one word is too short to tell voices apart. A stop too many does no harm, because a task that was stopped can be continued.
- Before it sends, deletes or pays, a spoken “no” is enough to stop it. A “yes” needs a click, or ⌃Space, the arrow key and Return.

## The sign

One small sign beside the notch:

| Sign | Means |
|---|---|
| Three bars | It is listening. They move with your voice |
| Three grey dots | It is waiting: your sentence is not finished, you told it to wait, the next step is yours, the microphone is just starting, or it heard something that is probably not for it |
| Three orange dots going round | It is working |
| Crossed out | The microphone is muted (**⌃⌥M**) |

When none of this is so, the icon of the app that Nine is looking at stands there instead. A crossed-out eye means that it cannot or may not look at that app, a red hand that everything is stopped.

## How well it works

Tested with synthetic voices and invented conversations only. **Nobody has measured it with real people in a real room yet.** Measured once, with version 0.10; the sentences are not in this repository.

| | |
|---|---|
| Talking to somebody else, wrongly taken for a command | 1.6 % (3 of 184 sentences) |
| Clearly for Claude9, taken without the name | 76 % |
| Clearly for Claude9, but judged as meant for somebody else | 4 % (in the rest it was unsure and waited for its name) |
| End of a sentence judged rightly | 91 % (469 of 514) |
| Your own voice wrongly taken for a stranger's, after three sentences | 0.3 % |
| A stranger's voice noticed as one, in a sentence of usual length | 44 %. So more than half are not noticed by their voice; then the words and the situation decide |
| The same, in one short command | 24 % |
| Words on show after you began to speak | about 1 second |
| Sent after your last word (pause *Normal*) | about 1 second |

## Where it fails

- By the voice alone it notices fewer than half of the strangers, and in one short command only every fourth. The words and the situation decide the rest.
- “Claude opened the calendar”, told to somebody else, is taken for “open the calendar”.
- When it cannot tell whose voice it was, *send* and *delete* still need a click from you.
- During a call it only takes “stop”, its name, or the keys.
- macOS shows its orange dot for as long as the microphone is on. Mute takes it away.

## What stays on your Mac

Speech becomes text on your Mac. If there is no speech model for your language yet, a card offers to load Apple's, once.

To tell you from others it keeps numbers about how voices sound, in memory only. Those of about the last minute and a half and of the last eight sentences it heard stay until newer ones take their place or the microphone goes off, those of up to 40 sentences that were surely yours until you quit. They are never written to disk.

*Listen to What the Mac Plays* is a switch of its own and off at first. When it is on, what was said in videos and calls in the last minute and a half goes to Claude with each of your commands.
