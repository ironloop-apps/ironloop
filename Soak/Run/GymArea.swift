import Foundation

/// Workouts on two devices: ticked, changed, left open, finished by hand or by themselves.
@MainActor
final class GymArea: Area {
    static let title = "Gym log"

    // how many finished workouts there are already; the hour it begins
    static let setup = [3, 2]

    enum Do: Int, CaseIterable { case start, tick, weight, addSet, removeSet, swapOut, finish, close, open, discard, killed, wait, sync, app, meet }

    static let ops: [Op] = Do.allCases.map { d in
        switch d {
        case .start: Op(name: "start", weight: 12, a: 3, kind: "start")
        case .tick: Op(name: "tick", weight: 34, a: 4, b: 3, kind: "tick")
        case .weight: Op(name: "weight", weight: 9, a: 4, b: 3, kind: "change")
        case .addSet: Op(name: "addSet", weight: 4, a: 4, kind: "change")
        case .removeSet: Op(name: "removeSet", weight: 4, a: 4, kind: "change")
        case .swapOut: Op(name: "removeExercise", weight: 2, a: 4, kind: "change")
        case .finish: Op(name: "finish", weight: 6, kind: "finish")
        case .close: Op(name: "close", weight: 7, kind: "close")
        case .open: Op(name: "open", weight: 6, a: 2, kind: "open")
        case .discard: Op(name: "discard", weight: 2, kind: "discard")
        case .killed: Op(name: "killed", weight: 3, kind: "killed")
        case .wait: Op(name: "wait", weight: 16, a: 9)
        case .sync: Op(name: "sync", weight: 12, a: 6, kind: "sync")
        case .meet: Op(name: "meet", weight: 7, kind: "sync")
        case .app: Op(name: "app", weight: 5)
        }
    }

    init() {}

    private struct Tick: Equatable { var weight: Double, reps: Int, at: Date }
    private struct Truth {
        /// Sets that are ticked, as you left them.
        var ticked: [UUID: Tick] = [:]
        var edited = false
        var discarded = false
        /// Finished with the button.
        var byHand = false
        /// Both devices had a hand in it while they couldn't know of each other.
        var unsure = false
        var by: Set<Bool> = []
        /// The devices it was open on.
        var on: Set<Bool> = []
        /// The last thing done on it that both devices know of.
        var agreed = Date.distantPast
    }
    private var truth: [UUID: Truth] = [:]
    var memory: Any {
        get { truth }
        set { if let t = newValue as? [UUID: Truth] { truth = t } }
    }
    private var stage: Stage!

    /// One that is put away isn't shown anywhere.
    private func sessions(_ d: Device) -> [WorkoutSession] {
        d.context.rows(WorkoutSession.self).filter { $0.isFinished || $0.isOpen }
    }
    private func shown(_ d: Device) -> WorkoutSession? { d.context.rows(WorkoutSession.self).first { $0.id == StaleWorkout.onScreen } }
    private func ticked(_ s: WorkoutSession) -> [UUID: Tick] {
        Dictionary(s.sets.filter(\.done).map { ($0.id, Tick(weight: $0.weight, reps: $0.reps, at: $0.loggedAt ?? s.startedAt)) }, uniquingKeysWith: { a, _ in a })
    }

