import XCTest
@testable import FitnessCore

final class ExerciseLibraryTests: XCTestCase {
    func testStableLegacyIdentitiesAndRecordingConventionsRemainAvailable() throws {
        let perHand = ["dumbbell-bench-press", "incline-dumbbell-press", "dumbbell-shoulder-press", "dumbbell-row", "dumbbell-rdl", "dumbbell-curl"]
        for slug in perHand { XCTAssertEqual(ExerciseCatalog.exercise(id: "builtin.\(slug)")?.loadConvention, .perHand) }
        XCTAssertEqual(ExerciseCatalog.exercise(id: "builtin.assisted-pull-up")?.loadConvention, .assistance)
        XCTAssertEqual(ExerciseCatalog.exercise(id: "builtin.plank")?.metric, .duration)
        for slug in ["walking", "running", "cycling"] {
            XCTAssertEqual(ExerciseCatalog.exercise(id: "builtin.\(slug)")?.kind, .cardio)
            XCTAssertEqual(ExerciseCatalog.exercise(id: "builtin.\(slug)")?.metric, .cardio)
        }
        for slug in ["push-up", "bodyweight-squat"] {
            XCTAssertEqual(ExerciseCatalog.exercise(id: "builtin.\(slug)")?.kind, .bodyweight)
            XCTAssertEqual(ExerciseCatalog.exercise(id: "builtin.\(slug)")?.loadConvention, .bodyweight)
        }
        XCTAssertNotNil(ExerciseCatalog.exercise(id: "builtin.lat-pulldown"))
        XCTAssertNotNil(ExerciseCatalog.exercise(id: "builtin.goblet-squat"))
    }

    func testCatalogHasUniqueValidMovementsAndResolvableAlternatives() throws {
        let ids = Set(ExerciseCatalog.exercises.map(\.id))
        XCTAssertEqual(ids.count, ExerciseCatalog.exercises.count)
        XCTAssertGreaterThanOrEqual(ids.count, 200)
        XCTAssertEqual(Set(ExerciseCatalog.exercises.map(\.name)).count, ExerciseCatalog.exercises.count)
        XCTAssertEqual(ids, Set(ExerciseDetails.entries.keys))
        for exercise in ExerciseCatalog.exercises {
            try exercise.validate()
            let detail = try XCTUnwrap(ExerciseDetails.details(for: exercise.id))
            XCTAssertGreaterThanOrEqual(exercise.instructions.count, 3)
            XCTAssertFalse(detail.movementPattern.isEmpty)
            XCTAssertFalse(detail.difficulty.isEmpty)
            XCTAssertFalse(detail.commonMistakes.isEmpty)
            for related in detail.alternativeIDs + detail.progressionIDs {
                XCTAssertTrue(ids.contains(related), "Missing movement \(related)")
                XCTAssertNotEqual(related, exercise.id)
            }
        }
    }

    func testSearchRecognizesAliasesSecondaryMusclesAndMultipleTerms() throws {
        let row = try XCTUnwrap(ExerciseCatalog.exercise(id: "builtin.dumbbell-row"))
        XCTAssertTrue(ExerciseDetails.matches(row, query: "单臂划船"))
        XCTAssertTrue(ExerciseDetails.matches(row, query: "哑铃 肱二头肌"))
        XCTAssertTrue(ExerciseDetails.matches(row, query: "single-arm dumbbell"))
        XCTAssertFalse(ExerciseDetails.matches(row, query: "哑铃 骑行"))
        XCTAssertTrue(ExerciseDetails.matches(row, query: " \n "))
    }

    func testCommonExercisesAreSearchableAndKeepTheirRecordingUnits() throws {
        let incline = try XCTUnwrap(ExerciseCatalog.exercise(id: "builtin.treadmill-incline-walking"))
        XCTAssertTrue(ExerciseDetails.matches(incline, query: "爬坡走 跑步机"))
        XCTAssertEqual(incline.metric, .cardio)
        let beltSquat = try XCTUnwrap(ExerciseCatalog.exercise(id: "builtin.belt-squat"))
        XCTAssertTrue(ExerciseDetails.matches(beltSquat, query: "腰带蹲"))
        XCTAssertEqual(beltSquat.loadConvention, .total)
        let carry = try XCTUnwrap(ExerciseCatalog.exercise(id: "builtin.dumbbell-suitcase-carry"))
        XCTAssertTrue(ExerciseDetails.matches(carry, query: "单侧农夫行走"))
        XCTAssertEqual(carry.metric, .duration)
        XCTAssertEqual(carry.loadConvention, .perHand)
        let row = try XCTUnwrap(ExerciseCatalog.exercise(id: "builtin.seated-cable-row"))
        XCTAssertTrue(ExerciseDetails.matches(row, query: "坐姿划船机"))
        let accessory = try XCTUnwrap(ExerciseCatalog.exercise(id: "builtin.band-clamshell"))
        XCTAssertTrue(ExerciseDetails.matches(accessory, query: "弹力带 蚌式"))
        XCTAssertNil(ExerciseDetails.details(for: accessory.id)?.media)
        XCTAssertEqual(PlannerEngine.catalogVersion, "2026.10.28.3")
    }

    func testMediaHasSpecificCreditsAndSafeLocalFilenames() throws {
        var videos = 0
        for detail in ExerciseDetails.entries.values {
            guard let media = detail.media else { continue }
            let imported = media.fileName.hasPrefix("fed-")
            XCTAssertEqual(URL(string: media.sourceURL)?.host, imported ? "pub-585d42eb1aa64a67aedf483ec328d3fe.r2.dev" : "wger.de")
            XCTAssertEqual(URL(string: media.sourceURL)?.scheme, "https")
            XCTAssertFalse(media.author.isEmpty)
            XCTAssertFalse(media.changes.isEmpty)
            if imported {
                XCTAssertEqual(media.licenseName, "视频使用由本人确认")
                XCTAssertEqual(media.licenseURL, "https://github.com/luisaraujoc/free-exercise-db-api#credits")
            } else { XCTAssertTrue(media.licenseURL.contains("creativecommons.org")) }
            for fileName in [media.fileName, media.posterFileName] {
                XCTAssertFalse(fileName.contains("/"))
                XCTAssertFalse(fileName.contains("\\"))
                XCTAssertFalse(fileName.contains(".."))
            }
            if media.kind == .video {
                videos += 1
                if imported {
                    // Exact probed runtime durations are recorded in the bundled source manifest.
                    XCTAssertNil(media.durationSeconds)
                } else { XCTAssertGreaterThan(try XCTUnwrap(media.durationSeconds), 0) }
                XCTAssertTrue(media.fileName.hasSuffix(".mp4"))
            }
        }
        XCTAssertGreaterThan(videos, 0)
    }
}
