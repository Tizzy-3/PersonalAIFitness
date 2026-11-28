import Foundation

extension PlannerEngine {
    /// The exercises the AI is allowed to choose from, grouped by movement pattern.
    ///
    /// This is the only menu the model ever sees: every id here is a real catalogue exercise that
    /// already satisfies the user's equipment, exclusions and calibration stage. An id outside this
    /// pool is rejected when the plan is assembled, so the model cannot introduce a movement.
    public static func candidatePool(input: PlanningInput) throws -> [String: [String]] {
        try input.validate()
        var pool: [String: [String]] = [:]
        for pattern in [Pattern.squat, .hinge, .push, .pull, .core, .cardio] {
            let ids = candidates(pattern: pattern, input: input, simple: false).map(\.id)
                + candidates(pattern: pattern, input: input, simple: true).map(\.id)
            var unique: [String] = []
            for id in ids where !unique.contains(id) { unique.append(id) }
            if !unique.isEmpty { pool[pattern.rawValue] = unique }
        }
        return pool
    }

    /// Assembles a week from the AI's choices inside the validated pool, then re-validates it with the
    /// same rules the deterministic templates use.
    ///
    /// - Parameter choices: pattern raw value → exercise id, a subset of `candidatePool`.
    /// - Parameter preferredExerciseIDs: the user's stated preferences; used only to order the
    ///   remaining patterns that the AI did not choose explicitly.
    public static func synthesize(input: PlanningInput, choices: [String: String] = [:],
                                  preferredExerciseIDs: [String] = []) throws -> WeeklyPlanOption {
        try synthesize(input: input, choices: choices, preferredExerciseIDs: preferredExerciseIDs, version: profileRulesVersion)
    }

    static func synthesize(input: PlanningInput, choices: [String: String],
                           preferredExerciseIDs: [String], version: String) throws -> WeeklyPlanOption {
        try input.validate()
        guard version == rulesVersion || version == profileRulesVersion else {
            throw CoreError.invalidInput("无法重现这个周计划的规则版本。")
        }
        let pool = try candidatePool(input: input)
        for (pattern, id) in choices {
            guard let allowed = pool[pattern], allowed.contains(id) else {
                throw CoreError.invalidInput("所选动作不在本地允许的动作范围内：\(id)。")
            }
        }
        func ranked(_ pattern: Pattern) -> [String] {
            let allowed = pool[pattern.rawValue] ?? []
            let preferred = allowed.filter { preferredExerciseIDs.contains($0) }
            let primary = choices[pattern.rawValue].map { [$0] } ?? []
            var result = primary
            for id in preferred + allowed where !result.contains(id) { result.append(id) }
            return result
        }
        func pick(_ pattern: Pattern) throws -> String {
            guard let first = ranked(pattern).first else {
                throw CoreError.invalidInput("当前条件下没有可用的\(pattern.rawValue)类动作。请补充器械或调整排除项。")
            }
            return first
        }

        let hasCardio = pool[Pattern.cardio.rawValue] != nil
        let splits = version == profileRulesVersion ? splitWeekdays(input: input) : []
        let strength = version == profileRulesVersion
            ? personalizedStrengthWeekdays(input: input, hasCardio: hasCardio)
            : strengthWeekdays(input: input, hasCardio: hasCardio)
        let limits = input.minutesPerSession
        var days: [PlanningDay] = []
        for weekday in 1...7 {
            if !input.weekdays.contains(weekday) {
                days.append(PlanningDay(weekday: weekday, title: "休息与日常活动", items: [],
                                        estimatedMinutesLower: 0, estimatedMinutesUpper: 0,
                                        notes: ["没有训练处方；保持适合自己的普通日常活动。无强制补课。"]))
                continue
            }
            if let index = strength.firstIndex(of: weekday) {
                let split = splits.isEmpty ? nil : StrengthSplit(index: index)
                let items: [PlanningItem]
                let title: String
                var notes = ["先用轻重量或容易控制的变式校准，保留余力，不追求力竭。",
                             "估时含热身、所有规定休息、换动作与缓和；如实际超时，结束并保留记录。"]
                if version == profileRulesVersion {
                    let groups = split?.patterns ?? fittedStrengthPatterns(index: index)
                    items = try fittedStrengthItems(input: input, groups: groups, split: split, index: index, ranked: ranked)
                    title = split?.title ?? "基础力量 \(["A", "B", "C"][index])"
                    if items.count < 3 {
                        notes.append("根据已确认的可用时间、器械和动作范围，这次先安排两项主要动作。")
                    }
                } else {
                    items = try assembledItems(input: input, index: index, pick: pick)
                    title = "基础抗阻 \(["A", "B", "C"][index])"
                }
                let estimate = timeRange(items: items)
                guard estimate.upper <= limits else {
                    throw CoreError.invalidInput("组合后的训练超过可用时间，请减少动作或增加时间。")
                }
                days.append(PlanningDay(weekday: weekday, title: title,
                                        items: items, estimatedMinutesLower: estimate.lower,
                                        estimatedMinutesUpper: estimate.upper, notes: notes))
            } else if hasCardio {
                let id = try pick(.cardio)
                let minutes = min(input.experience == .regular ? 30 : 15, max(5, limits - 8))
                var item = PlanningItem(exerciseID: id, setCount: 1, targetReps: nil,
                                        targetSeconds: Double(minutes * 60), restSeconds: 0,
                                        notes: ["强度以能舒适交谈为起点，记录实际时长；没有距离就不生成速度。",
                                                "准备和结束时逐渐加快/放慢；出现异常不适停止。"])
                var adjusted = minutes
                while adjusted > 5, timeRange(items: [item]).upper > limits {
                    adjusted -= 1
                    item.targetSeconds = Double(adjusted * 60)
                }
                let estimate = timeRange(items: [item])
                guard estimate.upper <= limits else {
                    throw CoreError.invalidInput("有氧日的准备与缓和后仍超过时间预算，请增加可用时间。")
                }
                days.append(PlanningDay(weekday: weekday, title: "轻松有氧与习惯建立", items: [item],
                                        estimatedMinutesLower: estimate.lower,
                                        estimatedMinutesUpper: estimate.upper,
                                        notes: ["选择可舒适交谈的强度，不用未知最大心率推算精确心率区间。",
                                                "先从可承受的少量开始，不把成人活动指南当作第一周必须完成的配额。"]))
            } else {
                days.append(recoveryDay(weekday: weekday))
            }
        }
        var limitations = ["这是第一版校准安排，不是长期周期化结果；每周按实际表现复核。",
                           "未指定公斤数：能力未知时用轻重量或容易变式校准并记录实际结果。"]
        if version == profileRulesVersion, !hasCardio, strength.count < input.weekdays.count {
            limitations.append("你选了 \(input.weekdays.count) 天，本次安排 \(strength.count) 次。现有动作和器械不足以安排更多训练日，剩余日期留给恢复。")
        } else if !hasCardio, strength.count < input.weekdays.count || input.goal == .endurance {
            limitations.append(noCardioLimitation)
        }
        limitations += constraintLimitations(input: input)
        let option = WeeklyPlanOption(id: profileOptionID, title: "按你的情况组合",
                                      days: days,
                                      rationale: ["动作由 AI 在本地允许范围内选择，组数、休息和时间再由本地规则复核。",
                                                  "只使用你已确认的目标、经验、器械和时间；未知项没有补猜。",
                                                  "规则 \(version)；目录 \(catalogVersion)；估时 \(timingVersion)。"],
                                      limitations: limitations,
                                      rulesVersion: version)
        try validate(option: option, input: input)
        return option
    }

