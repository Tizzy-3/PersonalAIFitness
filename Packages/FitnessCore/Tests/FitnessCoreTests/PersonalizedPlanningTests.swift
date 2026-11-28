import Foundation
import XCTest
@testable import FitnessCore

final class PersonalizedPlanningTests: XCTestCase {
    private func interview() -> InterviewSession {
        let date = Date()
        var session = InterviewSession(createdAt: date)
        session.profile.adultStatus = ProfileField(value: true, provenance: .stated, confirmedAt: date)
        session.profile.primaryGoal = ProfileField(value: .generalFitness, provenance: .stated, confirmedAt: date)
        session.profile.experience = ProfileField(value: .beginner, provenance: .stated, confirmedAt: date)
        session.profile.weekdays = ProfileField(value: [1, 3, 5], provenance: .stated, confirmedAt: date)
        session.profile.minutesPerSession = ProfileField(value: 30, provenance: .stated, confirmedAt: date)
        session.profile.equipment = ProfileField(value: [.bodyweight, .dumbbells, .bench, .walkingSpace], provenance: .stated, confirmedAt: date)
        session.profile.restrictions = ProfileField(value: "无", provenance: .stated, confirmedAt: date)
        return session
    }

    private func reply(_ input: PlanningInput) throws -> PersonalizedPlanReply {
        let pool = try PlannerEngine.candidatePool(input: input)
        return PersonalizedPlanReply(choices: pool.mapValues { $0.last! }, explanation: "协议测试：根据已确认资料选择可用动作", limitations: ["实际重量待本人校准"])
    }

    func testModelChoicesActuallyDetermineMovementsAndCanBeReplayed() throws {
        let session = interview()
        let snapshot = AppSnapshot(interview: session)
        let input = try session.profile.planningInput()
        let selected = try reply(input)
        let draft = try PlanningDraft.makePersonalized(profile: session.profile, reply: selected, snapshot: snapshot,
                                                      providerHost: "fixture.invalid", model: "fixture")
        XCTAssertEqual(draft.personalization?.choices, selected.choices)
        XCTAssertEqual(draft.selection?.explanation, selected.explanation)
        XCTAssertEqual(draft.options, [try PlannerEngine.synthesize(input: draft.input, choices: selected.choices)])
        let locallyDefaulted = try PlannerEngine.synthesize(input: draft.input)
        XCTAssertNotEqual(draft.options[0].days.flatMap(\.items).map(\.exerciseID),
                          locallyDefaulted.days.flatMap(\.items).map(\.exerciseID))
        XCTAssertEqual(draft.decision, .pending)
        XCTAssertNil(draft.appliedProgramID)
        XCTAssertTrue(draft.matches(snapshot: snapshot))
    }

    func testFourDayFatLossInterviewWithNoCardioKeepsFourDaysAndFitsMovements() throws {
        var session = interview()
        session.profile.primaryGoal.value = .fatLoss
        session.profile.weekdays.value = [1, 2, 5, 7]
        session.profile.minutesPerSession.value = 25
        session.profile.equipment.value = [.bodyweight, .dumbbells, .bench]
        let snapshot = AppSnapshot(interview: session)
        let eligibility = session.planningEligibility(snapshot: snapshot)
        XCTAssertTrue(eligibility.canGenerate, eligibility.message)
        let input = try session.profile.planningInput()
        let selected = try reply(input)
        XCTAssertNil(selected.choices["cardio"])
        let draft = try PlanningDraft.makePersonalized(profile: session.profile, reply: selected, snapshot: snapshot,
                                                      providerHost: "fixture.invalid", model: "fixture")
        let restored = try JSONDecoder().decode(PlanningDraft.self, from: JSONEncoder().encode(draft))
        try restored.validate()
        let option = try XCTUnwrap(restored.options.first)
        XCTAssertEqual(option.days.map(\.weekday), Array(1...7))
        let sessions = option.days.filter { !$0.isRestDay }
        XCTAssertEqual(sessions.map(\.weekday), [1, 2, 5, 7])
        XCTAssertEqual(sessions.map(\.title), ["上肢与核心", "下肢力量", "上肢与核心", "下肢力量"])
        XCTAssertTrue(sessions.allSatisfy { $0.items.count >= 3 && $0.estimatedMinutesUpper <= 25 })
        XCTAssertTrue(sessions.flatMap(\.items).contains { $0.targetReps == 8 || $0.targetSeconds != nil })
        XCTAssertTrue(Set(sessions[0].items.map(\.exerciseID)).isDisjoint(with: sessions[3].items.map(\.exerciseID)))
        var crossed = option
        crossed.days[1].items = option.days[0].items
        XCTAssertThrowsError(try crossed.validate(input: input))
    }

