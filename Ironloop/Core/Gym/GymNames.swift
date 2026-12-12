import Foundation

/// Gym-floor names for the open database's machines ("Butterfly" is the pec deck), the
/// equipment group each exercise belongs to, and common machines the database lacks.
enum GymNames {
    /// Database id → the name people use at the gym, plus other names to search by.
    static let renames: [String: (name: String, aliases: [String])] = [
        "db.Butterfly": ("Pec Deck (Machine Fly)", ["pec deck", "chest fly machine", "machine fly", "butterfly"]),
        "db.Reverse_Machine_Flyes": ("Reverse Pec Deck (Rear Delt Fly)", ["rear delt machine", "reverse fly machine", "rear delt fly"]),
        "db.Thigh_Abductor": ("Hip Abduction Machine", ["abductor", "outer thigh", "hip abduction"]),
        "db.Thigh_Adductor": ("Hip Adduction Machine", ["adductor", "inner thigh", "hip adduction"]),
        "db.Leverage_Chest_Press": ("Chest Press Machine", ["machine chest press", "seated chest press", "leverage"]),
        "db.Leverage_Incline_Chest_Press": ("Incline Chest Press Machine", ["machine incline press", "leverage"]),
        "db.Leverage_Decline_Chest_Press": ("Decline Chest Press Machine", ["machine decline press", "leverage"]),
        "db.Leverage_Shoulder_Press": ("Shoulder Press Machine", ["machine shoulder press", "leverage"]),
        "db.Machine_Shoulder_Military_Press": ("Seated Shoulder Press Machine", ["machine military press"]),
        "db.Leverage_Iso_Row": ("Seated Row Machine (Iso-Lateral)", ["machine row", "chest supported row", "iso row", "leverage"]),
        "db.Leverage_High_Row": ("High Row Machine", ["machine high row", "leverage"]),
        "db.Hyperextensions_Back_Extensions": ("Back Extension (Hyperextension)", ["back extension", "roman chair", "45 degree"]),
        "db.Dip_Machine": ("Seated Dip Machine", ["triceps dip machine", "dip"]),
        "db.Lying_T-Bar_Row": ("Chest-Supported T-Bar Row", ["t-bar row machine", "t bar"]),
        "db.Cable_Crossover": ("Cable Crossover (Cable Fly)", ["cable fly", "cable chest fly"]),
        "db.Low_Cable_Crossover": ("Low-to-High Cable Fly", ["cable fly", "low cable crossover"]),
        "db.Seated_One-arm_Cable_Pulley_Rows": ("Single-Arm Seated Cable Row", ["cable row", "one arm row"]),
        "db.Cable_Seated_Lateral_Raise": ("Seated Cable Lateral Raise", ["cable lateral", "side raise"]),
        "db.Standing_Calf_Raises": ("Standing Calf Raise Machine", ["calf machine"]),
        "db.Seated_Calf_Raise": ("Seated Calf Raise Machine", ["calf machine"]),
        "db.Hack_Squat": ("Hack Squat Machine", ["hack squat"]),
        "db.Glute_Ham_Raise": ("Glute-Ham Raise (GHD)", ["ghd", "glute ham"]),
        "db.Single-Leg_Leg_Extension": ("Single-Leg Leg Extension", ["quad extension"]),
        "db.Ab_Crunch_Machine": ("Ab Crunch Machine", ["abdominal machine", "crunch machine"]),
        "db.Calf_Press_On_The_Leg_Press_Machine": ("Calf Press on the Leg Press", ["calf machine", "leg press calf"]),
    ]