    func play(_ s: Situation, on stage: Stage) async {
        self.stage = stage
        stage.begin(zone: 0, day: (2027, 1, 11), minute: [1080, 1420][s.setup[1]], skew: 0, seed: 3)
        for n in 0..<s.setup[0] {
            let past = begin(BeginnerProgram.days[n % 2], stage.phone, at: Date.now.addingTimeInterval(Double(n - 5) * 2 * 86_400))
            for set in past.sets { set.done = true; set.loggedAt = past.startedAt.addingTimeInterval(600) }
            past.finishedAt = past.startedAt.addingTimeInterval(3600)
            truth[past.id] = Truth(ticked: ticked(past), edited: true, agreed: stage.now)
        }
        if s.setup[0] > 0 { stage.say(nil, "\(s.setup[0]) workouts are done already") }
        for d in stage.devices {
            d.enter()
            d.mirror.send(d.context, stage.cloud)
            d.mirror.receive(d.context, stage.cloud)
        }
        stage.phone.enter()
        for (i, step) in s.steps.enumerated() {
            stage.step = i
            stage.pass(25)
            await perform(step)
            check(Device.here)
        }
        stage.step = s.steps.count
        // Put away before the end: what is on a screen is never tidied.
        for d in stage.devices {
            await stage.use(d)
            StaleWorkout.onScreen = nil
        }
        stage.pass(5 * 3600)
        stage.say(nil, "Both are put away, and 5 hours pass")
        apart()
    }

    /// Another device closes a workout after 12 hours without news of it (`StaleWorkout.idleElsewhere`);
    /// what you did on it without a connection for that long may go with it.
    private func apart() {
        if stage.inStep { for id in truth.keys { truth[id]!.by = []; truth[id]!.agreed = max(truth[id]!.agreed, truth[id]!.ticked.values.map(\.at).max() ?? .distantPast) } }
        for (id, t) in truth where stage.now.timeIntervalSince(t.agreed) > StaleWorkout.idleElsewhere - 600 {
            if stage.devices.contains(where: { sessions($0).contains { $0.id == id && !$0.isFinished } }) || !t.by.isEmpty { truth[id]!.unsure = true }
        }
    }

    /// As `GymView.start`.
    private func begin(_ day: ProgramDay?, _ d: Device, at: Date) -> WorkoutSession {
        let s = WorkoutSession(dayID: day?.id ?? GymPlan.freeDayID, startedAt: at)
        s.title = day?.title ?? "Workout"
        d.context.insert(s)
        for slot in day?.slots ?? [] {
            WorkoutSets.addSets(to: s, exerciseID: slot.exerciseID, prescription: slot.prescription, history: GymHistory(sessions(d)))
        }
        StaleWorkout.recordInitial(s)
        return s
    }

    private func name(_ s: WorkoutSession) -> String { "the workout of \(Stage.day(s.startedAt)) \(Stage.time(s.startedAt))" }