    /// Option id for a profile-fitted week. Kept separate from the template ids so stored plans
    /// remain distinguishable.
    public static let profileOptionID = "profile-fitted"
    public static let profileRulesVersion = "starter-week-2"

    enum StrengthSplit {
        case upper, lower

        init(index: Int) { self = index.isMultiple(of: 2) ? .upper : .lower }

        var title: String { self == .upper ? "上肢与核心" : "下肢力量" }

        var patterns: [Pattern] {
            self == .upper ? [.push, .pull, .core] : [.squat, .hinge]
        }
    }

    static func splitWeekdays(input: PlanningInput) -> [Int] {
        guard input.weekdays.count >= 4, input.goal != .endurance, !hasCardioCandidate(input: input) else { return [] }
        let available: (Pattern) -> Bool = { !candidates(pattern: $0, input: input, simple: false).isEmpty }
        guard StrengthSplit.upper.patterns.filter(available).count >= 2,
              StrengthSplit.lower.patterns.allSatisfy(available) else { return [] }
        return Array(input.weekdays.prefix(4))
    }

    static func personalizedStrengthWeekdays(input: PlanningInput, hasCardio: Bool) -> [Int] {
        let split = splitWeekdays(input: input)
        if !split.isEmpty { return split }
        guard !hasCardio, input.goal != .endurance else {
            return strengthWeekdays(input: input, hasCardio: hasCardio)
        }
        // A week has seven days, so checking all subsets stays small and avoids losing a feasible
        // day by always taking the first weekday in a run of adjacent dates.
        let days = input.weekdays
        var best: [Int] = []
        for mask in 1..<(1 << days.count) {
            let selected = days.enumerated().compactMap { (mask & (1 << $0.offset)) != 0 ? $0.element : nil }
            guard selected.count > best.count, selected.count <= 3,
                  zip(selected, selected.dropFirst()).allSatisfy({ left, right in right - left > 1 }),
                  let first = selected.first, let last = selected.last, last - first < 6 else { continue }
            best = selected
        }
        return best
    }

