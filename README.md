<p align="center">
  <img src="Resources/Logo.png" width="128" alt="Spark logo">
</p>

<h1 align="center">Spark</h1>

<p align="center"><b>Starting is the hard part. We made it the fun part.</b></p>

<p align="center">
  <a href="https://github.com/thatsyourbrain/spark/releases/latest/download/Spark.dmg"><b>⬇︎ Download Spark for Mac</b></a>
</p>

---

Spark is a tiny to-do app that lives in your Mac's menu bar, built to beat procrastination by removing friction.

- **Add a task in one second.** Press **Option + Space** anywhere, type *"email Kelly tomorrow at 3pm"*, and press Return. Spark works out the date and sorts the task into a category (School, Work, Health, and so on) on its own.
- **It nudges you until you start.** At the due time you get a reminder, and it keeps gently (then less gently) reminding you every 30 minutes until you begin.
- **Starting is rewarded, not finishing.** Press **Start** and you get a burst of confetti, a sound, a satisfying trackpad click and a streak. Getting going is the hard part, so that's what Spark celebrates.

Everything stays on your Mac. No account, no internet, no tracking.

## Install (2 minutes)

You need a Mac running **macOS 26 Tahoe** or newer.

1. **[Download Spark.dmg](https://github.com/thatsyourbrain/spark/releases/latest/download/Spark.dmg)**.
2. Open the downloaded file and **drag Spark into the Applications folder**.
3. Open **Applications** and double-click **Spark**.

### "Apple could not verify Spark…"

The first time, your Mac will probably show this warning. This is normal: Spark is a free, independent app and isn't registered with Apple's paid developer program yet. To open it:

1. Click **Done** on the warning.
2. Open **System Settings → Privacy & Security**.
3. Scroll down. Next to *"Spark was blocked…"*, click **Open Anyway**.
4. Enter your Mac password and click **Open Anyway** again.

You only have to do this once.

<details>
<summary><b>Prefer to skip the warning? Install with one line instead.</b></summary>

Open the **Terminal** app (press Command + Space, type *Terminal*, press Return), paste this line and press Return:

```bash
curl -fsSL https://raw.githubusercontent.com/thatsyourbrain/spark/main/install.sh | bash
```

It downloads the latest Spark, puts it in Applications and opens it. You can [read exactly what it does](install.sh) first.
</details>

## How to use it

| | |
|---|---|
| **Open Spark** | Click the **brain icon** in the menu bar (the number beside it is how many tasks are unfinished), or press **Option + Space** |
| **Add a task** | Type it and press **Return**: *"finish essay by friday 5pm"*, *"call mom tonight"*, *"gym tomorrow #health"* |
| **Close** | Press **Esc** or click anywhere else |
| **Rank it** | Add **#1** (most important) to **#5** (least): *"finish essay #1 #school"*. Ranked tasks sort to the top of their tag. Right-click a task → Priority to change it |
| **Block out time** | Give it a range: *"gym 5-6pm"*, *"study tomorrow 2pm to 4pm"*. It starts running by itself at the start time and shows the time left; check it off when you're done |
| **Start a task** | Click **Start** 🎉 (this stops its reminders) |
| **Snooze honestly** | From a notification or right-click → Snooze, pick a real time: *after lunch*, *this evening*, *tomorrow morning*. Spark shows how many times it's been snoozed |
| **Finish a task** | Click the circle next to it |
| **See everything** | Click **⤢** for the big board, sorted by category |
| **Settings** | Click **⚙** to pick a theme and change reminders, sound, haptics and more |
| **Bring in Apple Reminders** | ⚙ → General → Apple Reminders → **Import**. Your open reminders are copied in (Reminders itself isn't changed) |

**Nudges that land at the right moment.** Spark holds a reminder while you're in a calendar meeting and sends it when the meeting ends. If you step away from your Mac, it waits and gives you one nudge when you're back. Both can be turned off in ⚙ → Reminders.

### Why it feels good

Spark's rewards are built on how motivation actually works:

- **Every Start fires a neuron.** A pulse runs down the task and bursts into a golden spark, with a sound and a trackpad click, the instant you press.
- **Rewards vary.** Most starts are a normal spark, some are a bigger **Surge**, and about 1 in 20 is a **Rare spark** with a golden flare. Starting a task you've been avoiding is always at least a Surge.
- **Momentum.** Start several things in a row and each sound rises a note higher.
- **Ignition.** After you start, a ring fills over two minutes. Stick with it and it ignites 🔥.
- **Your network.** Every start lights a neuron and every finish wires two together. Click the brain at the top to see this week's network and past weeks.
- **Gentle streaks.** Your streak counts days you started something, and one missed day a week never breaks it.
- **A Sunday recap** tells you how many things you started that week.

When you mention a day but no time ("tomorrow"), Spark uses 9 AM. You can change that in Settings.

When a reminder pops up, you can press **Start** or **Snooze 1h** right on the notification.

## Questions

**I don’t see the brain icon in my menu bar.** If your menu bar is crowded, it may be hidden behind the notch. Press **Option + Space** or open Spark from Applications to see the board.

**I'm not getting reminders.** Open **System Settings → Notifications → Spark** and make sure notifications are allowed.

**Option + Space doesn't work.** Another app (such as Alfred or Raycast) may already use that shortcut.

**Does Spark start when I turn on my Mac?** Yes, by default. You can turn this off in Spark's Settings → *Open at login*.

**How do I uninstall it?** Quit Spark (click **⏻** in the menu bar window), then drag Spark from Applications to the Trash. To also delete your tasks, remove `~/Library/Application Support/Spark`.

**Is it safe?** Spark is open source: every line of code is in this repository. It never connects to the internet.

## For developers

Spark is a SwiftUI app built with Swift Package Manager. Only the Xcode Command Line Tools are needed, not Xcode.

```bash
./build.sh            # build, install to /Applications and launch
./build.sh release    # universal build → dist/Spark.dmg and dist/Spark.zip
build/Spark.app/Contents/MacOS/Spark --self-test   # checks rewards, sounds, haptics and real clicks
```

All reward tuning lives in `RewardConfig` (`Sources/Spark/RewardEngine.swift`). Sounds are in `Resources/Sounds` and can be regenerated with `swift scripts/make_sounds.swift`.

- Requires macOS 26 and Swift 6.
- Strength-controlled trackpad haptics use Apple's private `MultitouchSupport` framework, loaded at runtime with a fallback to `NSHapticFeedbackManager`. This works fine outside the App Store but would need to change for an App Store build.
- Tasks are stored as JSON in `~/Library/Application Support/Spark/`.

## License

[MIT](LICENSE) © thatsyourbrain