    private func perform(_ step: Step) async {
        let d = stage.devices[step.dev]
        await stage.use(d)
        apart()
        func touch(_ s: WorkoutSession) {
            truth[s.id]!.edited = true
            truth[s.id]!.by.insert(d.isPad)
            if truth[s.id]!.by.count == 2 { truth[s.id]!.unsure = true }
        }
        switch Do(rawValue: step.op)! {
        case .start:
            await stage.open(d)
            // While one is open it offers to go on with that.
            guard shown(d) == nil, !sessions(d).contains(where: { !$0.isFinished }) else { return }
            let day: ProgramDay? = step.a == 2 ? nil : BeginnerProgram.days[step.a]
            stage.say(d, "start \(day?.title ?? "an empty workout")")
            let s = begin(day, d, at: .now)
            StaleWorkout.opened(s)
            truth[s.id] = Truth(on: [d.isPad], agreed: stage.now)
        case .open:
            await stage.open(d)
            guard shown(d) == nil, let s = sessions(d).filter({ !$0.isFinished }).sorted(by: { $0.startedAt > $1.startedAt }).first else { return }
            stage.say(d, "open \(name(s)) again")
            StaleWorkout.opened(s)
            truth[s.id]!.on.insert(d.isPad)
        case .tick:
            await stage.open(d)
            guard let s = shown(d), !s.isFinished, let id = exercise(step.a, s) else { return }
            let sets = s.sets(for: id)
            guard !sets.isEmpty else { return }
            let set = sets[step.b % sets.count]
            stage.say(d, "\(set.done ? "untick" : "tick") set \(set.index + 1) of \(id)")
            // As `SetRow`'s button.
            set.done.toggle()
            set.loggedAt = set.done ? StaleWorkout.tickTime(s) : nil
            StaleWorkout.ticked(s)
            touch(s)
            truth[s.id]!.ticked[set.id] = set.done ? Tick(weight: set.weight, reps: set.reps, at: .now) : nil
        case .weight:
            await stage.open(d)
            guard let s = shown(d), !s.isFinished, let id = exercise(step.a, s) else { return }
            let sets = s.sets(for: id)
            guard !sets.isEmpty else { return }
            let set = sets[step.b % sets.count], old = set.weight, before = ticked(s)
            set.weight += 2.5
            stage.say(d, "set \(set.index + 1) of \(id) is \(set.weight) kg")
            let rows = sets.map { SetCarry.Row(index: $0.index, done: $0.done, value: $0.weight) }
            for i in SetCarry.followers(after: set.index, old: old, in: rows) { for other in sets where other.index == i { other.weight = set.weight } }
            touch(s)
            if set.done { truth[s.id]!.ticked[set.id]?.weight = set.weight }
            let now = ticked(s)
            stage.check("gym.carry", before.allSatisfy { $0.key == set.id || now[$0.key] == $0.value }, "Changing one set leaves the sets already done alone", expected: "the same", got: "another one changed")
        case .addSet:
            await stage.open(d)
            guard let s = shown(d), !s.isFinished, let id = exercise(step.a, s) else { return }
            let last = s.sets(for: id).last
            stage.say(d, "add a set of \(id)")
            s.sets.append(LoggedSet(exerciseID: id, index: (last?.index ?? -1) + 1, weight: last?.weight ?? 0, reps: last?.reps ?? 8))
            touch(s)
        case .removeSet:
            await stage.open(d)
            guard let s = shown(d), !s.isFinished, let id = exercise(step.a, s), let last = s.sets(for: id).last(where: { !$0.done }) else { return }
            stage.say(d, "remove the last open set of \(id)")
            d.context.delete(last)
            touch(s)
        case .swapOut:
            await stage.open(d)
            guard let s = shown(d), !s.isFinished, let id = exercise(step.a, s) else { return }
            stage.say(d, "remove \(id) from the workout")
            for set in s.sets(for: id) {
                truth[s.id]!.ticked[set.id] = nil
                d.context.delete(set)
            }
            s.order.removeAll { $0 == id }
            touch(s)
        case .finish:
            await stage.open(d)
            guard let s = shown(d), !s.isFinished, WorkoutLeavePolicy.canFinish(doneCount: s.sets.filter(\.done).count) else { return }
            stage.say(d, "finish it")
            // As `WorkoutView.finish`.
            for set in s.sets where !set.done { d.context.delete(set) }
            let at = s.sets.filter(\.done).map { $0.loggedAt ?? s.startedAt }
            s.startedAt = StaleWorkout.begin(startedAt: s.startedAt, doneAt: at)
            s.finishedAt = StaleWorkout.end(startedAt: s.startedAt, doneAt: at, now: .now)
            StaleWorkout.settled(id: s.id)
            StaleWorkout.onScreen = nil
            truth[s.id]!.byHand = true
            touch(s)
        case .close:
            guard let s = shown(d) else { return }
            await stage.open(d)
            let id = s.id, mine = ticked(s), drop = !s.isFinished && WorkoutLeavePolicy.onLeave(isUntouched: StaleWorkout.isUntouched(s)) == .discardUntouched
            stage.say(d, "leave it with the X")
            if drop { StaleWorkout.putAway(s, context: d.context) }
            StaleWorkout.onScreen = nil
            let t = truth[id]!
            rule(id, "gym.leave", !drop || mine.isEmpty, "Leaving a workout never throws away a ticked set", expected: "it stays", got: "it is gone")
            if !t.edited, !t.unsure { rule(id, "gym.leaveUntouched", drop || s.isFinished || t.by.contains(!d.isPad) || !startedHere(id, d), "A workout you started and left without touching it leaves nothing behind", expected: "it is gone", got: "it stays") }
        case .discard:
            guard let s = shown(d) else { return }
            await stage.open(d)
            stage.say(d, "delete the workout")
            truth[s.id]!.discarded = true
            StaleWorkout.settled(id: s.id)
            d.context.delete(s)
            StaleWorkout.onScreen = nil
        case .killed:
            guard StaleWorkout.onScreen != nil else { return }
            stage.say(d, "iOS closes the app in the background")
            d.watch.left()
            StaleWorkout.onScreen = nil
        case .wait:
            let w = Stage.waits[step.a]
            stage.say(nil, w.1)
            stage.pass(w.0)
            apart()
        case .sync:
            let way = Stage.Way(rawValue: [0, 0, 0, 1, 2, 3][step.a])!
            stage.say(d, Stage.ways[way.rawValue])
            await stage.sync(d, way)
        case .meet:
            stage.say(nil, "both devices sync with iCloud until they agree")
            await stage.meet()
            await stage.use(d)
        case .app:
            guard d.watch.inFront == nil else { return }
            stage.say(d, "you open Ironloop")
            await stage.open(d)
        }
    }

