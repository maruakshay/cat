# Maitry, the desktop cat

Maitry is a pixel-art black cat with yellow eyes who lives at the bottom of your Mac's screen. She walks, chases yarn, grooms,
naps, answers questions through Ollama or Claude, and reminds you to look after yourself.

![Maitry's poses](docs/poses.png)

## What she does

- Answers your questions in a small chat, through Ollama on your Mac or through Claude
- Roams the bottom of the screen all day, and rolls her eyes when you type
- Runs Pomodoro timers, reminders and sticky notes
- Teaches you a topic step by step
- Eats treats, chases yarn and hunts a laser dot
- Gets a Christmas tree and snow in December, with baubles to steal and snowballs to smash
- Remembers what you tell her, in a file you can read and edit
- Reminds you to sit up, rest your eyes and take breaks, if you turn on the camera

## Set it up

You need macOS 14 or later.

1. Install Apple's Command Line Tools, if you don't have them:

   ```bash
   xcode-select --install
   ```

2. Give her a brain. Either one works:
   - **Ollama** (free, runs on your Mac): install it from [ollama.com](https://ollama.com), open it, then get a model:

     ```bash
     ollama pull gemma4:e4b
     ```

   - **Claude**: install [Claude Code](https://claude.com/claude-code), then sign in with `claude auth login`.

3. Download and build her:

   ```bash
   git clone https://github.com/maruakshay/cat.git
   cd cat
   ./build.sh
   open Maitry.app
   ```

Press Shift-Option-A to say hello. Drag `Maitry.app` to Applications to keep it. She does not start with your Mac by
herself. For that, add her in System Settings > General > Login Items.

## Use it

| Do this | What happens |
|---|---|
| Shift-Option-A | Wakes the cat and opens the chat. Press again to close it. |
| Click the cat | Opens or closes the chat |
| Type, in any app | She rolls her eyes at you |
| Drag the cat | Picks her up. Let go and she drops to the floor. |
| Return / Esc | Sends your message / closes the chat |
| Right-click the cat, or use the menu bar cat | Sleep, new conversation, sound, camera, choice of brain, quit |

To make her bigger or smaller, change `pixel` at the top of `Sources/CatView.swift` and build again.

## Ask her to do things

| Type this | What happens |
|---|---|
| `start pomodoro`, `pomodoro 50/10`, `stop pomodoro` | Four focus rounds (25 minutes, or your own) with breaks. The clock shows in the menu bar. |
| `remind me to call mom at 6`, `in 20 minutes`, `every day at 9` | She tells you when it is time, and stays until you click. If you leave out the time, she asks. |
| `show my reminders` | Lists them. To delete one, right-click her and open Reminders. |
| `note: buy milk` | Sticks a note on your desktop. Edit, move, resize or recolor it. |
| `teach me recursion`, `help me understand loans` | A step-by-step lesson with examples and check questions. `stop lesson` ends it. |
| `here's a fish`, `have some chicken`, `treat` | Drops a treat. She runs over, eats it and purrs. |
| `let's play` | Drops a yarn ball that she chases and bats. Grab it and throw it for her. |
| `laser` | A red dot follows your mouse along the bottom, and she stalks and pounces on it for 30 seconds. `stop playing` ends a game. |
| `snowball`, `let's play in the snow` | Drops a snowball. She smashes it after a few hits, and a new one drops. |
| `shake the tree` | She runs to the Christmas tree, leaps at it and chases the bauble that falls out. |
| `let it snow`, `stop the snow` | Shows or hides the tree and the snow. |

You can also pet her: rub the pointer back and forth over her. By herself she also gets the zoomies and practices her pounce.

The chat buttons and the right-click menu do the same. Reminders need Maitry to be running. If she was closed, she tells
you when she next starts. Reminders and notes are saved next to `memory.md`.

## Christmas

From 1 December to 6 January a tree stands at the bottom of your screen and it snows. Maitry sinks into the snow, leaves
paw prints that slowly fill up, and now and then goes for the tree by herself. Click the tree to shake a bauble loose, or drag it to
another place. To choose for yourself at any time of the year, right-click her and use **Christmas tree and snow**. If Reduce
Motion is on in System Settings, no flakes fall.

## Brains

- **Ollama**: any model you have installed. The first launch picks one that runs on your Mac. Models marked "runs online" send your chat to Ollama's servers.
- **Claude**: uses the `claude` command and its sign-in. If the cat asks you to sign in, run `claude auth login` in Terminal.

## Memory

After each answer, Maitry looks for lasting facts in what you typed (your name, pets, work, likes, goals) and saves them
to `~/Library/Application Support/Maitry/memory.md`. She reads the file before every answer, also after a restart.

- Right-click her and choose **Open memory.md** to read, change or delete anything. Edits count from your next message.
- Tell her "forget that..." or correct her, and she updates the list.
- She keeps the newest 80 facts. She learns only from your messages, never from the camera, and is told to skip passwords and card numbers.
- The list is part of what she sends to the brain you picked, so with Claude or a model marked "runs online" it leaves your Mac.
- Turn off **Learn from our chats** to stop both saving and using it.

## Camera

With "Watch over me" on, the cat checks about two pictures a second for slouching, sitting too close, eyes that stay
mostly closed, repeated yawns, and 45 minutes without a break. It learns your normal posture in the first 20 seconds.

- Pictures are checked in memory on your Mac by Apple's Vision framework. They are never saved or sent.
- Short text notes ("sitting for 30 minutes, posture normal") go to the chat model only when it runs on your Mac.
- These are comfort reminders, not medical checks.
- macOS asks for camera permission again after each rebuild, because the app is not signed with a developer certificate.

## Developer checks

    CAT="Maitry.app/Contents/MacOS/DesktopCat"
    "$CAT" --selftest                          # wellness rules, with made-up samples
    "$CAT" --snapshot /tmp                     # every pose, to /tmp/poses.png
    "$CAT" --drive /tmp                        # runs the real app through a chat and a stroll
    "$CAT" --drive /tmp tools                  # the same for timers, reminders, notes and lessons
    "$CAT" --drive /tmp play                   # the same for treats and toys
    "$CAT" --drive /tmp winter                 # the same for the tree and the snow
    "$CAT" --sounds /tmp                       # every sound, as WAV files
    "$CAT" --learn ollama:gemma4:e4b /tmp/m.md "i have a dog" "?what pet do i have"
    "$CAT" --ask ollama:gemma4:e4b "hello"     # ask a model from the command line

## License

MIT. See [LICENSE](LICENSE).
