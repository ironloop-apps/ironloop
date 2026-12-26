// swift-tools-version:5.10
// Logic-only package for running unit tests on Linux (`swift test`), without Xcode.
// The iOS app itself is built from project.yml; this package only compiles the
// Foundation-only files listed below, as a module named Ironloop so the app's
// XCTest files work unchanged with `@testable import Ironloop`.
import PackageDescription

let logic = [
    "Ironloop/Core/Air/IndianAQI.swift",
    "Ironloop/Core/Backup/AnswerLogic.swift",
    "Ironloop/Core/Backup/BackupSettings.swift",
    "Ironloop/Core/Backup/RestoreSwap.swift",
    "Ironloop/Core/Backup/ServerAPI.swift",
    "Ironloop/Core/Breakdown.swift",
    "Ironloop/Core/Cabinet/CabinetLogic.swift",
    "Ironloop/Core/Cabinet/GroceryLogic.swift",
    "Ironloop/Core/Cabinet/GrocerySamples.swift",
    "Ironloop/Core/Capture/CaptureSorting.swift",
    "Ironloop/Core/Countdowns/CountdownLogic.swift",
    "Ironloop/Core/Dues/DueLogic.swift",
    "Ironloop/Core/Sync/ImportWatch.swift",
    "Ironloop/Core/Sync/SyncLogic.swift",
    "Ironloop/Core/Emergency/EmergencyCard.swift",
    "Ironloop/Core/Dues/DueText.swift",
    "Ironloop/Core/Gym/CardioLogic.swift",
    "Ironloop/Core/Gym/Exercise.swift",
    "Ironloop/Core/Gym/FocusWorkout.swift",
    "Ironloop/Core/Gym/GymCoach.swift",
    "Ironloop/Core/Gym/GymLogic.swift",
    "Ironloop/Core/Gym/GymNames.swift",
    "Ironloop/Core/Gym/GymWeekLogic.swift",
    "Ironloop/Core/Gym/Program.swift",
    "Ironloop/Core/Gym/Progression.swift",
    "Ironloop/Core/Gym/WeightFormat.swift",
    "Ironloop/Core/Habits/HabitLogic.swift",
    "Ironloop/Core/Habits/HabitTicks.swift",
    "Ironloop/Core/Health/DoctorSummaryLogic.swift",
    "Ironloop/Core/Health/HealthLogic.swift",
    "Ironloop/Core/Ask/AskLogic.swift",
    "Ironloop/Core/Meals/MealLogic.swift",
    "Ironloop/Core/Meals/MealSamples.swift",
    "Ironloop/Core/Meds/DoseRecords.swift",
    "Ironloop/Core/Meds/MedForm.swift",
    "Ironloop/Core/Meds/MedScanLogic.swift",
    "Ironloop/Core/Meds/MedSchedule.swift",
    "Ironloop/Core/Recipes/KitchenMeasure.swift",
    "Ironloop/Core/Recipes/RecipeLogic.swift",
    "Ironloop/Core/Reminders/ReminderPlan.swift",
    "Ironloop/Core/NumberText.swift",
    "Ironloop/Core/Say/SayMatch.swift",
    "Ironloop/Core/Say/SayModels.swift",
    "Ironloop/Core/Say/SayPlan.swift",
    "Ironloop/Core/Say/SaySamples.swift",
    "Ironloop/Core/Say/SayShelf.swift",
    "Ironloop/Core/Say/SayStore.swift",
    "Ironloop/Core/Say/SayTaken.swift",
    "Ironloop/Core/Say/SayWords.swift",
    "Ironloop/Core/Say/SayText.swift",
    "Ironloop/Core/Say/SayTime.swift",
    "Ironloop/Core/Navigation.swift",
    "Ironloop/Core/ShoppingLogic.swift",
    "Ironloop/Core/TextFind.swift",
    "Ironloop/Core/Week/WeekClock.swift",
    "Ironloop/Core/Week/WeekLogic.swift",
    "Ironloop/Core/Week/WeekSamples.swift",
    "Ironloop/Shared/DayZone.swift",
    "Ironloop/Shared/SafeNumber.swift",
    "Ironloop/Shared/WidgetData.swift",
    "LinuxShims/ServerConfig.swift",
]

let tests = [
    "AnswerLogicTests.swift",
    "CabinetTests.swift",
    "CardioTests.swift",
    "CountdownTests.swift",
    "DayZoneTests.swift",
    "DoseRecordsTests.swift",
    "DueTextTests.swift",
    "DuesTests.swift",
    "FocusWorkoutTests.swift",
    "GymCoachTests.swift",
    "SyncLogicTests.swift",
    "EmergencyCardTests.swift",
    "GymNamesTests.swift",
    "GymWeekTests.swift",
    "NavigationTests.swift",
    "GroceryTests.swift",
    "HabitTests.swift",
    "HealthRecipeTests.swift",
    "ImportWatchTests.swift",
    "IndianAQITests.swift",
    "DoctorSummaryTests.swift",
    "MealTests.swift",
    "MedScanTests.swift",
    "MedScheduleTests.swift",
    "NumberTextTests.swift",
    "ProgressionTests.swift",
    "ReminderPlanTests.swift",
    "SafeNumberTests.swift",
    "BackupSettingsTests.swift",
    "RestoreSwapTests.swift",
    "SayPlanTests.swift",
    "SayTakenTests.swift",
    "SayTimeTests.swift",
    "TextFindTests.swift",
    "WeekTests.swift",
    "WidgetDataTests.swift",
]

var targets: [Target] = [
    .target(
        name: "Ironloop", path: ".", sources: logic,
        resources: [
            .copy("Ironloop/Resources/exercises.json"),
            .copy("Ironloop/Resources/exercise-db.json"),
            .process("Ironloop/Resources/ExercisePhotos"),
        ]
    ),
    .testTarget(name: "IronloopLogicTests", dependencies: ["Ironloop"], path: "IronloopTests", sources: tests),
]

#if os(Linux)
// Plays random orders of events against the app's logic, see Soak/README.md. Never part of the app.
targets += [
    .executableTarget(name: "SoakGather", path: "Soak/Gather"),
    .plugin(name: "SoakGatherPlugin", capability: .buildTool(), dependencies: ["SoakGather"], path: "Soak/GatherPlugin"),
    .executableTarget(name: "IronloopSoak", path: "Soak/Run", plugins: ["SoakGatherPlugin"]),
]
#endif

let package = Package(name: "IronloopLogic", targets: targets)