    func testOlderPersonalizedWeekReplaysWithoutBeingReusedAsNewDraft() throws {
        var session = interview()
        session.profile.primaryGoal.value = .fatLoss
        session.profile.weekdays.value = [1, 2, 4, 5]
        session.profile.equipment.value = [.bodyweight, .dumbbells, .bench]
        let input = try session.profile.planningInput()
        let selected = try reply(input)
        var draft = try PlanningDraft.makePersonalized(profile: session.profile, reply: selected,
            snapshot: AppSnapshot(interview: session), providerHost: "fixture.invalid", model: "fixture")
        XCTAssertTrue(draft.isCurrentPersonalizedDraft)
        draft.options = [try PlannerEngine.synthesize(input: draft.input, choices: selected.choices,
                                                      preferredExerciseIDs: [], version: PlannerEngine.rulesVersion)]
        let restored = try JSONDecoder().decode(PlanningDraft.self, from: JSONEncoder().encode(draft))
        try restored.validate()
        XCTAssertFalse(restored.isCurrentPersonalizedDraft)
        XCTAssertEqual(restored.options[0].days.filter { !$0.isRestDay }.count, 2)
    }

    func testReplyRejectsMissingPatternInsteadOfLocallyPickingDefault() throws {
        let input = try interview().profile.planningInput()
        var selected = try reply(input)
        selected.choices.removeValue(forKey: selected.choices.keys.sorted().first!)
        XCTAssertThrowsError(try selected.validate(input: input))
    }

    func testUnknownMovementOrExtraPrescriptionFieldsAreRejected() throws {
        let input = try interview().profile.planningInput()
        var selected = try reply(input)
        selected.choices["squat"] = "invented.exercise"
        XCTAssertThrowsError(try selected.validate(input: input))
        let data = try JSONSerialization.data(withJSONObject: ["choices": [:], "explanation": "不合法", "limitations": [], "loadKG": 42])
        XCTAssertThrowsError(try PersonalizedPlanReply.decode(data: data, input: input))
    }

    func testConfirmedInterviewChangeInvalidatesUnconfirmedPersonalizedDraft() throws {
        let session = interview()
        let snapshot = AppSnapshot(interview: session)
        let draft = try PlanningDraft.makePersonalized(profile: session.profile, reply: reply(session.profile.planningInput()),
                                                      snapshot: snapshot, providerHost: "fixture.invalid", model: "fixture")
        var changed = snapshot
        changed.interview?.profile.minutesPerSession.value = 45
        XCTAssertFalse(draft.matches(snapshot: changed))
    }

    func testFrozenChoicesCannotBeChangedWithoutChangingValidatedWeek() throws {
        let session = interview()
        var draft = try PlanningDraft.makePersonalized(profile: session.profile, reply: reply(session.profile.planningInput()),
                                                      snapshot: AppSnapshot(interview: session), providerHost: "fixture.invalid", model: "fixture")
        draft.personalization?.choices["squat"] = "builtin.leg-press"
        XCTAssertThrowsError(try draft.validate())
    }