    /// Machines and cable moves found in most gyms that the open database doesn't have.
    /// No photos; the list shows the muscle-group icon for them.
    static let extras: [Exercise] = [
        make("machine-lateral-raise", "Machine Lateral Raise", .shoulders, ["Shoulders"], [],
             ["Sit with your chest against the pad and the arm pads just above your elbows.",
              "Raise your elbows out to the side until they reach shoulder height.",
              "Pause briefly, then lower slowly. Keep your shoulders down, away from your ears."],
             aliases: ["lateral raise machine", "side raise machine", "delt machine"]),
        make("cable-lateral-raise", "Single-Arm Cable Lateral Raise", .shoulders, ["Shoulders"], [],
             ["Set the pulley at its lowest point and stand side-on, holding the handle in the far hand.",
              "With a slight bend in the elbow, raise the arm out to the side to shoulder height.",
              "Lower under control; don't lean away to swing the weight up."],
             equipment: "Cable", aliases: ["cable lateral", "side raise"]),
        make("hip-thrust-machine", "Hip Thrust Machine", .legs, ["Glutes"], ["Hamstrings"],
             ["Sit with your upper back against the pad and the belt or pad across your hips.",
              "Feet flat, about hip-width apart, shins vertical at the top.",
              "Drive through your heels to lift your hips until your body is straight from knees to shoulders; squeeze your glutes.",
              "Lower slowly without letting the weight touch down between reps."],
             aliases: ["glute drive", "hip thrust"]),
        make("glute-kickback-machine", "Glute Kickback Machine", .legs, ["Glutes"], ["Hamstrings"],
             ["Set up on the machine with your forearms or chest on the pad and one foot on the platform.",
              "Push the platform back by extending the hip until your leg is in line with your body.",
              "Return slowly; keep your lower back still. Do all reps, then switch legs."],
             aliases: ["kickback machine", "glute machine"]),
        make("cable-glute-kickback", "Cable Glute Kickback", .legs, ["Glutes"], ["Hamstrings"],
             ["Attach an ankle strap to a low pulley and face the machine, holding it for balance.",
              "With a slight bend in the knee, kick the strapped leg straight back from the hip.",
              "Squeeze the glute at the top, then return slowly. Don't arch your lower back."],
             equipment: "Cable", aliases: ["kickback", "ankle strap"]),
        make("pendulum-squat", "Pendulum Squat", .legs, ["Quadriceps"], ["Glutes"],
             ["Stand on the platform with your shoulders under the pads and your back against the pad.",
              "Release the safety and squat down as deep as you can keep your heels flat.",
              "Drive back up through the whole foot. Re-engage the safety when done."],
             aliases: ["pendulum"]),
        make("belt-squat", "Belt Squat", .legs, ["Quadriceps"], ["Glutes", "Adductors"],
             ["Attach the belt around your hips and stand on the platform, feet a little wider than hips.",
              "Squat down keeping your chest up and knees tracking over your toes.",
              "Stand back up by pushing the floor away."],
             aliases: ["belt squat machine"]),
        make("seated-leg-press", "Horizontal Leg Press (Seated)", .legs, ["Quadriceps"], ["Glutes", "Hamstrings"],
             ["Sit with your back flat on the pad and feet hip-width on the platform.",
              "Bend your knees until they reach about 90 degrees without your lower back lifting.",
              "Press back out without locking your knees hard."],
             aliases: ["leg press machine", "seated leg press"]),
        make("machine-biceps-curl", "Biceps Curl Machine (Arm Curl)", .arms, ["Biceps"], [],
             ["Sit so your elbows line up with the machine's pivot and your upper arms rest on the pad.",
              "Curl the handles up while keeping your upper arms on the pad.",
              "Lower all the way down slowly."],
             aliases: ["arm curl machine", "bicep machine"]),
        make("assisted-dip-pullup", "Assisted Pull-up / Dip Machine", .back, ["Lats"], ["Biceps", "Triceps", "Chest"],
             ["Kneel or stand on the platform; the weight you set is the help you get, so less weight is harder.",
              "For pull-ups, grip the top handles and pull your chest up toward the bar; for dips, press down on the dip handles.",
              "Lower under control. Log the assistance in the weight field and aim to reduce it over time."],
             measure: .reps, aliases: ["assisted pull up", "assisted dip", "gravitron"]),
        make("cable-pull-through", "Cable Pull-Through", .legs, ["Glutes", "Hamstrings"], [],
             ["Face away from a low pulley with a rope between your legs, feet shoulder-width.",
              "Hinge at the hips, letting the rope pull your hands back between your legs.",
              "Drive your hips forward to stand tall and squeeze your glutes."],
             equipment: "Cable", aliases: ["pull through"]),
        make("smith-hip-thrust", "Smith Machine Hip Thrust", .legs, ["Glutes"], ["Hamstrings"],
             ["Sit with your upper back on a bench placed under the Smith bar, bar padded across your hips.",
              "Unrack and drive through your heels until your hips are level with your knees and shoulders.",
              "Lower slowly; keep your chin tucked."],
             equipment: "Machine", aliases: ["smith hip thrust"]),
    ]

    private static func make(_ id: String, _ name: String, _ category: Exercise.Category, _ primary: [String], _ secondary: [String],
                             _ steps: [String], equipment: String = "Machine", measure: Exercise.Measure = .weightReps,
                             aliases: [String] = []) -> Exercise {
        var e = Exercise(id: ExerciseLibrary.databasePrefix + "x." + id, name: name, category: category, equipment: equipment,
                         measure: measure, primaryMuscles: primary, secondaryMuscles: secondary, instructions: steps,
                         increment: equipment == "Cable" ? 2.5 : 5)
        e.aliases = aliases
        return e
    }

    /// Applies the gym names to the database list and adds the missing machines.
    static func adjusted(_ database: [Exercise]) -> [Exercise] {
        var list = database.map { ex -> Exercise in
            guard let r = renames[ex.id] else { return ex }
            var e = ex
            e.aliases = [ex.name] + r.aliases
            e.name = r.name
            return e
        }
        let names = Set(list.map { $0.name.lowercased() })
        list += extras.filter { !names.contains($0.name.lowercased()) }
        return list
    }
}

extension Exercise {
    /// The kind of kit an exercise needs, for filtering the library.
    enum Gear: String, CaseIterable, Identifiable {
        case machine, cable, dumbbell, barbell, bodyweight, kettlebell, bands, other

        var id: String { rawValue }
        var title: String {
            switch self {
            case .machine: "Machine"
            case .cable: "Cable"
            case .dumbbell: "Dumbbell"
            case .barbell: "Barbell"
            case .bodyweight: "Bodyweight"
            case .kettlebell: "Kettlebell"
            case .bands: "Bands"
            case .other: "Other"
            }
        }

        /// Groups worth a filter chip; the rest only show under "Any".
        static let filters: [Gear] = [.machine, .cable, .dumbbell, .barbell, .bodyweight, .kettlebell]
    }

    var gear: Gear {
        let e = equipment.lowercased()
        if e.contains("cable") { return .cable }
        if e.contains("smith") || e.contains("machine") || e.contains("leverage") || e.contains("sled") { return .machine }
        if e.contains("barbell") || e.contains("e-z") || e.contains("ez bar") { return .barbell }
        if e.contains("dumbbell") { return .dumbbell }
        if e.contains("kettlebell") { return .kettlebell }
        if e.contains("band") { return .bands }
        if e.isEmpty || e.contains("body") || e.contains("none") || e.contains("mat") || e.contains("pull-up bar") { return .bodyweight }
        return .other
    }

    /// Search across name, other names, equipment and muscles.
    func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty { return true }
        let words = q.split(separator: " ").map(String.init)
        let hay = ([name, equipment] + aliases + primaryMuscles + secondaryMuscles).joined(separator: " | ").lowercased()
        return words.allSatisfy { hay.contains($0) }
    }
}
