import SwiftUI
import FitnessCore

@MainActor
struct TodayView: View {
    let store: TrainingStore
    let openWorkout: (UUID) -> Void
    let editPlan: (PlanVersion?) -> Void
    let openSettings: () -> Void
    @State private var issue: String?
    @State private var preWorkoutPlan: PlanVersion?
    @State private var pendingWorkoutID: UUID?

    var body: some View {
        let plan = store.scheduledPlan()
        let program = store.currentWeeklyProgram
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Date.now, format: .dateTime.month().day().weekday(.wide).locale(Locale(identifier: "zh_CN")))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(FitnessTheme.muted)
                    Text("今天").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                }
                trainingCard(plan: plan, program: program)
                if let program {
                    NavigationLink {
                        WeeklyProgramDetailView(store: store, programID: program.id, openWorkout: openWorkout)
                    } label: {
                        HStack {
                            Label("本周计划", systemImage: "calendar")
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote)
                        }
                    }
                    .buttonStyle(FitnessSecondaryButtonStyle())
                }
                if let plan, store.activeSession == nil {
                    exercisePreview(plan)
                }
                if let proposal = store.pendingAdjustment, proposal.kind != .keep {
                    PendingAdjustmentCard(proposal: proposal,
                                          isStale: store.isAdjustmentStale(proposal),
                                          destination: { AdjustmentReviewView(store: store) })
                }
                shortcuts(plan: plan, program: program)
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 28)
        }
        .background(FitnessTheme.canvas)
        .foregroundStyle(FitnessTheme.ink)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $preWorkoutPlan, onDismiss: {
            if let id = pendingWorkoutID {
                pendingWorkoutID = nil
                openWorkout(id)
            }
        }) { plan in
            NavigationStack {
                PreWorkoutConversationView(store: store, plan: plan, openWorkout: { pendingWorkoutID = $0 })
            }
        }
        .onAppear { Haptics.prepare() }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink { ExerciseLibraryView(store: store) } label: {
                    Image(systemName: "books.vertical")
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("动作库")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: openSettings) {
                    Image(systemName: "person.crop.circle")
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("设置与个人资料")
            }
        }
        .fitnessError($issue)
    }

    private func trainingCard(plan: PlanVersion?, program: WeeklyProgram?) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let ongoing = store.activeSession {
                trainingHeading(ongoing.name, detail: "已完成 \(ongoing.completedWorkingSets) / \(ongoing.plannedWorkingSets) 组",
                                symbol: "timer")
                Button("继续训练") { openWorkout(ongoing.id) }
                    .buttonStyle(TrainingActionButtonStyle(inPanel: true))
            } else if let plan {
                trainingHeading(plan.name, detail: trainingSummary(plan, program: program),
                                symbol: "figure.strengthtraining.traditional")
                Button("开始训练", systemImage: "play.fill") {
                    if program == nil { start(plan) }
                    else { preWorkoutPlan = plan }
                }
                .buttonStyle(TrainingActionButtonStyle(inPanel: true))
            } else if program != nil {
                trainingHeading("今天休息", detail: store.isConstraintRestDay() ? "按已确认的运动限制安排" : "本周安排里留给恢复的一天",
                                symbol: "moon.zzz")
            } else {
                trainingHeading("安排你的第一周", detail: "聊聊目标、可用时间和运动限制，教练来排训练。",
                                symbol: "calendar.badge.plus")
                NavigationLink {
                    CoachInterviewView(store: store, prepareFirstWeek: true)
                } label: {
                    Label("制定一周计划", systemImage: "arrow.right")
                }
                .buttonStyle(TrainingActionButtonStyle(inPanel: true))
            }
        }
        .padding(19)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(FitnessTheme.trainingPanel, in: RoundedRectangle(cornerRadius: 22))
        .foregroundStyle(.white)
    }

    private func trainingHeading(_ title: String, detail: String, symbol: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 20) {
                trainingHeadingText(title, detail: detail)
                Spacer(minLength: 0)
                trainingBadge(symbol)
            }
            trainingHeadingText(title, detail: detail)
        }
    }

    private func trainingHeadingText(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
            Text(detail).font(.subheadline).foregroundStyle(.white.opacity(0.83))
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func trainingBadge(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.title3.weight(.medium))
            .frame(width: 44, height: 44)
            .background(.white.opacity(0.13), in: Circle())
            .accessibilityHidden(true)
    }

    private func trainingSummary(_ plan: PlanVersion, program: WeeklyProgram?) -> String {
        let count = "\(plan.items.count) 个动作"
        if let program, let weekday = program.dayPlanVersionIDs.first(where: { $0.value == plan.id })?.key,
           let day = program.selectedOption?.days.first(where: { $0.weekday == weekday }) {
            return "\(count) · 约 \(day.estimatedMinutesLower)–\(day.estimatedMinutesUpper) 分钟"
        }
        if program?.temporaryPlanVersionIDs?.values.contains(plan.id) == true,
           let seconds = plan.items.first?.targetSeconds {
            return "\(count) · 轻活动 \(UIInput.number(seconds / 60)) 分钟"
        }
        return "\(count) · \(plan.items.reduce(0) { $0 + $1.setCount }) 组"
    }

    private func exercisePreview(_ plan: PlanVersion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("训练动作").font(.headline).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(plan.items) { item in
                    NavigationLink { ExerciseDetailView(exercise: item.exercise, store: store) } label: {
                        HStack(spacing: 12) {
                            ExerciseTile(exercise: item.exercise, size: 48)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.exercise.name).font(.body.weight(.semibold))
                                Text(PlanningDisplay.target(sets: item.setCount, reps: item.targetReps, seconds: item.targetSeconds))
                                    .font(.subheadline).foregroundStyle(FitnessTheme.muted)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(FitnessTheme.muted)
                        }
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if item.id != plan.items.last?.id { Divider() }
                }
            }
            .padding(.horizontal, 13)
            .background(FitnessTheme.surface, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private func shortcuts(plan: PlanVersion?, program: WeeklyProgram?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.activeSession == nil {
                if let plan {
                    if store.canProposeReduction(for: plan) {
                        NavigationLink("查看缩短训练的方案") { AdjustmentReviewView(store: store, proposeOnOpen: true) }
                            .frame(minHeight: 44)
                    }
                    if program == nil {
                        Button("编辑计划") { editPlan(plan) }.frame(minHeight: 44)
                    }
                } else {
                    Button("开始自由训练") { start(nil) }.frame(minHeight: 44)
                    if program == nil {
                        Button("手动创建计划") { editPlan(nil) }.frame(minHeight: 44)
                    }
                }
            }
            NavigationLink("身体状态") { HealthStatusView(store: store) }.frame(minHeight: 44)
            if plan != nil {
                NavigationLink("记录身体状态") { CheckInView(store: store) }.frame(minHeight: 44)
            }
        }
        .font(.subheadline)
    }

    private func start(_ plan: PlanVersion?) {
        do { openWorkout(try store.startWorkout(plan: plan).id) }
        catch { issue = error.localizedDescription }
    }
}