    func testPersonalizedPendingDraftSurvivesBackupRoundTrip() throws {
        let session = interview()
        var snapshot = AppSnapshot(interview: session)
        snapshot.planningDrafts = [try PlanningDraft.makePersonalized(profile: session.profile, reply: reply(session.profile.planningInput()),
                                                                    snapshot: snapshot, providerHost: "fixture.invalid", model: "fixture")]
        let restored = try SnapshotCodec.decode(SnapshotCodec.encode(snapshot))
        let restoredDraft = try XCTUnwrap(restored.planningDrafts?.first)
        let originalDraft = try XCTUnwrap(snapshot.planningDrafts?.first)
        XCTAssertEqual(restoredDraft.id, originalDraft.id)
        XCTAssertEqual(restoredDraft.options, originalDraft.options)
        XCTAssertEqual(restoredDraft.personalization?.choices, originalDraft.personalization?.choices)
        XCTAssertEqual(restoredDraft.createdAt.timeIntervalSince1970, originalDraft.createdAt.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertTrue(restoredDraft.matches(snapshot: restored))
    }

    func testOldDraftWithoutPersonalizationFieldStillDecodes() throws {
        let session = interview()
        let old = try PlanningDraft.make(input: session.profile.planningInput(), snapshot: AppSnapshot(interview: session))
        let encoded = try JSONEncoder().encode(old)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "personalization")
        let decoded = try JSONDecoder().decode(PlanningDraft.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(decoded.personalization)
        try decoded.validate()
    }

    func testBlankRestrictionCannotStandInForExplicitNoRestrictions() throws {
        var session = interview()
        session.profile.restrictions.value = ""
        XCTAssertThrowsError(try session.profile.planningInput())
    }
    func testCoachDurationIsBoundedAndFrozenWithTheTemporaryDate() throws {
        var session = interview()
        let now = session.createdAt
        let day = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: now))
        let key = TrainingConstraintReview.dateKey(day)
        session.profile.restrictions = ProfileField(value: "合成：某一天只做轻活动", provenance: .stated, confirmedAt: now)
        let activity = TemporaryActivityConstraint(dateKey: key, lightActivityAllowed: true, hasConcerningSymptoms: false)
        session.profile.constraintReview = TrainingConstraintReview(sourceText: session.profile.restrictions.value!, mode: .gentleActivity,
            painFreeConfirmed: true, allLimitsRepresentedConfirmed: true, confirmedAt: now, temporaryActivity: activity)
        let input = try session.profile.planningInput(at: now)
        var selected = try reply(input)
        selected.gentleMinutes = 10
        let decoded = try PersonalizedPlanReply.decode(data: JSONEncoder().encode(selected), input: input)
        XCTAssertEqual(decoded.gentleMinutes, 10)
        let draft = try PlanningDraft.makePersonalized(profile: session.profile, reply: selected,
            snapshot: AppSnapshot(interview: session), providerHost: "fixture.invalid", model: "fixture", at: now)
        XCTAssertEqual(try draft.temporaryActivityItem()?.targetSeconds, 600)
        XCTAssertEqual(draft.personalization?.gentleMinutes, 10)
        let restored = try JSONDecoder().decode(PlanningDraft.self, from: JSONEncoder().encode(draft))
        XCTAssertEqual(try restored.temporaryActivityItem()?.targetSeconds, 600)
        try restored.validate()
        selected.gentleMinutes = nil
        XCTAssertThrowsError(try selected.validate(input: input))
        selected.gentleMinutes = 20
        XCTAssertThrowsError(try selected.validate(input: input))
        var tooShort = input
        tooShort.minutesPerSession = 15
        selected.gentleMinutes = 15
        XCTAssertThrowsError(try selected.validate(input: tooShort))
        selected.gentleMinutes = 10
        XCTAssertThrowsError(try selected.validate(input: interview().profile.planningInput()))
    }

}
