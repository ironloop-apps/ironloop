# The soak

Plays random but realistic orders of events against the app's own logic, for as long as it is given, and
reports the orders after which something is wrong. It runs on Linux, without a network, and is never part
of the app: `project.yml` doesn't know it, and `Package.swift` adds it on Linux only.

## Running it

    Soak/build.sh                                        # prints the path of the program
    soak run --seconds 600 --seed 1 --cores 4 --out DIR [--commit ID]
    soak replay --id ID --out DIR                        # a finding of DIR/result.json, step by step
    soak replay --seed S --out DIR                       # any situation, by its own seed

`soak` is the `IronloopSoak` program. `run` ends with 0 also when it found something, with 1 when it couldn't
run or write, and with 2 for wrong options. It writes only in DIR: `result.json`, and `work/` while it
runs. The shortening of what was found last may take 20 seconds longer than `--seconds`. Give
`--commit` where there is no git; otherwise it asks git.

A seed says everything: the same `replay` gives the same story. A `run` with the same seed plays the same
situations in the same order, and how many it gets through depends on the machine. Use another seed
every night. A seed belongs to a build: after a change here or in the app, it can be another story.

`result.json`:

    app, commit, seconds, seed      the seed of the run
    areas                           what was played
    situations                      how many, and situationsByArea for each
    findings                        at most 20
      id                            the same for the same rule broken by the same kinds of events, on any night
      area, rule                    what should always hold, in plain English
      steps                         the shortest order that breaks it, one line each, with the time
      expected, got
      seed                          the situation it was found in

## What it plays

- **Medicines** and **Sync and restore**: taking, skipping and undoing from every place that can (the
  screen, a widget's late tap, the lock screen, "took my meds"), refills and counting, changed plans,
  midnight, other time zones and the days clocks change, on two devices that sync now and then, partly,
  or not at all; and backups put back in between.
- **Bills**: paid, undone, taken back, moved, with another repeat, over month ends, leap years and time zones.
- **Putting a backup back**: real files, with the app closed after any move, a move that fails, or a
  database that doesn't open.
- **Gym log**: ticked, changed, left open, finished by hand or by itself.
- **Updating from an older version**: its doses, stock, course, bill and ticks, which have no time zone, met by this
  version at home, on a trip or just after a clock change, and then used at home and away.

Every situation is ended twice, with either device syncing first, and has to end the same. An order that
breaks a rule is shortened to the fewest and plainest events before it is reported. A crash, or logic
that never finishes, is a finding too.

## How it works

`sources.txt` lists the app's files, or the parts of them between two texts, that are played against:
a folder with a colon, then its files.
`Gather` copies them in at every build, so it is always today's logic; it turns each `@Model` into a
plain class and changes nothing else. When a listed text is gone from its file the build stops and says
which one: point `sources.txt` at the new one.

`Run/StandIns.swift` and `Run/Store.swift` stand in for Apple's side: the clock, ids, settings, reminders
(64 at most), SwiftData and iCloud. iCloud is taken to work like this: a record added anywhere is
everywhere, one deleted anywhere is gone, and of a record changed on two devices the last one sent wins
whole.

It can't see: screens, and the few lines of logic inside them that are repeated here by hand (editing a
medicine or a bill, ticking and finishing a workout); real SwiftData, CloudKit and Keychain; Calendar,
Health, widgets and the Vault; the exercise library; and anything the rules don't say.

## What the app doesn't promise

The rules are quiet about these. They come from how iCloud keeps a record, or from days it has to stop at:

- A medicine changed on both devices between two syncs is one of the two, whole: also when one of them only
  put away a course that was over. Then its doses can be under the times of the other.
- The stock follows doses of the last 14 days by itself, and undos are kept for 90.
- An older version of the app that undoes a dose leaves the stock one too high; no dose is lost.
- A dose planned for the hour a clock skips is at another time where it doesn't.
- Updated on a trip, it isn't known at first where the old doses were taken. Until you are home they are shown at the
  time that moment has there, and one that lands exactly on a dose marked on the trip is taken for the same one.
- A workout that two devices were at closes by itself after half a day, not after four hours, and its last
  details are settled as they hear of each other.

## Adding a rule or an event

A rule is one line where it should hold: `stage.check("key", holds, "What always holds", expected: …, got: …)`.
The key names it in an id, so keep it. Before calling something a fault, read the code and its tests:
where the app promises less, the area says so (`stockUnsure`, `unsure`) and the rule stays quiet.

An event is a case in the area's `Do`, with how often it comes up and its `kind`: events of one kind
break a rule for the same cause. An area is a class that follows `Area`, listed in `Search.areas` with
its share in `Search.shares`.
