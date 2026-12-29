import Foundation
import SwiftData

/// Made-up history used only by UI tests (in-memory store), so screenshots show real-looking screens.
enum SampleData {
    @MainActor
    static func seed(_ context: ModelContext) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        GymSeed.seedPlanIfNeeded(context, force: true)
        CaptureLists.seedIfNeeded(context, force: true)
        // A few open items, so Capture and the list widgets have something to show.
        for (text, list) in [("Renew passport", "todo"), ("Book car service", "todo"), ("Call the bank about the card", "todo"),
                             ("Buy Milk", "shopping"), ("Buy Eggs", "shopping"), ("Buy Coffee beans", "shopping")] {
            context.insert(CaptureItem(text: text, list: list))
        }
        // The tour of the weekly look at the plan needs a week with something to say in it.
        let weekTour = ProcessInfo.processInfo.arguments.contains("-weekTour")
        if weekTour { seedGymWeek(context) }
        // Six sessions over the last two weeks, alternating A/B, with steady progress.
        for n in 0..<(weekTour ? 0 : 6) {
            let daysAgo = 15 - n * 2 - (n / 2)
            let start = cal.date(byAdding: .day, value: -daysAgo, to: today)!.addingTimeInterval(18 * 3600)
            let day = n.isMultiple(of: 2) ? BeginnerProgram.dayA : BeginnerProgram.dayB
            let session = WorkoutSession(dayID: day.id, startedAt: start)
            session.title = day.title
            session.order = day.slots.map(\.exerciseID)
            context.insert(session)
            let round = n / 2
            for slot in day.slots {
                let base = baseWeight[slot.exerciseID] ?? 0
                // The last squat session hit the top of the range, so its weight goes up next.
                let topped = slot.exerciseID == "goblet-squat" && n == 4
                for i in 0..<slot.prescription.sets {
                    let reps = topped ? slot.prescription.high : min(slot.prescription.high, slot.prescription.low + round + (i == 2 ? -1 : 0))
                    let set = LoggedSet(exerciseID: slot.exerciseID, index: i, weight: base + Double(round) * 2, reps: reps)
                    set.done = true
                    set.loggedAt = start.addingTimeInterval(Double(i) * 120)
                    session.sets.append(set)
                }
            }
            session.finishedAt = start.addingTimeInterval(55 * 60)
            if n == 5 {
                // Ends with a walk on the treadmill.
                let walk = LoggedSet(exerciseID: "db.Walking_Treadmill", index: 0, weight: 0, reps: 20)
                walk.distanceKm = 1.9
                walk.incline = 4
                walk.done = true
                walk.loggedAt = start.addingTimeInterval(54 * 60)
                session.order.append(walk.exerciseID)
                session.sets.append(walk)
            }
        }
        seedMeds(context, today: today)
        seedCabinet(context, today: today)
        seedDues(context, today: today)
        seedHabits(context, today: today)
        let g1 = Goal(title: "Goblet Squat 20 kg", kind: .lift, target: 20)
        g1.ref = "goblet-squat"
        let g2 = Goal(title: "12 workouts", kind: .workouts, target: 12)
        g2.createdAt = cal.date(byAdding: .day, value: -20, to: today)!
        let g3 = Goal(title: "Save for a new phone", kind: .manual, target: 60000)
        g3.current = 22000
        g3.unit = "₹"
        g3.deadline = cal.date(byAdding: .month, value: 4, to: today)
        let g4 = Goal(title: "Read 6 books", kind: .manual, target: 6)
        g4.current = 6
        g4.unit = "books"
        g4.completedAt = cal.date(byAdding: .day, value: -9, to: today)
        for g in [g1, g2, g3, g4] { context.insert(g) }
        let e = EmergencyInfo()
        e.fullName = "Sample Person"
        e.bloodGroup = "B+"
        e.allergies = "Penicillin"
        e.conditions = "Mild asthma"
        e.contacts = [EmergencyContact(name: "Contact One", relation: "Parent", phone: "+91 90000 00000")]
        e.extraFields = [EmergencyField(label: "Organ donor", value: "Yes")]
        context.insert(e)
        context.insert(Countdown(title: "Goa trip", date: cal.date(byAdding: .day, value: 23, to: today)!, symbol: "airplane"))
        context.insert(Countdown(title: "Friend's wedding", date: cal.date(byAdding: .day, value: 61, to: today)!, symbol: "heart.fill"))
        context.insert(Countdown(title: "Holi", date: cal.date(byAdding: .day, value: 95, to: today)!, symbol: "party.popper.fill"))
        context.insert(Countdown(title: "Last haircut", date: cal.date(byAdding: .day, value: -26, to: today)!, since: true, symbol: "scissors"))
        context.insert(Countdown(title: "Started gym", date: cal.date(byAdding: .day, value: -15, to: today)!, since: true, symbol: "dumbbell.fill"))
        seedHealthAndKitchen(context, today: today)
        try? context.save()
    }

    /// Two weeks before the one being planned: a last set missed twice, one always left out, a machine
    /// always swapped.
    private static func seedGymWeek(_ context: ModelContext) {
        let week = WeekClock.planned(.now)
        for (n, daysBefore) in [2, 4, 6, 8, 10, 12].enumerated() {
            let day = n.isMultiple(of: 2) ? BeginnerProgram.dayA : BeginnerProgram.dayB
            let start = Calendar.current.date(byAdding: .day, value: -daysBefore, to: week)!.addingTimeInterval(7 * 3600)
            let session = WorkoutSession(dayID: day.id, startedAt: start)
            session.title = day.title
            session.remember(plan: day)
            context.insert(session)
            for slot in day.slots {
                let id = slot.exerciseID == "leg-press" ? "db.Hack_Squat" : slot.exerciseID, p = slot.prescription
                session.order.append(id)
                var reps = (0..<p.sets).map { _ in min(p.high, p.low + 2 - n / 2) }
                if id == "db-bench-press" { reps = [10, 9, 6 + n / 2] }
                if id == "lat-pulldown" { reps.removeLast() }
                for (i, r) in reps.enumerated() {
                    let set = LoggedSet(exerciseID: id, index: i, weight: baseWeight[id] ?? (p.high > 20 ? 0 : 40), reps: r)
                    set.done = true
                    set.loggedAt = start.addingTimeInterval(Double(session.sets.count) * 150)
                    session.sets.append(set)
                }
            }
            session.finishedAt = start.addingTimeInterval(52 * 60)
        }
    }

    private static func seedMeds(_ context: ModelContext, today: Date) {
        let d3 = Medication(name: "Vitamin D3", dose: "1000 IU", form: .capsule, times: [9 * 60])
        d3.instructions = "After breakfast"
        d3.stock = 3
        let omega = Medication(name: "Omega-3", dose: "1 capsule", form: .capsule, times: [9 * 60, 21 * 60])
        omega.stock = 40
        let allergy = Medication(name: "Cetirizine", dose: "10 mg", form: .tablet, times: [22 * 60])
        allergy.weekdays = [2, 4, 6]
        var all = [d3, omega, allergy]
        // The "Say it once" tour needs doses that are due whenever the tests run, and two alike.
        if ProcessInfo.processInfo.arguments.contains("-sayTour") {
            let now = Calendar.current.dateComponents([.hour, .minute], from: .now)
            all += ["Magnesium", "Iron", "Iron with folic acid"].map {
                Medication(name: $0, dose: "1 tablet", form: .tablet, times: [(now.hour ?? 0) * 60 + (now.minute ?? 0)])
            }
        }
        // A course whose last day has passed, for the test that switches it on again.
        if ProcessInfo.processInfo.arguments.contains("-endedCourse") {
            let course = Medication(name: "Course", dose: "1 tablet", form: .tablet, times: [9 * 60])
            course.endDate = Calendar.current.date(byAdding: .day, value: -10, to: today)
            course.isActive = false
            all.append(course)
        }
        for m in all {
            m.startDate = Calendar.current.date(byAdding: .day, value: -30, to: today)!
            m.createdAt = m.startDate
            context.insert(m)
        }
        let morning = Calendar.current.date(byAdding: .minute, value: 9 * 60, to: today)!
        context.insert(DoseLog(medicationID: d3.id, scheduledFor: morning, takenAt: morning.addingTimeInterval(600)))
    }

    private static func seedCabinet(_ context: ModelContext, today: Date) {
        func add(_ kind: CabinetKind, _ name: String, _ cat: String, qty: Int, unit: String, lowAt: Int? = nil,
                 expiresInDays: Int? = nil, usedFor: String = "", location: String = "") {
            let i = CabinetItem(kind: kind, name: name, category: cat, quantity: qty)
            i.unit = unit
            i.lowAt = lowAt
            i.expiry = expiresInDays.flatMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
            i.usedFor = usedFor
            i.location = location
            context.insert(i)
        }
        add(.medical, "Paracetamol 650", "Pain & fever", qty: 12, unit: "tablets", lowAt: 4, expiresInDays: 400, usedFor: "Fever, headache", location: "Bedroom drawer")
        add(.medical, "ORS sachets", "Stomach", qty: 2, unit: "sachets", lowAt: 3, expiresInDays: 200, usedFor: "Dehydration, loose motions")
        add(.medical, "Cough syrup", "Cold & allergy", qty: 1, unit: "bottle", expiresInDays: -10, usedFor: "Dry cough")
        add(.medical, "Band-aids", "First aid", qty: 18, unit: "strips", lowAt: 5, location: "First-aid box")
        add(.medical, "Antiseptic liquid", "First aid", qty: 1, unit: "bottle", expiresInDays: 20, location: "First-aid box")
        add(.home, "AA batteries", "Batteries & bulbs", qty: 4, unit: "cells", lowAt: 2, location: "Kitchen drawer")
        add(.home, "Dish soap", "Kitchen", qty: 1, unit: "bottle", lowAt: 1)
        add(.home, "Shampoo", "Toiletries", qty: 2, unit: "bottles", lowAt: 1, location: "Bathroom cabinet")
        add(.home, "Toothpaste", "Toiletries", qty: 3, unit: "tubes", lowAt: 1)
        add(.home, "Detergent", "Laundry", qty: 1, unit: "pack", lowAt: 1)
        add(.home, "Basmati rice 5 kg", "Kitchen", qty: 1, unit: "bag")
        add(.home, "Toor dal", "Kitchen", qty: 1, unit: "pack")
        add(.home, "Turmeric powder", "Kitchen", qty: 1, unit: "pack")
    }

    /// Made-up lab reports, body readings and recipes for the new sections.
    static func seedHealthAndKitchen(_ context: ModelContext, today: Date) {
        let cal = Calendar.current
        func report(_ monthsAgo: Int, _ lab: String, _ tests: [(String, Double, String, Double?, Double?, String)]) {
            let d = cal.date(byAdding: .month, value: -monthsAgo, to: today)!
            let r = LabReport(date: d, lab: lab)
            r.remarks = "Vitamin D is on the low side. Suggest repeating the test in three months."
            if monthsAgo == 1 { r.pages = [SamplePage.jpeg(lab), SamplePage.jpeg("Page 2")] }
            context.insert(r)
            for (key, v, unit, lo, hi, section) in tests {
                let res = LabResult(reportID: r.id, date: d, key: key, name: key)
                res.value = v
                res.unit = unit
                res.low = lo
                res.high = hi
                res.section = section
                context.insert(res)
            }
        }
        report(7, "Sample Labs", [("HbA1c", 5.6, "%", nil, 5.7, "Diabetes"), ("Vitamin D", 18, "ng/mL", 30, 100, "Vitamins"),
                                  ("LDL", 128, "mg/dL", nil, 100, "Lipid profile"), ("TSH", 2.1, "µIU/mL", 0.4, 4.5, "Thyroid")])
        report(1, "Example Diagnostics", [("HbA1c", 5.9, "%", nil, 5.7, "Diabetes"), ("Vitamin D", 27, "ng/mL", 30, 100, "Vitamins"),
                                          ("LDL", 104, "mg/dL", nil, 100, "Lipid profile"), ("TSH", 2.4, "µIU/mL", 0.4, 4.5, "Thyroid"),
                                          ("Haemoglobin", 14.2, "g/dL", 13, 17, "Blood count")])
        for (i, w) in [74.2, 73.9, 73.6, 73.8, 73.1].enumerated() {
            context.insert(BodyReading(kind: .weight, value: w, date: cal.date(byAdding: .day, value: -(4 - i) * 6, to: today)!))
        }
        for (i, bp) in [(128.0, 84.0), (124, 82), (121, 79)].enumerated() {
            context.insert(BodyReading(kind: .bloodPressure, value: bp.0, value2: bp.1, date: cal.date(byAdding: .day, value: -(2 - i) * 9, to: today)!))
        }
        let dal = Recipe(title: "Dal tadka")
        dal.servings = 3
        dal.minutes = 35
        dal.activeMinutes = 15
        dal.ahead = "Soak the dal 1 hour."
        dal.favourite = true
        dal.ingredients = [
            RecipeIngredient(name: "toor dal", quantity: 1, unit: "cup", note: "washed"),
            RecipeIngredient(name: "water", quantity: 3, unit: "cup", note: ""),
            RecipeIngredient(name: "turmeric powder", quantity: 0.5, unit: "tsp", note: ""),
            RecipeIngredient(name: "salt", quantity: nil, unit: "", note: "to taste"),
            RecipeIngredient(name: "ghee", quantity: 1, unit: "tbsp", note: ""),
            RecipeIngredient(name: "cumin seeds", quantity: 1, unit: "tsp", note: ""),
        ]
        dal.steps = [
            RecipeStep(text: "Pressure cook the dal with water, turmeric and salt for 3 whistles, about 12 minutes.", minutes: 12),
            RecipeStep(text: "Heat ghee in a small pan and add the cumin seeds until they splutter.", minutes: nil),
            RecipeStep(text: "Pour the tadka over the dal, stir and simmer for 5 minutes.", minutes: 5),
        ]
        context.insert(dal)
        let rice = Recipe(title: "Jeera rice")
        rice.servings = 2
        rice.minutes = 25
        rice.ingredients = [
            RecipeIngredient(name: "basmati rice", quantity: 1, unit: "cup", note: "soaked 20 minutes"),
            RecipeIngredient(name: "water", quantity: 2, unit: "cup", note: ""),
            RecipeIngredient(name: "salt", quantity: nil, unit: "", note: "to taste"),
        ]
        rice.steps = [RecipeStep(text: "Boil the rice in salted water until done, about 15 minutes.", minutes: 15)]
        context.insert(rice)
        seedMeals(context, today: today, dal: dal)
    }

    /// Two weeks of made-up meals and a few planned ones.
    private static func seedMeals(_ context: ModelContext, today: Date, dal: Recipe) {
        let cal = Calendar.current
        func add(_ daysAhead: Int, _ slot: MealSlot, _ title: String, _ kcal: Double?, _ protein: Double?, eaten: Bool = true,
                 items: [MealItem] = [], recipe: Recipe? = nil, buy: [MealIngredient] = []) {
            let day = cal.date(byAdding: .day, value: daysAhead, to: today)!
            let m = Meal(title: title, slot: slot, date: cal.date(bySettingHour: slot.hour, minute: 0, second: 0, of: day)!, eaten: eaten)
            m.kcal = kcal
            m.protein = protein
            m.items = items
            m.recipeID = recipe?.id
            m.servings = 2
            m.ingredients = buy
            context.insert(m)
        }
        let breakfasts: [(String, Double, Double)] = [("Poha", 310, 7), ("Masala dosa", 390, 9), ("Eggs and toast", 340, 19)]
        let lunches: [(String, Double, Double)] = [("Rajma rice", 560, 19), ("Roti, bhindi and curd", 480, 16)]
        let dinners: [(String, Double, Double)] = [("Paneer wrap", 520, 24), ("Khichdi", 430, 15), ("Chicken curry and rice", 640, 38)]
        for ago in 1...13 where ago != 6 {
            let b = breakfasts[ago % 3], l = lunches[ago % 2], d = dinners[ago % 3]
            add(-ago, .breakfast, b.0, b.1, b.2)
            add(-ago, .lunch, l.0, l.1, l.2)
            if ago != 4 { add(-ago, .dinner, d.0, d.1, d.2) }
        }
        add(0, .breakfast, "Masala dosa and coffee", 470, 12, items: [
            MealItem(name: "Masala dosa", amount: "1", kcal: 390, protein: 9, carbs: 58, fat: 13),
            MealItem(name: "Filter coffee", amount: "1 cup", kcal: 80, protein: 3, carbs: 10, fat: 3),
        ])
        add(0, .dinner, "Dal tadka", 420, 18, eaten: false, recipe: dal)
        add(1, .lunch, "Leftover dal and rice", 450, 16, eaten: false)
        add(1, .dinner, "Vegetable pasta", 560, 17, eaten: false, buy: [
            MealIngredient(name: "Pasta", quantity: 200, unit: "g"), MealIngredient(name: "Capsicum", quantity: 1), MealIngredient(name: "Tomatoes", quantity: 4),
        ])
        add(3, .dinner, "Egg curry", 480, 24, eaten: false, buy: [MealIngredient(name: "Tomatoes", quantity: 2), MealIngredient(name: "Onions", quantity: 2)])
        let p = MealProfile()
        p.diet = "Eats everything, light dinners"
        p.dislikes = "Mushrooms"
        p.people = 2
        p.kcalTarget = 2100
        p.proteinTarget = 100
        p.kitchenRaw = ["Gas stove", "Instant Pot"]
        context.insert(p)
    }

    private static func seedDues(_ context: ModelContext, today: Date) {
        let cal = Calendar.current
        let dayNum = cal.component(.day, from: today)
        let card1 = DueItem(kind: .bill, name: "Card A")
        // Still in this month, or else today: a monthly bill on the 1st is already overdue on the 29th, as last
        // month's, and once paid it moves on to the next one instead of standing as "Paid".
        let lastDay = cal.range(of: .day, in: .month, for: today)!.count
        func day(in days: Int) -> Int { dayNum + days <= lastDay ? dayNum + days : dayNum }
        card1.dueDay = day(in: 3)
        card1.amount = 18450
        let card2 = DueItem(kind: .bill, name: "Card B")
        card2.dueDay = max(1, dayNum - 2)
        card2.amount = 6200
        let card3 = DueItem(kind: .bill, name: "Card C")
        card3.dueDay = day(in: 12)
        let insurance = DueItem(kind: .renewal, name: "Bike insurance")
        insurance.date = cal.date(byAdding: .day, value: 40, to: today)!
        insurance.repeatRule = .yearly
        insurance.amount = 2300
        let stream = DueItem(kind: .renewal, name: "Streaming")
        stream.date = cal.date(byAdding: .day, value: 5, to: today)!
        stream.repeatRule = .monthly
        stream.amount = 149
        stream.autoPays = true
        let laptop = DueItem(kind: .warranty, name: "Laptop")
        laptop.date = cal.date(byAdding: .day, value: 220, to: today)!
        let hdd = DueItem(kind: .warranty, name: "External HDD")
        hdd.date = cal.date(byAdding: .year, value: 3, to: today)!
        let oldPhone = DueItem(kind: .warranty, name: "Old phone")
        oldPhone.date = cal.date(byAdding: .day, value: -90, to: today)!
        for i in [card1, card2, card3, insurance, stream, laptop, hdd, oldPhone] { context.insert(i) }
    }

    private static func seedHabits(_ context: ModelContext, today: Date) {
        let cal = Calendar.current
        let specs: [(String, String, [Int], Set<Int>)] = [
            ("Drink 3 L water", "drop.fill", [], [1, 2, 3, 4, 5, 6, 8, 9]),
            ("Stretch 10 min", "figure.cooldown", [], [0, 1, 2, 4, 5]),
            ("Read 10 pages", "book.fill", [2, 4, 6], [1, 3, 6, 8, 10, 13]),
        ]
        for (name, symbol, days, doneAgo) in specs {
            let h = Habit(name: name, symbol: symbol)
            h.weekdays = days
            h.createdAt = cal.date(byAdding: .day, value: -20, to: today)!
            context.insert(h)
            for ago in doneAgo {
                context.insert(HabitCheck(habitID: h.id, day: cal.date(byAdding: .day, value: -ago, to: today)!))
            }
        }
    }

    private static let baseWeight: [String: Double] = [
        "goblet-squat": 12, "db-bench-press": 10, "lat-pulldown": 30, "db-romanian-deadlift": 10,
        "leg-press": 60, "seated-cable-row": 30, "db-shoulder-press": 6, "glute-bridge": 10,
    ]
}
