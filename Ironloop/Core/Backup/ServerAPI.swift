import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Calls to ironloop-server's Claude endpoints. Everything degrades gracefully when the server
/// isn't set up or can't be reached.
enum ServerAPI {
    enum Failure: LocalizedError {
        case notConfigured, unreachable, busy, pageUnreadable, badToken, oddAnswer, notThere

        var errorDescription: String? {
            switch self {
            case .notConfigured: "Connect your server in Settings to use this."
            case .unreachable: "Couldn't reach your server. Check your connection and try again."
            case .badToken: "Your server didn't accept the access token. Check it in Settings."
            case .oddAnswer: "Something went wrong on your server. Try again in a moment."
            case .notThere: "Your server doesn't know this yet. Update it to use this."
            case .busy: "Claude is busy. Try again in a moment."
            case .pageUnreadable: "Couldn't open that page. Try a screenshot of the recipe instead."
            }
        }
    }

    struct Sorted: Decodable {
        let bucket: String
        let title: String
        let remind_at: String?
    }

    struct ListInfo {
        let key: String
        let name: String
    }

    static func sortCapture(_ text: String, written: Date, lists: [ListInfo]) async throws -> Sorted {
        // "Tomorrow" means the day after it was written, however late it is sorted.
        let now = AskStamp.time(written)
        let body: [String: Any] = ["text": text, "now": now, "lists": lists.map { ["key": $0.key, "name": $0.name] }]
        return try await post("v1/capture/sort", body, kind: .captureSort, notify: false, persist: false)
    }

    /// The names of your own things, and nothing else about them: the sentence can only mean what is
    /// on these lists. Which dose or which bill it is, is worked out on the phone.
    struct SayNames {
        var medicines: [String] = []
        var habits: [String] = []
        var bills: [String] = []
        var exercises: [String] = []
        var lists: [ListInfo] = []

        /// What the server takes.
        static let most = 200, longest = 80
    }

    /// Splits one sentence into entries. `answerID` is the one an earlier try got, from before the
    /// app was closed: the server then hands over the answer it already has.
    static func say(_ text: String, said: Date, names: SayNames, answerID: String?,
                    onAnswerID: @escaping @MainActor @Sendable (String) -> Void) async throws -> SayRead {
        if testing {
            try await Task.sleep(nanoseconds: 700_000_000)
            guard let read = SaySamples.read(text) else { throw Failure.notThere }
            return read
        }
        func short(_ all: [String]) -> [String] { all.prefix(SayNames.most).map { String($0.prefix(SayNames.longest)) } }
        return try await post("v1/say", [
            "text": text, "now": AskStamp.time(said),
            "medicines": short(names.medicines), "habits": short(names.habits), "bills": short(names.bills), "exercises": short(names.exercises),
            "lists": names.lists.map { ["key": $0.key, "name": $0.name] },
        ] as [String: Any], timeout: 90, kind: .say, notify: false, answerID: answerID, onAnswerID: onAnswerID)
    }

    struct Advice: Decodable { let answer: String }

    static func gymAdvice(question: String, history: [[String: String]], notify: Bool = true) async throws -> Advice {
        if testing {
            return Advice(answer: "The bench has stalled at the last set, so one more week at the same weight is enough. The pulldowns and the hack squat only bring the plan in line with what you already do.")
        }
        return try await post("v1/gym/advice", ["question": question, "history": history] as [String: Any], kind: .gymAdvice, notify: notify)
    }

    /// The week's numbers as a few plain sentences; "" when none of them held to the numbers.
    static func weekWords(_ facts: [String]) async throws -> String {
        if testing { return WeekSamples.words }
        struct Words: Decodable { let text: String }
        let words: Words = try await post("v1/week/words", ["facts": facts.prefix(20).map { String($0.prefix(400)) }] as [String: Any],
                                          kind: .weekWords, notify: false, persist: false)
        return words.text
    }

    struct AirStation: Codable, Equatable, Hashable {
        let station: String
        let city: String
        let updated: Date
        let aqi: Int
        let dominant: String
        let distance_km: Double
    }

    static func magazine() async throws -> [MagazineIssue] {
        struct Body: Decodable { let issues: [MagazineIssue] }
        return try JSONDecoder().decode(Body.self, from: try await plain("v1/magazine")).issues
    }

    static func magazinePage(_ id: String) async throws -> Data { try await plain("v1/magazine/\(id)") }

    static func keepMagazine(_ id: String, _ p: MagazinePlace) async throws {
        _ = try await plain("v1/magazine/\(id)/place", method: "PUT", body: JSONEncoder().encode(p))
    }