    /// Whether this device knows how it began; another one never throws it away.
    private func startedHere(_ id: UUID, _ d: Device) -> Bool { (d.defaults.dictionary(forKey: "gym.initialSessions") ?? [:])[id.uuidString] != nil }

    private func exercise(_ n: Int, _ s: WorkoutSession) -> String? {
        let ids = s.exerciseIDs
        return ids.isEmpty ? nil : ids[n % ids.count]
    }

    /// Begun on one device and continued on the other is one thing that goes wrong in several ways.
    private func rule(_ id: UUID, _ key: String, _ ok: Bool, _ text: String, expected: String, got: String) {
        let both = truth[id]?.on.count == 2
        stage.check(both ? "gym.handed" : key, ok, both ? "A workout begun on one device and continued on the other keeps every ticked set, and its times" : text, expected: expected, got: got)
    }

    private func ends(_ s: WorkoutSession, _ key: String) {
        let last = s.sets.filter(\.done).compactMap(\.loggedAt).max() ?? s.startedAt
        rule(s.id, key, s.finishedAt! >= s.startedAt && s.finishedAt! >= last && s.finishedAt! <= stage.now, "A workout ends after its last set and not in the future",
             expected: "between \(Stage.clock(last)) and \(Stage.clock(stage.now))", got: Stage.clock(s.finishedAt!))
    }

    /// Holds on a device at any time.
    private func check(_ d: Device) {
        for s in sessions(d) where s.isFinished {
            let done = s.sets.filter(\.done), t = truth[s.id]
            guard t?.unsure == false, !stage.devices.contains(where: { $0.halfway || $0.sentHalf || $0.gotHalf }) else { continue }
            if t?.byHand == true, t?.on.count != 2 { rule(s.id, "gym.open", done.count == s.sets.count, "A finished workout has no open sets", expected: "none", got: "\(s.sets.count - done.count) open") }
            // Its only tick can have been taken back on the other device: it stays, for you to delete.
            if t?.on.count != 2 { rule(s.id, "gym.empty", !done.isEmpty, "A finished workout has at least one ticked set", expected: "one or more", got: "none") }
            // Closed by one device while the other goes on: that is put right as they hear of each other, see `checkEnd`.
            if t?.on.count != 2 { ends(s, "gym.end") }
        }
        let ids = sessions(d).flatMap { $0.sets.map(\.id) }
        stage.check("gym.twice", Set(ids).count == ids.count, "No set is there twice", expected: "once", got: "twice")
        // What this device ticked itself is there. With only half of the news in, a workout put away elsewhere is out of
        // sight until the rest is in.
        guard !d.halfway else { return }
        for (id, t) in truth where !t.discarded && !t.unsure && t.by == [d.isPad] {
            guard let s = sessions(d).first(where: { $0.id == id }) else {
                rule(id, "gym.lost", t.ticked.isEmpty, "A workout with ticked sets is never lost", expected: "\(t.ticked.count) sets", got: "the workout is gone")
                continue
            }
            let now = ticked(s)
            rule(id, "gym.ticks", now == t.ticked, "Ticked sets stay as you ticked them", expected: "\(t.ticked.count) ticked", got: now.count == t.ticked.count ? "changed" : "\(now.count) ticked")
        }
    }