    private static func strengthPatterns(index: Int) -> [Pattern] {
        index == 1 ? [.hinge, .push, .pull, .squat, .core] : [.squat, .push, .pull, .hinge, .core]
    }

    private static func fittedStrengthPatterns(index: Int) -> [Pattern] {
        switch index {
        case 0: return [.squat, .pull, .push, .core, .hinge]
        case 1: return [.hinge, .push, .core, .pull, .squat]
        default: return [.squat, .push, .pull, .hinge, .core]
        }
    }

    private static func fittedStrengthItems(input: PlanningInput, groups: [Pattern], split: StrengthSplit?, index: Int,
                                            ranked: (Pattern) -> [String]) throws -> [PlanningItem] {
        var exercises = groups.compactMap { pattern in ranked(pattern).first.map { (pattern, $0) } }
        if let split, exercises.count < 3 {
            // Use at most one supplementary variant and balance which pattern gets it across the two sessions.
            let supplementPatterns = split == .upper ? groups.filter { $0 != .core } : groups
            let order = index < 2 ? supplementPatterns : Array(supplementPatterns.reversed())
            for pattern in order {
                let ids = ranked(pattern)
                if let variant = ids.dropFirst().first {
                    exercises.append((pattern, variant))
                    break
                }
            }
        }
        var items: [PlanningItem] = []
        for (pattern, id) in exercises.prefix(4) {
            let isDuration = ExerciseCatalog.exercise(id: id)?.metric == .duration
            let reps = input.goal == .strength || pattern == .hinge || pattern == .core ? 8 : 10
            items.append(PlanningItem(exerciseID: id, setCount: 1, targetReps: isDuration ? nil : reps,
                                      targetSeconds: isDuration ? 20 : nil, restSeconds: 60,
                                      notes: ["先用能控制的轻重量或容易变式，出现疼痛或异常不适就停止相关动作。"]))
        }
        while items.count > 2, timeRange(items: items).upper > input.minutesPerSession { items.removeLast() }
        guard items.count >= 2, timeRange(items: items).upper <= input.minutesPerSession else {
            throw CoreError.invalidInput("当前时间、器械和运动限制下，未找到两项能组成力量训练的动作。")
        }
        guard input.experience != .returning else { return items }
        for index in items.indices {
            var candidate = items
            candidate[index].setCount = 2
            candidate[index].restSeconds = input.goal == .strength && index == 0 ? 120 : 90
            if timeRange(items: candidate).upper <= input.minutesPerSession { items = candidate }
        }
        return items
    }

    private static func assembledItems(input: PlanningInput, index: Int,
                                       pick: (Pattern) throws -> String) throws -> [PlanningItem] {
        let groups = strengthPatterns(index: index)
        var selected: [String] = []
        for group in groups {
            // A missing pattern is skipped rather than faked: not every equipment set can support
            // every movement direction, and the caller checks the resulting coverage.
            guard let id = try? pick(group) else { continue }
            if !selected.contains(id) { selected.append(id) }
        }
        guard selected.count >= 2 else {
            throw CoreError.invalidInput("排除选项或器械条件下没有至少 2 个可行动作，请调整条件或手动创建。")
        }
        let sets = input.experience == .returning || input.minutesPerSession < 25 ? 1 : 2
        let reps = input.goal == .strength ? 8 : 10
        let rest = input.minutesPerSession < 25 ? 60.0 : input.goal == .strength ? 120.0 : 90.0
        var items = selected.map { id -> PlanningItem in
            let isDuration = ExerciseCatalog.exercise(id: id)?.metric == .duration
            return PlanningItem(exerciseID: id, setCount: sets, targetReps: isDuration ? nil : reps,
                                targetSeconds: isDuration ? 15 : nil, restSeconds: rest,
                                notes: ["首次不指定公斤数：选择能稳定完成且仍有余力的轻重量或容易变式，记录实际结果。",
                                        "没有 RPE/RIR 记录时不猜；出现疼痛或异常不适就停止相关动作。"])
        }
        while items.count > 2, timeRange(items: items).upper > input.minutesPerSession { items.removeLast() }
        if timeRange(items: items).upper > input.minutesPerSession {
            items = items.map { item in
                var reduced = item
                reduced.setCount = 1
                reduced.restSeconds = 60
                return reduced
            }
        }
        guard timeRange(items: items).upper <= input.minutesPerSession else {
            throw CoreError.invalidInput("含准备、休息与换动作后的时间仍不足，请增加时间或减少动作。")
        }
        return items
    }
}