    static func followed() async throws -> [FollowedSubject] {
        struct Body: Decodable { let subjects: [FollowedSubject]? }
        return try JSONDecoder().decode(Body.self, from: try await plain("v1/follow")).subjects ?? []
    }

    static func follow(_ name: String) async throws -> FollowedSubject {
        try JSONDecoder().decode(FollowedSubject.self, from: try await plain("v1/follow", method: "POST", body: JSONEncoder().encode(["name": name])))
    }

    static func unfollow(_ id: String) async throws { _ = try await plain("v1/follow/\(id)", method: "DELETE") }

    static func followRead(_ id: String, upTo: String) async throws {
        _ = try await plain("v1/follow/\(id)/read", method: "POST", body: JSONEncoder().encode(["upTo": upTo]))
    }

    /// A question the server answers by itself, without an AI.
    private static func plain(_ path: String, method: String = "GET", body: Data? = nil) async throws -> Data {
        guard var req = ServerConfig.request(path, method: method) else { throw Failure.notConfigured }
        req.timeoutInterval = 30
        req.httpBody = body
        if body != nil { req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let data: Data, resp: URLResponse
        do { (data, resp) = try await URLSession.shared.data(for: req) } catch {
            // Leaving the page isn't a lost connection.
            try Task.checkCancellation()
            throw Failure.unreachable
        }
        switch (resp as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200..<300: return data
        case 401, 429: throw Failure.badToken
        case 404: throw Failure.notThere
        default: throw Failure.oddAnswer
        }
    }

    /// Nearest CPCB stations with a current AQI, read on the server from CPCB's real-time feed.
    static func airStations(lat: Double, lon: Double) async throws -> [AirStation] {
        guard var req = ServerConfig.request("v1/air"), let url = req.url,
              var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw Failure.notConfigured }
        comps.queryItems = [.init(name: "lat", value: String(lat)), .init(name: "lon", value: String(lon))]
        req.url = comps.url
        req.timeoutInterval = 15
        let data: Data, resp: URLResponse
        do {
            (data, resp) = try await URLSession.shared.data(for: req)
        } catch {
            throw Failure.unreachable
        }
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.unreachable }
        struct Body: Decodable { let stations: [AirStation]? }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Body.self, from: data).stations ?? []
    }

    /// What Claude read off a medicine pack. Empty strings / nils mean "not readable".
    struct MedScan: Decodable, Equatable {
        var name: String
        var generic: String
        var dose: String
        var form: String
        var used_for: String
        var category: String
        var quantity: Int?
        var unit: String
        var expiry: String?
        var batch: String
        var manufacturer: String
        var prescription_only: Bool
        var warnings: [String]
        var unreadable: Bool
    }

    /// Sends up to three JPEG photos of a pack to the server, where Claude reads them.
    /// Reads a medicine pack, or a household product when `home` is true (same reply shape).
    static func scanMedicine(jpegs: [Data], categories: [String], home: Bool = false, kind: AnswerKind? = nil) async throws -> MedScan {
        try await post("v1/scan/medicine", [
            "images": jpegs.prefix(3).map { $0.base64EncodedString() },
            "categories": categories,
            "kind": home ? "home" : "medicine",
        ] as [String: Any], timeout: 90, kind: kind ?? (home ? .productScan : .medicineScan))
    }

    /// What was bought, off a receipt, the shopping itself or an online order. The names of what the
    /// cabinet and the shopping list hold go along, so it can say which of them a thing is.
    static func scanGroceries(jpegs: [Data], stock: [String], shopping: [String], categories: [String]) async throws -> GroceryRead {
        if testing { return GrocerySamples.read }
        func short(_ all: [String]) -> [String] { all.prefix(GroceryLogic.mostNames).map { String($0.prefix(GroceryLogic.longestName)) } }
        return try await post("v1/scan/groceries", [
            "images": jpegs.prefix(GroceryLogic.mostPhotos).map { $0.base64EncodedString() },
            "stock": short(stock), "shopping": short(shopping), "categories": short(categories),
        ] as [String: Any], timeout: 100, kind: .groceryScan)
    }

    /// What Claude read off a bill, policy, receipt or invoice.
    struct DueScan: Decodable, Equatable {
        var kind: String
        var name: String
        var due_day: Int?
        var date: String?
        var `repeat`: String
        var amount: Double?
        var notes: String
        var unreadable: Bool
    }

    static func scanDue(jpegs: [Data], kind: String) async throws -> DueScan {
        if testing {
            try await Task.sleep(nanoseconds: 700_000_000)
            return MealSamples.due(kind)
        }
        let today = AskStamp.day(.now)
        return try await post("v1/scan/due", [
            "images": jpegs.prefix(3).map { $0.base64EncodedString() },
            "kind": kind,
            "today": today,
        ] as [String: Any], timeout: 90, kind: .dueScan)
    }

    struct LabScan: Decodable {
        struct Test: Decodable {
            var name: String
            var key: String
            var value: Double?
            var text: String
            var unit: String
            var low: Double?
            var high: Double?
            var flag: String
            var section: String
        }
        var lab: String
        var date: String?
        var tests: [Test]
        /// Written findings and comments; missing from older servers.
        var remarks: String?
        var unreadable: Bool
    }

    /// One part of a report; a long one is sent as several, see `LabLogic.parts`.
    static func scanLab(jpegs: [Data]) async throws -> LabScan {
        try await post("v1/scan/lab", ["images": jpegs.prefix(6).map { $0.base64EncodedString() }] as [String: Any], timeout: 180, kind: .labReport)
    }

    struct BodyScan: Decodable {
        var weight_kg: Double?
        var systolic: Int?
        var diastolic: Int?
        var pulse: Int?
        var glucose_mgdl: Double?
        var spo2: Int?
        var temperature_c: Double?
        var unreadable: Bool
    }

    static func scanBody(jpegs: [Data]) async throws -> BodyScan {
        try await post("v1/scan/body", ["images": jpegs.prefix(3).map { $0.base64EncodedString() }] as [String: Any], timeout: 90, kind: .bodyReading)
    }

    /// A time in an answer. One that comes as 22.5 or "25" doesn't cost the whole answer, and nothing takes days.
    @propertyWrapper
    struct Minutes: Decodable, Equatable, Hashable {
        var wrappedValue: Int?
        init(wrappedValue: Int?) { self.wrappedValue = wrappedValue }

        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            let n = (try? c.decode(Double.self)) ?? (try? c.decode(String.self)).flatMap(Double.init)
            wrappedValue = n.flatMap { $0.isFinite && $0 > 0 && $0 <= 1440 ? Int($0.rounded()) : nil }
        }
    }

    struct RecipeScan: Decodable {
        var title: String
        var servings: Int?
        @Minutes var minutes: Int? = nil
        var ingredients: [RecipeIngredient]
        var steps: [RecipeStep]
        var unreadable: Bool
        // Only from a recipe Claude writes, not from one it reads.
        @Minutes var active_minutes: Int? = nil
        var ahead: String?
        var tips: [String]?
    }

    static func recipe(url: String) async throws -> RecipeScan {
        if testing {
            try await Task.sleep(nanoseconds: 700_000_000)
            return MealSamples.recipe
        }
        return try await post("v1/recipe", ["url": url] as [String: Any], timeout: 120, kind: .recipe)
    }

    static func recipe(jpegs: [Data]) async throws -> RecipeScan {
        if testing {
            try await Task.sleep(nanoseconds: 700_000_000)
            return MealSamples.recipe
        }
        return try await post("v1/recipe", ["images": jpegs.prefix(3).map { $0.base64EncodedString() }] as [String: Any], timeout: 120, kind: .recipe)
    }

    // MARK: Meals

    /// UI tests have no server; these screens show made-up replies there.
    private static var testing: Bool { ProcessInfo.processInfo.arguments.contains("-uiTesting") }

    struct MealRead: Decodable, Equatable {
        struct Item: Decodable, Equatable {
            var name: String
            var amount: String
            var kcal: Double?
            var protein_g: Double?
            var carbs_g: Double?
            var fat_g: Double?
        }
        var title: String
        var slot: String
        var items: [Item]
        var assumed: String
        var unreadable: Bool
    }

    /// Turns "2 parathas and curd", photos of the plate, or both into foods with estimates.
    static func readMeal(text: String, jpegs: [Data] = [], notify: Bool = true, persist: Bool = true) async throws -> MealRead {
        if testing { return MealSamples.read }
        return try await post("v1/meal/read", meal(text, jpegs, [:]), timeout: 95, kind: .mealRead, notify: notify, persist: persist)
    }

    struct MealPick: Decodable, Equatable, Hashable {
        var title: String
        var why: String
        var kcal: Double?
        var protein_g: Double?
        var recipe_id: String
        var caution: String
        /// Nil from an older server, and for food that is ordered.
        @Minutes var minutes: Int? = nil
        /// "Soak the chickpeas 8 hours"
        var ahead: String?
    }

    struct MealChoice: Decodable, Equatable {
        var summary: String
        var picks: [MealPick]
        var unreadable: Bool
    }

    /// Picks between options you typed, or from photos of a menu or the fridge.
    static func chooseMeal(text: String, jpegs: [Data] = [], context: [String: Any]) async throws -> MealChoice {
        if testing { return MealSamples.choice }
        return try await post("v1/meal/choose", meal(text, jpegs, context), timeout: 95, kind: .mealChoice)
    }

    struct PlannedMeal: Decodable, Equatable {
        struct Ingredient: Decodable, Equatable {
            var name: String
            var quantity: Double?
            var unit: String
        }
        var date: String
        var slot: String
        var title: String
        var note: String
        var kcal: Double?
        var protein_g: Double?
        var recipe_id: String
        var caution: String
        var ingredients: [Ingredient]
        @Minutes var minutes: Int? = nil
        var ahead: String?
    }

    struct MealPlanDraft: Decodable, Equatable {
        var summary: String
        var meals: [PlannedMeal]
    }

    static func planMeals(request: String, context: [String: Any], restorable: Bool = true) async throws -> MealPlanDraft {
        if testing { return MealSamples.plan(context) }
        return try await post("v1/meal/plan", meal(request, [], context), timeout: 95, kind: restorable ? .mealPlan : .mealPlanSlot)
    }

    /// A recipe for a dish that isn't saved yet, for your headcount and without your allergens.
    /// `people` is always sent: without it the server writes every recipe for two.
    static func writeRecipe(dish: String, people: Int, context: [String: Any]) async throws -> RecipeScan {
        if testing { return MealSamples.recipe }
        var ctx = context
        ctx["people"] = people
        return try await post("v1/meal/recipe", meal(dish, [], ctx), timeout: 95, kind: .mealRecipe)
    }

    /// A saved recipe rewritten with a change. Nothing is saved here.
    static func alterRecipe(title: String, servings: Int, ingredients: [RecipeIngredient], steps: [RecipeStep], notes: String,
                            request: String, context: [String: Any]) async throws -> RecipeScan {
        if testing { return MealSamples.altered(title: title, servings: servings, ingredients: ingredients, steps: steps) }
        var ctx = context
        ctx["people"] = servings
        ctx["current_recipe"] = [
            "title": title, "servings": servings, "notes": String(notes.prefix(1000)),
            "ingredients": ingredients.map(RecipeLogic.line),
            "steps": steps.map(\.text),
        ] as [String: Any]
        return try await post("v1/meal/recipe", meal(Alteration.recipePrompt(title: title, servings: servings, request: request), [], ctx), timeout: 95, kind: .recipe)
    }

    /// A fresh recipe for a dish that already has one, different from the last.
    static func rewriteRecipe(dish: String, people: Int, ingredients: [RecipeIngredient], steps: [RecipeStep], context: [String: Any], fromMeal: Bool = false) async throws -> RecipeScan {
        if testing { return MealSamples.altered(title: dish, servings: people, ingredients: ingredients, steps: steps) }
        var ctx = context
        ctx["people"] = people
        ctx["previous_version"] = ["ingredients": ingredients.map(RecipeLogic.line), "steps": steps.map(\.text)]
        return try await post("v1/meal/recipe", meal(Alteration.rewritePrompt(dish: dish), [], ctx), timeout: 95, kind: fromMeal ? .mealRecipe : .recipe)
    }

    /// One suggestion from "Help me choose", changed. Nil when no changed dish came back.
    static func alterPick(_ p: MealPick, question: String, request: String, context: [String: Any]) async throws -> MealPick? {
        if testing { return MealSamples.alteredPick }
        let prompt = Alteration.pickPrompt(title: p.title, why: p.why, question: question, request: request)
        let r: MealChoice = try await post("v1/meal/choose", meal(prompt, [], context), timeout: 95, kind: .mealChoice)
        guard !r.unreadable, var pick = r.picks.first else { return nil }
        // No longer the saved recipe as written.
        pick.recipe_id = ""
        return pick
    }

    private static func meal(_ text: String, _ jpegs: [Data], _ context: [String: Any]) -> [String: Any] {
        ["text": String(text.prefix(1500)), "images": jpegs.prefix(3).map { $0.base64EncodedString() }, "context": context]
    }

    // MARK: Ask

    struct AskAnswer: Decodable, Equatable {
        var answer: String
        /// Ids of the entries it rests on.
        var used: [String]
    }

    static func ask(_ question: String, entries: [AskEntry], coverage: [String: String],
                    notify: Bool = true, persist: Bool = true) async throws -> AskAnswer {
        if testing { return MealSamples.answer(entries) }
        let trimmed = String(question.prefix(1500))
        let mappedEntries = entries.map { ["id": $0.id, "area": $0.area, "date": $0.date.map(AskStamp.time) ?? "", "text": $0.text] }
        let keyBody: [String: Any] = ["question": trimmed, "coverage": coverage, "entries": mappedEntries]
        var body = keyBody
        body["now"] = AskStamp.time(.now)
        return try await post("v1/ask", body, timeout: 95, kind: .ask, question: trimmed,
                              notify: notify, persist: persist, retryKeyBody: keyBody)
    }

    private static func post<T: Decodable>(
        _ path: String,
        _ body: [String: Any],
        timeout: TimeInterval = 60,
        kind: AnswerKind,
        question: String? = nil,
        notify: Bool = true,
        persist: Bool = true,
        retryKeyBody: [String: Any]? = nil,
        answerID given: String? = nil,
        onAnswerID: (@MainActor @Sendable (String) -> Void)? = nil
    ) async throws -> T {
        guard var req = ServerConfig.request(path, method: "POST") else { throw Failure.notConfigured }
        let bodyData = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        // Matched without the meal context's "now" too, so a retry a minute later reuses the first try's id.
        let keyBody = retryKeyBody ?? AnswerLogic.retryKeyBody(body)
        let keyData = try keyBody.map { try JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) } ?? bodyData
        let retryKey = AnswerLogic.requestSignature(path: path, body: keyData)
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = bodyData
        let hasPhotos = !(body["images"] as? [String] ?? []).isEmpty
        #if canImport(UIKit)
        let kept = await AnswerCenter.shared.retryID(for: retryKey)
        let answerID = given ?? kept.id, retryStarted = given == nil ? kept.started : Date()
        await onAnswerID?(answerID)
        req.setValue(answerID, forHTTPHeaderField: "X-Answer-Id")
        let (data, status) = try await AnswerCenter.shared.performPost(
            request: req,
            answerID: answerID,
            kind: kind,
            question: question,
            hasPhotos: hasPhotos,
            started: Date(),
            postTimeout: timeout,
            notify: notify,
            persist: persist,
            retryKey: retryKey,
            retryStarted: retryStarted
        )
        try Task.checkCancellation()
        return try decodeResponse(data: data, statusCode: status)
        #else
        let answerID = UUID().uuidString.lowercased()
        req.setValue(answerID, forHTTPHeaderField: "X-Answer-Id")
        let started = Date()
        let data: Data, resp: URLResponse
        do {
            do {
                (data, resp) = try await URLSession.shared.data(for: req)
            } catch let e as URLError where e.code == .networkConnectionLost {
                let left = timeout - Date().timeIntervalSince(started)
                guard !hasPhotos, left > AnswerLogic.minimumRetryTimeLeft else { throw e }
                req.timeoutInterval = left
                try await Task.sleep(nanoseconds: AnswerLogic.retryDelayNanoseconds)
                (data, resp) = try await URLSession.shared.data(for: req)
            }
        } catch let e as URLError where e.code == .timedOut {
            throw Failure.busy
        } catch {
            try Task.checkCancellation()
            throw Failure.unreachable
        }
        try Task.checkCancellation()
        return try decodeResponse(data: data, statusCode: (resp as? HTTPURLResponse)?.statusCode ?? 0)
        #endif
    }

    static func failure(forStatusCode statusCode: Int) -> Failure {
        switch statusCode {
        case 401: .badToken
        case 503: .busy
        case 422: .pageUnreadable
        case 404, 405: .unreachable
        default: .oddAnswer
        }
    }

    static func decodeResponse<T: Decodable>(data: Data, statusCode: Int) throws -> T {
        switch statusCode {
        case 200:
            guard let answer = try? JSONDecoder().decode(T.self, from: data) else { throw Failure.oddAnswer }
            return answer
        case 401: throw Failure.badToken
        case 503: throw Failure.busy
        case 422: throw Failure.pageUnreadable
        // An older server, without this path.
        case 404, 405: throw Failure.notThere
        default: throw Failure.oddAnswer
        }
    }
}

extension KeyedDecodingContainer {
    /// Left out by an older server.
    func decode(_ type: ServerAPI.Minutes.Type, forKey key: Key) throws -> ServerAPI.Minutes {
        try decodeIfPresent(type, forKey: key) ?? .init(wrappedValue: nil)
    }
}
