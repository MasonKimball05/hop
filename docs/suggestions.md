# How Hop's suggestions work

The launcher's suggestions come from a small statistical model that runs on your Mac. It
isn't a neural network and doesn't ask Claude: it counts things, turns the counts into
probabilities, and learns which probabilities to believe. The code is
[Habits.swift](../Sources/HopCore/Habits.swift) (counting and learning) and
[Suggestions.swift](../Sources/HopCore/Suggestions.swift) (predicting).

## 1. Count

When an app has been in front for five seconds, Hop adds one to:

- **its count for this hour**, with weekdays and weekends apart (48 slots);
- **its count with each app used in the last 15 minutes**.

Something chosen in Hop also counts, double, with the app that was in front. Switching
back and forth counts once. There's no record of what was opened when, only totals.

Counts **fade**: each is multiplied by `0.5 ^ (days / 30)`, so a month-old habit counts half
as much as today's. This is *exponential decay*, and it's how the model follows a change of
routine without being told.

## 2. Turn counts into chances

Four clues each answer "how likely is this app next?" with its share of what they've seen:

| Clue | Looks at |
|---|---|
| Time of day | this hour; the hours either side count half, the other kind of day a quarter |
| App in front | what's used with it |
| Apps just used | what's used with the last three |
| Use overall | everything |

Shares go wrong when there's little to go on: after one observation, the share is 100%. So
each clue leans on the overall share until it has enough of its own:

    chance = (times seen by this clue + 5 × overall share) / (everything this clue has seen + 5)

Say Terminal is 10% of everything you use. After 2 sightings with VS Code, both Terminal,
the chance is (2 + 0.5) / (2 + 5) = 36%, not 100%. After 60, 45 of them Terminal, it's
(45 + 0.5) / 65 = 70%, close to the plain 75%. This is *Bayesian smoothing* (a Dirichlet
prior, if you want to look it up): start with a belief, and let evidence outweigh it.

## 3. Learn which clue to trust

The final chance is the four mixed together:

    chance = trust(time) × chance(time) + trust(front) × chance(front) + …

Nobody sets those trusts by hand after the start. Each time you open something, Hop looks at
the chance each clue *had* given it, and multiplies that clue's trust by it, then scales them
to add up to 1:

    new trust ∝ old trust × the chance it gave to what you did

That's *Bayes' rule*, applied to the clues themselves. If time of day gave Mail 40% and the
app in front gave it 10%, and you open Mail, time of day's trust grows fourfold against the
other's. 3% is shared out evenly each time, so a clue that was wrong for a while can recover.
If you live by the clock, time of day wins; if you work in pairs of apps, the app in front
does. Settings ▸ Launcher ▸ Suggestions shows the current trusts.

### In a focus session

During a focus session there's a fifth clue: what you've used in sessions before. Ones with
the same name count in full and others a quarter, so "calc" knows most about calc and a
little about focusing. It only has something to say part of the time, so it isn't mixed in
with the four. It's weighed against them:

    chance = (1 − trust(sessions)) × the four mixed + trust(sessions) × chance(sessions)

and that trust is learned by the same rule, only during sessions. The names of your sessions are kept with the counts, and fade with them.

## 4. Starting with nothing

A new model knows nothing (the *cold start* problem). So there's a built-in list of which
apps are for coding, writing, design and browsing, and which commands suit each. It's added as
12 *pretend observations*, and shrinks as real ones arrive:

    pretend observations = 12 × (1 − real observations with this app / 30)

At 30 it's zero, for that app, commands included. It comes back only for an app you've hardly
used, or haven't in a long while. What you've chosen in Hop before works the same way for
overall use, at 5 pretend observations, and gets outweighed rather than removed.

## 5. What you say

Related apps (Settings ▸ Launcher) aren't statistics: while one app in a group is open, the
others come first, up to four, the likeliest first. They never fade. What you choose for focus
sessions isn't either: it has its own place above the suggestions, in the order you gave it.

## 6. Does it work?

`foreseesMoreThanTheMostUsedApps` in the tests makes up people with a routine and one random
switch in six, trains on four weeks, and checks the next two. The app opened next was among
the suggestions 81% of the time, against 48% for the four most used apps. Those people are
tidier than real ones, so expect less; the point is the comparison. Always comparing with a
simple method (a *baseline*) is how you tell whether a clever one earns its place.

## Try changing it

| In the code | Does |
|---|---|
| `Habits.halfLife` | how fast it forgets |
| `Prediction.caution` | how much evidence it wants before believing a clue |
| `share` in `learnTrust` | how quickly trust can move back |
| `Suggestions.enough` | when the built-in guesses are gone |

Change one, run `swift test --filter HopCoreTests`, and see what breaks.

Worth reading about next: naive Bayes classifiers, mixture of experts, and multi-armed
bandits (which also try things you haven't picked, to learn more).
