import SwiftUI
import FitnessCore

enum PlanningDisplay {
    static func weekday(_ day: Int) -> String {
        let names = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        return (1...7).contains(day) ? names[day - 1] : "未知星期"
    }
    static func decision(_ value: CoachDecision) -> String {
        switch value { case .pending: return "待确认"; case .accepted: return "已生效"; case .rejected: return "已拒绝" }
    }
    static func target(_ item: PlanningItem) -> String {
        target(sets: item.setCount, reps: item.targetReps, seconds: item.targetSeconds)
    }
    static func target(sets: Int, reps: Int?, seconds: Double?) -> String {
        if let reps { return "\(sets) 组 × \(reps) 次" }
        if let seconds {
            let duration = seconds >= 60 && seconds.truncatingRemainder(dividingBy: 60) == 0
                ? "\(UIInput.number(seconds / 60)) 分钟" : "\(UIInput.number(seconds)) 秒"
            return sets == 1 ? duration : "\(sets) 组 × \(duration)"
        }
        return "\(sets) 组"
    }
}

@MainActor
struct WeeklyScheduleView: View {
    let option: WeeklyPlanOption
    let store: TrainingStore
    @Binding var weekday: Int
    var notice: String? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 13) {
                Text(option.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text("\(option.days.filter { !$0.isRestDay }.count) 个训练日")
                    .font(.subheadline).foregroundStyle(FitnessTheme.muted)
                if let notice {
                    Text(notice).font(.footnote).foregroundStyle(FitnessTheme.muted)
                }
                if typeSize.isAccessibilitySize {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 6)], spacing: 6) { dayButtons }
                } else {
                    HStack(spacing: 4) { dayButtons }
                }
            }
            .padding(.vertical, 8)
        }
        if let day = option.days.first(where: { $0.weekday == weekday }) {
            Section {
                VStack(alignment: .leading, spacing: 5) {
                    Text(day.title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    if !day.isRestDay {
                        Text("\(day.items.count) 个动作 · 约 \(day.estimatedMinutesLower)–\(day.estimatedMinutesUpper) 分钟")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
                ForEach(day.items, id: \.exerciseID) { item in
                    if let exercise = ExerciseCatalog.exercise(id: item.exerciseID) {
                        NavigationLink { ExerciseDetailView(exercise: exercise, store: store) } label: {
                            HStack(spacing: 10) {
                                ExerciseTile(exercise: exercise, size: 46)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(exercise.name).font(.body.weight(.semibold))
                                    Text(PlanningDisplay.target(item) + (item.restSeconds > 0 ? " · 休息 \(UIInput.number(item.restSeconds)) 秒" : ""))
                                        .font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
                if !day.notes.isEmpty || day.items.contains(where: { !$0.notes.isEmpty }) {
                    DisclosureGroup("当天训练提示") {
                        let common = day.items.first?.notes.filter { note in
                            day.items.allSatisfy { $0.notes.contains(note) }
                        } ?? []
                        ForEach(Array(day.notes.enumerated()), id: \.offset) { _, note in
                            Text(note).font(.footnote).foregroundStyle(.secondary)
                        }
                        ForEach(Array(common.enumerated()), id: \.offset) { _, note in
                            Text(note).font(.footnote).foregroundStyle(.secondary)
                        }
                        ForEach(day.items, id: \.exerciseID) { item in
                            let specific = item.notes.filter { !common.contains($0) }
                            if !specific.isEmpty, let exercise = ExerciseCatalog.exercise(id: item.exerciseID) {
                                Text(exercise.name).font(.subheadline.weight(.semibold))
                                ForEach(Array(specific.enumerated()), id: \.offset) { _, note in
                                    Text(note).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            } header: {
                Text(PlanningDisplay.weekday(day.weekday))
            }
            .id(day.weekday)
        }
    }

    private var dayButtons: some View {
        ForEach(option.days) { day in
            let selected = day.weekday == weekday
            Button {
                weekday = day.weekday
            } label: {
                VStack(spacing: 4) {
                    Text(String(PlanningDisplay.weekday(day.weekday).suffix(1)))
                        .font(.subheadline.weight(.semibold))
                    Image(systemName: day.isRestDay ? "moon" : "bolt.fill").font(.caption2)
                }
                .frame(maxWidth: .infinity, minHeight: 48)
                .padding(.vertical, 4)
                .foregroundStyle(selected ? .white : FitnessTheme.ink)
                .background(selected ? FitnessTheme.trainingPanel : FitnessTheme.sunken, in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("\(PlanningDisplay.weekday(day.weekday))，\(day.title)")
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }
}

@MainActor
struct WeeklyOptionView: View {
    let option: WeeklyPlanOption
    let store: TrainingStore
    @State private var weekday = 1

    var body: some View {
        List {
            WeeklyScheduleView(option: option, store: store, weekday: $weekday)
            Section("方案依据") {
                ForEach(Array(option.rationale.enumerated()), id: \.offset) { _, text in Text(text) }
                Text("规则版本：\(option.rulesVersion)").font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            Section("限制与未知") {
                ForEach(Array(option.limitations.enumerated()), id: \.offset) { _, text in Text(text) }
                Text("时间是包含热身、组间休息与转换的估计区间。实际重量开训时从可控轻重量校准，不存在系统算出的最佳公斤数。")
            }.font(.footnote).foregroundStyle(.secondary)
        }
        .navigationTitle(option.title).navigationBarTitleDisplayMode(.inline)
    }
}

@MainActor
struct WeeklyProgramDetailView: View {
    let store: TrainingStore
    let programID: UUID
    var openWorkout: ((UUID) -> Void)? = nil
    @State private var workoutID: UUID?
    @State private var preWorkoutPlan: PlanVersion?
    @State private var pendingWorkoutID: UUID?
    @State private var issue: String?
    @State private var weekday = (Calendar.current.component(.weekday, from: .now) + 5) % 7 + 1

    private var program: WeeklyProgram? { store.weeklyPrograms.first { $0.id == programID } }

    var body: some View {
        List {
            if let program, let option = program.selectedOption {
                WeeklyScheduleView(option: option, store: store, weekday: $weekday)
                if let day = option.days.first(where: { $0.weekday == weekday }), !day.isRestDay {
                    Section {
                        Button("开始\(PlanningDisplay.weekday(day.weekday))的训练", systemImage: "play.fill") {
                            start(day: day, program: program)
                        }
                        .disabled(store.activeSession != nil || !store.visibleWeeklyPrograms.contains(where: { $0.id == programID }))
                    }
                }
                if let review = program.draft.input.constraintReview {
                    PlanningConstraintSummary(review: review)
                }
                Section("已确认周计划") {
                    Text(option.title).font(.headline)
                    Text(program.confirmedAt, format: .dateTime.year().month().day().hour().minute())
                        .font(.caption).foregroundStyle(.secondary)
                    LabeledContent("来源", value: program.draft.selection == nil ? "本地规则方案，由本人确认" : "规则候选 + AI 选择，由本人确认")
                    if let selection = program.draft.selection {
                        if selection.optionID != program.selectedOptionID {
                            Text("你最终选择了另一个可行候选。以下AI说明对应其原推荐，已生效安排以本页的最终方案为准。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Text(selection.explanation)
                        Text("以上是模型解释，实际动作和剂量以已确认的规则方案为准。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if !store.visibleWeeklyPrograms.contains(where: { $0.id == programID }) {
                        Text("此周计划已删除，当前仅供查看。训练历史保留；需要重新使用时，先在已删除计划中恢复。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if let ongoing = store.activeSession {
                    Section {
                        Button("恢复未结束的训练") { show(ongoing.id) }
                        Text("正在进行的训练保留其开始时快照，不会被本周排程覆盖。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if let activity = program.draft.input.constraintReview?.temporaryActivity,
                   let id = program.temporaryPlanVersionIDs?[activity.dateKey],
                   let temporary = store.planVersions.first(where: { $0.id == id }) {
                    Section("\(activity.dateKey) · 当天的轻松安排") {
                        ForEach(temporary.items) { item in
                            Text("\(item.exercise.name) · \(item.targetSeconds.map { "\(Int($0 / 60)) 分钟" } ?? "轻松活动")")
                        }
                        Text("仅在这个日期替换常规安排；当天请先记录身体状态。")
                            .font(.footnote).foregroundStyle(.secondary)
                        NavigationLink("记录今天的身体状态") { CheckInView(store: store) }
                        Button("开始这天的活动", systemImage: "play.fill") {
                            if store.scheduledPlan()?.id == temporary.id { preWorkoutPlan = temporary }
                            else { issue = "这份活动只适用于已确认的日期。" }
                        }.disabled(store.activeSession != nil)
                    }
                }
                Section("适用范围") {
                    Text("这是每周重复的保守起步安排，不是已经完成长期自动进阶、周期减量或身体恢复评估。需要修改时应重新生成草案并确认；已有训练历史保留。")
                    Text("从此页点击某天表示明确选择该次训练，日历不相同时也不会偷偷移动排期。")
                }.font(.footnote).foregroundStyle(.secondary)
            } else {
                ContentUnavailableView("没有找到周计划", systemImage: "calendar.badge.exclamationmark")
            }
        }
        .navigationTitle("本周计划").navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $workoutID) { id in WorkoutView(store: store, sessionID: id) }
        .sheet(item: $preWorkoutPlan, onDismiss: {
            if let id = pendingWorkoutID { pendingWorkoutID = nil; show(id) }
        }) { plan in
            NavigationStack { PreWorkoutConversationView(store: store, plan: plan, openWorkout: { pendingWorkoutID = $0 }) }
        }
        .fitnessError($issue)
    }

    private func start(day: PlanningDay, program: WeeklyProgram) {
        do {
            guard let id = program.dayPlanVersionIDs[day.weekday], let plan = store.planVersions.first(where: { $0.id == id }) else {
                throw CoreError.notFound("这天的训练计划")
            }
            guard store.canDiscussBeforeWorkout(plan) else {
                throw CoreError.invalidState("今天的训练安排或注意事项已变化，请先核对。")
            }
            preWorkoutPlan = plan
        } catch { issue = error.localizedDescription }
    }

    private func show(_ id: UUID) {
        if let openWorkout { openWorkout(id) } else { workoutID = id }
    }
}