    func checkEnd() -> [String: String] {
        var out: [String: String] = [:]
        // Always, also where it isn't sure any more which ticks came through.
        for d in stage.devices {
            let hidden = d.context.rows(WorkoutSession.self).filter { $0.putAwayAt != nil && $0.sets.contains(where: \.done) }
            stage.check("gym.hidden", hidden.isEmpty, "Once both devices have synced, no workout with ticked sets is out of sight",
                        expected: "none", got: "\(hidden.count) on the \(d.isPad ? "iPad" : "iPhone")")
        }
        for (id, t) in truth.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            let a = sessions(stage.phone).filter { $0.id == id }, b = sessions(stage.pad).filter { $0.id == id }
            rule(id, "gym.same", a.count == b.count && a.first.map(ticked) == b.first.map(ticked) && a.first?.finishedAt == b.first?.finishedAt, "Once both devices have synced they have the same workouts",
                        expected: "the same", got: "\(a.count) and \(b.count), \(a.first?.sets.count ?? 0) and \(b.first?.sets.count ?? 0) sets")
            if t.discarded {
                if !t.unsure { rule(id, "gym.back", a.isEmpty && b.isEmpty, "A workout you deleted stays deleted", expected: "gone", got: "it is back") }
                continue
            }
            guard !t.unsure else { continue }
            if let s = a.first {
                rule(id, "gym.ticksAfter", ticked(s) == t.ticked, "Ticked sets come through a sync as you ticked them", expected: "\(t.ticked.count) ticked", got: "\(ticked(s).count) ticked")
                // A set ticked more than half a day later than it closed is kept, but the end stays.
                if s.isFinished, s.sets.filter(\.done).compactMap(\.loggedAt).max().map({ $0 < s.finishedAt!.addingTimeInterval(StaleWorkout.idleElsewhere) }) ?? true { ends(s, "gym.endAfter") }
                // The device it closed on still waits for the other one, or for its next look.
                let waits = stage.devices.contains { (($0.defaults.dictionary(forKey: "gym.closedHere") as? [String: Double]) ?? [:])[id.uuidString] != nil }
                if s.isFinished, !waits {
                    rule(id, "gym.openAfter", s.sets.allSatisfy(\.done) || !s.sets.contains(where: \.done), "A workout that closed by itself has no open sets half a day later", expected: "none", got: "some")
                }
                // Between two devices it can take half a day (`StaleWorkout.idleElsewhere`).
                rule(id, "gym.stale", s.isFinished || t.on.count == 2, "A workout left open closes by itself", expected: "finished", got: "still open 5 hours later")
            } else {
                rule(id, "gym.lostAfter", t.ticked.isEmpty, "A workout with ticked sets isn't lost in a sync", expected: "\(t.ticked.count) sets", got: "the workout is gone")
            }
            out["workout \(id.uuidString.prefix(4))"] = a.first.map { t.on.count == 2 ? ticked($0).isEmpty ? "gone" : "\(ticked($0).count) ticked"
                // Left with nothing ticked: put away, or closed by the other device before it heard that. Then it stays, for you to delete.
                : ticked($0).isEmpty ? "gone" : "\($0.sets.count) sets, ended \($0.finishedAt.map(Stage.clock) ?? "never")" } ?? "gone"
        }
        return out
    }
}
