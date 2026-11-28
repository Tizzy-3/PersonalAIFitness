import SwiftUI
import FitnessCore

/// A short check-in before executing the scheduled day of an accepted weekly plan.
@MainActor
struct PreWorkoutConversationView: View {
    let store: TrainingStore
    let plan: PlanVersion
    let openWorkout: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var messageSize: CGFloat = 15
    @State private var showingDetails = false
    @State private var energy: Int?
    @State private var pain: Bool?
    @State private var soreness: Int?
    @State private var otherConcern: Bool?
    @State private var concernText = ""
    @State private var discussion: [CoachMessage] = []
    @State private var askingCoach = false
    @State private var minutes = ""
    @State private var proposal: AdjustmentProposal?
    @State private var verdict: ReadinessAssessment.Verdict?
    @State private var issue: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(plan.name).font(.title2.bold())
                    Text("今天的状态怎么样？")
                        .font(.subheadline).foregroundStyle(FitnessTheme.muted)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                if !showingDetails {
                    FitnessCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("精力如常，酸痛不明显，没有疼痛、新的运动限制或时间变化。")
                                .font(.body)
                            Button("状态如常，开始训练", action: startWithUsualStatus)
                                .buttonStyle(TrainingActionButtonStyle())
                            Button("今天有变化") {
                                showingDetails = true
                                proposal = nil
                            }
                            .buttonStyle(FitnessSecondaryButtonStyle())
                        }
                    }
                } else {
                    detailedStatus
                }
                if showingDetails, otherConcern == true {
                    ForEach(Array(discussion.enumerated()), id: \.offset) { _, line in
                        message((line.role == "user" ? "我：" : "教练：") + line.content)
                    }
                    TextField("告诉教练今天的情况", text: $concernText, axis: .vertical)
                        .lineLimit(2...5).textFieldStyle(.roundedBorder)
                    Button(askingCoach ? "教练正在看…" : "发给教练") { Task { await discussConcern() } }
                        .disabled(askingCoach || energy == nil || soreness == nil || pain == nil
                                  || concernText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .buttonStyle(TrainingActionButtonStyle())
                    if !discussion.isEmpty {
                        Text("如果你现在没有疼痛或异常不适，按已知医嘱可以轻松活动，且已说清所有已知限制，我会安排一个轻松的方案，再请你确认。")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("现在没有不适，可以轻松活动，已说明限制", action: suggestGentleActivity)
                            .disabled(askingCoach || pain != false || !concernText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .buttonStyle(.bordered)
                    }
                }
                if let proposal {
                    message(proposal.summary)
                    if let items = proposal.todayItems {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("建议今天这样练").font(.headline)
                            ForEach(items) { item in
                                Text("\(item.exercise.name) · " + PlanningDisplay.target(
                                    sets: item.setCount, reps: item.targetReps, seconds: item.targetSeconds))
                            }
                            Text("这是本次训练的安排。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Button("确认调整并开始", action: acceptAndStart)
                            .buttonStyle(TrainingActionButtonStyle())
                    } else if verdict == .normal {
                        Button("按原计划开始", action: acceptAndStart)
                            .buttonStyle(TrainingActionButtonStyle())
                    } else {
                        Text("这次没有可直接开始的调整，请先处理不适或补充情况。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }.padding(18)
        }
        .background(FitnessTheme.canvas)
        .navigationTitle("开练前")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("关闭", systemImage: "xmark") { dismiss() }
                    .labelStyle(.iconOnly)
            }
        }
        .fitnessError($issue)
    }

    private func message(_ text: String) -> some View {
        CoachMessageText(text: text, size: messageSize, color: FitnessTheme.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14).background(FitnessTheme.surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private var detailedStatus: some View {
        FitnessCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("现在的精力").font(.headline)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 88 : 48), spacing: 6)], spacing: 6) {
                    ForEach(1...5, id: \.self) { value in
                        answer("\(value)", selected: energy == value) { energy = value }
                    }
                }
                Text("1 很疲惫 · 5 精力很好").font(.caption).foregroundStyle(.secondary)
                Text("肌肉酸痛").font(.headline)
                answerPair {
                    answer("不明显", selected: soreness == 1) { soreness = 1 }
                    answer("比较明显", selected: soreness == 4) { soreness = 4 }
                }
                Text("有疼痛或异常不适吗？").font(.headline)
                answerPair {
                    answer("没有", selected: pain == false) { pain = false }
                    answer("有", selected: pain == true) { pain = true }
                }
                TextField("可用分钟数（可留空）", text: $minutes)
                    .keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                    .onChange(of: minutes) { _, _ in proposal = nil }
                Text("有新的运动限制吗？").font(.headline)
                answerPair {
                    answer("没有", selected: otherConcern == false) { otherConcern = false }
                        .disabled(!discussion.isEmpty || askingCoach)
                    answer("有，和教练说", selected: otherConcern == true) { otherConcern = true }
                }
                if otherConcern == false {
                    Button("查看今天的安排", action: assess)
                        .buttonStyle(TrainingActionButtonStyle())
                        .disabled(energy == nil || soreness == nil || pain == nil)
                }
            }
        }
    }

    private func answerPair(@ViewBuilder content: () -> some View) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 230 : 115), spacing: 6)], spacing: 6) {
            content()
        }
    }

    private func answer(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            proposal = nil
        } label: {
            Text(title)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(selected ? .white : FitnessTheme.ink)
                .background(selected ? FitnessTheme.trainingPanel : FitnessTheme.sunken, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func startWithUsualStatus() {
        assess(PreWorkoutCheckIn(energy: 3, sorenessLevel: 1, painReported: false), startIfNormal: true)
    }

    private func assess() {
        guard let energy, let soreness, let pain, otherConcern == false else { return }
        do {
            let available = try UIInput.integer(minutes, label: "可用分钟数")
            assess(PreWorkoutCheckIn(energy: energy, sorenessLevel: soreness,
                                     painReported: pain, availableMinutes: available))
        } catch { issue = error.localizedDescription }
    }

    private func assess(_ checkIn: PreWorkoutCheckIn, startIfNormal: Bool = false) {
        do {
            guard store.canDiscussBeforeWorkout(plan), store.activeSession == nil else {
                throw CoreError.invalidState("今天的安排已经变化，请返回后重新开始。")
            }
            try store.saveCheckIn(checkIn)
            let assessment = try store.refreshReadiness()
            let result = try store.proposeAdjustment(readiness: assessment, selectedPlan: plan)
            verdict = assessment.verdict
            proposal = result
            if startIfNormal, assessment.verdict == .normal, result.kind == .keep {
                acceptAndStart()
            }
        } catch { issue = error.localizedDescription }
    }

    private func discussConcern() async {
        guard let energy, let soreness, let pain else { return }
        askingCoach = true
        defer { askingCoach = false }
        do {
            let statement = concernText.trimmingCharacters(in: .whitespacesAndNewlines)
            let earlier = discussion.filter { $0.role == "user" }.map(\.content)
            let allStatements = (earlier + [statement]).joined(separator: "\n")
            guard allStatements.count <= 2_000 else {
                throw CoreError.invalidInput("今天补充的情况太长，请保留与训练有关的重点。")
            }
            let available = try UIInput.integer(minutes, label: "可用分钟数")
            let checkIn = PreWorkoutCheckIn(energy: energy, sorenessLevel: soreness,
                painReported: pain, availableMinutes: available, note: allStatements)
            try store.saveCheckIn(checkIn)
            let earlierDialogue = discussion.map { "\($0.role == "user" ? "本人" : "教练")：\($0.content)" }.joined(separator: "\n")
            let answer = try await CoachConversationService().reply(
                to: "这是今天训练前的对话：\n\(earlierDialogue)\n本人：\(statement)\n请继续了解当天情况；不要声称修改已生效。", store: store)
            discussion.append(CoachMessage(role: "user", content: statement))
            discussion.append(CoachMessage(role: "assistant", content: answer))
            concernText = ""
        } catch { issue = error.localizedDescription }
    }

    private func suggestGentleActivity() {
        do {
            guard let energy, let soreness, pain == false, store.canDiscussBeforeWorkout(plan) else {
                throw CoreError.invalidState("今天的安排已经变化，请返回后重新开始。")
            }
            let statements = discussion.filter { $0.role == "user" }.map(\.content).joined(separator: "\n")
            let available = try UIInput.integer(minutes, label: "可用分钟数")
            try store.saveCheckIn(PreWorkoutCheckIn(energy: energy, sorenessLevel: soreness,
                painReported: false, availableMinutes: available, note: statements))
            proposal = try store.proposeGentleToday(lightActivityConfirmed: true, limitsCompleteConfirmed: true, selectedPlan: plan)
            verdict = .conservative
        } catch { issue = error.localizedDescription }
    }

    private func acceptAndStart() {
        do {
            guard let proposal, store.canDiscussBeforeWorkout(plan) else {
                throw CoreError.invalidState("今天的安排已经变化，请返回后重新开始。")
            }
            _ = try store.acceptAdjustment(id: proposal.id)
            let session = try store.startWorkout(plan: plan)
            openWorkout(session.id)
            dismiss()
        } catch { issue = error.localizedDescription }
    }
}
