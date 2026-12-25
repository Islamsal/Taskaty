import SwiftUI
import TaskatyCore

// MARK: - Progression Task Card (Crumbl-Inspired Stepped Milestone Track)

/// Multi-step Progression task card inspired by the horizontal Live Activity stepper:
/// evenly distributed interactive circular nodes (`30pt` visual / `40pt` hit target) joined
/// by `5pt` rounded-cap segmented progress bars with crisp `4pt` gaps and 50% active leading fill.
public struct ProgressionCardView: View {
    @Environment(\.taskatyPalette) private var palette
    @Environment(\.taskatyLanguage) private var language

    public let task: TaskItem
    public let store: TaskStore

    private var l10n: TaskatyL10n { TaskatyL10n(language) }

    @ViewState private var isCardHovered = false
    @ViewState private var isPopoverPresented = false
    @ViewState private var isExpanded: Bool
    @ViewState private var hoveredStepId: UUID?
    @ViewState private var newStepTitle = ""
    @ViewState private var editingStepId: UUID?
    @ViewState private var editingStepDraft = ""
    @FocusState private var isAddStepFocused: Bool
    @FocusState private var isStepTitleFocused: Bool

    public init(task: TaskItem, store: TaskStore, startsExpanded: Bool = false) {
        self.task = task
        self.store = store
        _isExpanded = State(initialValue: startsExpanded || task.steps.isEmpty)
    }

    private var completedCount: Int { task.completedStepCount }
    private var totalSteps: Int { task.steps.count }
    private var firstIncompleteIndex: Int? {
        task.steps.firstIndex { !$0.isCompleted }
    }

    private var currentStepLabel: String {
        if totalSteps == 0 {
            return l10n.isArabic ? "لا توجد خطوات مرحلية بعد" : "No milestone steps yet"
        }
        if let active = task.currentActiveStep {
            return active.title
        }
        return l10n.isArabic ? "اكتملت جميع الخطوات" : "All steps completed"
    }

    private var currentStepSublabel: String {
        if totalSteps == 0 {
            return l10n.isArabic ? "أضف أول خطوة بالأسفل" : "Add your first step below"
        }
        if let idx = firstIncompleteIndex {
            return l10n.isArabic
                ? "الخطوة \(idx + 1) من \(totalSteps) · انقر على أي دائرة لإكمالها"
                : "Step \(idx + 1) of \(totalSteps) · Tap any circle to check"
        }
        return l10n.isArabic
            ? "اكتمل \(totalSteps) من \(totalSteps)"
            : "\(totalSteps) of \(totalSteps) completed"
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerRow

            if !task.steps.isEmpty {
                milestoneTrack
            }

            bottomSummaryRow

            if isExpanded || task.steps.isEmpty {
                expandedStepList
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .smokedGlassSurface(cornerRadius: TaskatyMetrics.radiusPanel, elevated: true)
        .overlay {
            if isCardHovered || isPopoverPresented {
                RoundedRectangle(cornerRadius: TaskatyMetrics.radiusPanel, style: .continuous)
                    .strokeBorder(palette.hairlineStrong.opacity(0.6), lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
        }
        .onHover { hovering in
            withAnimation(TaskatyMetrics.easeHover) {
                isCardHovered = hovering
            }
        }
        .contextMenu {
            Button(l10n.isArabic ? "تخصيص…" : "Customize…") {
                isPopoverPresented = true
            }
            Button(l10n.isArabic ? "إضافة خطوة" : "Add Step") {
                withAnimation(TaskatyMetrics.springSnappy) {
                    isExpanded = true
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    isAddStepFocused = true
                }
            }
            Divider()
            Button(l10n.thisDay) {
                store.updateTaskPeriod(taskId: task.id, period: .thisDay)
            }
            Button(l10n.twentyFourHours) {
                store.updateTaskPeriod(taskId: task.id, period: .twentyFourHours)
            }
            Divider()
            Button(l10n.convertToSingleTask) {
                store.convertToNormalTask(taskId: task.id)
            }
            Divider()
            Button(l10n.isArabic ? "حذف" : "Delete", role: .destructive) {
                store.deleteTask(taskId: task.id)
            }
        }
        .onChange(of: task.steps.count) { oldCount, newCount in
            if oldCount == 0 && newCount > 0 && !isExpanded {
                withAnimation(TaskatyMetrics.springSnappy) {
                    isExpanded = true
                }
            }
        }
    }

    // MARK: - Header

    private var headerRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.textSecondary)

                Text(task.title)
                    .font(TaskatyTypography.taskTitleMedium)
                    .foregroundStyle(task.isCompleted ? palette.textCompleted : palette.textPrimary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            // Non-default period pill
            if task.period != .thisDay {
                HStack(spacing: 4) {
                    Image(systemName: task.period.iconName)
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("\(task.period.shortLabel) · \(task.remainingDescription(at: store.lastSweepDate))")
                        .font(TaskatyTypography.numericSmall)
                }
                .foregroundStyle(palette.textSecondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background {
                    RoundedRectangle(cornerRadius: TaskatyMetrics.radiusKeycap, style: .continuous)
                        .fill(palette.keycapFill)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: TaskatyMetrics.radiusKeycap, style: .continuous)
                        .strokeBorder(palette.hairline, lineWidth: 0.75)
                }
            }

            // Step progress pill
            Text("\(completedCount) / \(totalSteps) \(totalSteps == 1 ? "step" : "steps")")
                .font(TaskatyTypography.numericSmall)
                .foregroundStyle(
                    (totalSteps > 0 && completedCount == totalSteps)
                        ? palette.textPrimary
                        : palette.textSecondary
                )
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background {
                    RoundedRectangle(cornerRadius: TaskatyMetrics.radiusKeycap, style: .continuous)
                        .fill(palette.interactive)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: TaskatyMetrics.radiusKeycap, style: .continuous)
                        .strokeBorder(palette.hairlineStrong, lineWidth: 0.75)
                }

            NotionGripButton(
                isRowHovered: isCardHovered,
                isActive: isPopoverPresented,
                restingOpacity: 0.0,
                accessibilityLabel: "Customize progression \(task.title)"
            ) {
                isPopoverPresented.toggle()
            }
            .popover(isPresented: $isPopoverPresented, arrowEdge: language.isRTL ? .leading : .trailing) {
                TaskCustomizationPopover(
                    task: task,
                    store: store,
                    onRequestAddStep: {
                        withAnimation(TaskatyMetrics.springSnappy) {
                            isExpanded = true
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                            isAddStepFocused = true
                        }
                    },
                    onDismiss: { isPopoverPresented = false }
                )
                .taskatyPalette(palette)
                .taskatyLanguage(language)
            }
        }
    }

    // MARK: - Horizontal Stepped Milestone Track

    @ViewBuilder
    private var milestoneTrack: some View {
        let trackContent = HStack(spacing: 4) {
            ForEach(Array(task.steps.enumerated()), id: \.element.id) { index, step in
                milestoneNode(step: step, index: index)

                if index < task.steps.count - 1 {
                    let nextStep = task.steps[index + 1]
                    connectorSegment(
                        leftCompleted: step.isCompleted,
                        rightCompleted: nextStep.isCompleted,
                        isLeadingIntoCurrent: firstIncompleteIndex == index + 1
                    )
                }
            }
        }
        .padding(.vertical, 2)

        if task.steps.count > 6 {
            ScrollView(.horizontal, showsIndicators: false) {
                trackContent
                    .padding(.horizontal, 2)
            }
        } else {
            trackContent
        }
    }

    private func milestoneNode(step: ProgressionStep, index: Int) -> some View {
        let isHovered = hoveredStepId == step.id
        let isCurrent = firstIncompleteIndex == index
        let diameter: CGFloat = 30
        let hitTarget: CGFloat = TaskatyMetrics.comfortableHitTarget

        return Button {
            withAnimation(TaskatyMetrics.springTactile) {
                store.toggleProgressionStep(taskId: task.id, stepId: step.id)
            }
        } label: {
            ZStack {
                // Soft backlight halo behind completed milestones on dark theme
                if step.isCompleted && palette.isDark {
                    Circle()
                        .fill(palette.lightBloom.opacity(0.28))
                        .frame(width: diameter + 10, height: diameter + 10)
                        .blur(radius: 5)
                }

                // Circle body
                Circle()
                    .fill(nodeFillColor(isCompleted: step.isCompleted, isHovered: isHovered))
                    .frame(width: diameter, height: diameter)
                    .overlay {
                        Circle()
                            .strokeBorder(
                                nodeStrokeColor(isCompleted: step.isCompleted, isCurrent: isCurrent, isHovered: isHovered),
                                lineWidth: isCurrent || isHovered ? 1.25 : 0.85
                            )
                    }
                    .shadow(
                        color: step.isCompleted && palette.isDark
                            ? palette.lightBloom.opacity(0.32)
                            : Color.black.opacity(step.isCompleted ? 0.10 : 0.0),
                        radius: 4,
                        x: 0,
                        y: step.isCompleted ? 0 : 1
                    )

                // Glyph: Checkmark when completed, SF Symbol or step number otherwise
                if step.isCompleted {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(palette.checkGlyphChecked)
                } else if let iconName = step.iconName, !iconName.isEmpty {
                    Image(systemName: iconName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isHovered || isCurrent ? palette.textPrimary : palette.textSecondary)
                } else {
                    Text("\(index + 1)")
                        .font(TaskatyTypography.numericSmall.weight(.semibold))
                        .foregroundStyle(isHovered || isCurrent ? palette.textPrimary : palette.textSecondary)
                }
            }
            .scaleEffect(isHovered ? 1.07 : 1.0)
            .frame(width: hitTarget, height: hitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(TaskatyMetrics.easeHover) {
                hoveredStepId = hovering ? step.id : (hoveredStepId == step.id ? nil : hoveredStepId)
            }
        }
        .help(step.title)
        .accessibilityLabel("Step \(index + 1): \(step.title)")
        .accessibilityValue(step.isCompleted ? "Completed" : "Not completed")
    }

    private func nodeFillColor(isCompleted: Bool, isHovered: Bool) -> Color {
        if isCompleted {
            return palette.isDark ? palette.lightCore : palette.textPrimary
        }
        if palette.isDark {
            return isHovered ? Color(hex: 0x32323A) : Color(hex: 0x26262B)
        } else {
            return isHovered ? Color(hex: 0xDFD9CE) : Color(hex: 0xE8E3DB)
        }
    }

    private func nodeStrokeColor(isCompleted: Bool, isCurrent: Bool, isHovered: Bool) -> Color {
        if isCompleted {
            return palette.isDark ? Color.white.opacity(0.55) : Color.black.opacity(0.10)
        }
        if isHovered {
            return palette.isDark ? Color.white.opacity(0.45) : Color.black.opacity(0.28)
        }
        if isCurrent {
            return palette.isDark ? palette.lightBloom.opacity(0.45) : palette.textPrimary.opacity(0.32)
        }
        return palette.hairlineStrong
    }

    /// Rounded-cap `5pt` horizontal bar connecting two adjacent circles.
    /// Fills 100% when both sides are completed, and 50% (left half active) when leading into the active step.
    private func connectorSegment(
        leftCompleted: Bool,
        rightCompleted: Bool,
        isLeadingIntoCurrent: Bool
    ) -> some View {
        let fillFraction: CGFloat
        if leftCompleted && rightCompleted {
            fillFraction = 1.0
        } else if leftCompleted && isLeadingIntoCurrent {
            fillFraction = 0.5
        } else if leftCompleted && !rightCompleted {
            fillFraction = 0.5
        } else {
            fillFraction = 0.0
        }

        let trackColor = palette.isDark ? Color(hex: 0x242429) : Color(hex: 0xE6E0D7)
        let activeColor = palette.isDark ? palette.lightCore : palette.textPrimary

        return GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(trackColor)
                    .frame(height: 5)

                if fillFraction > 0 {
                    Capsule(style: .continuous)
                        .fill(activeColor)
                        .frame(width: max(5, proxy.size.width * fillFraction), height: 5)
                        .shadow(
                            color: palette.isDark ? palette.lightBloom.opacity(0.42) : .clear,
                            radius: 3.5,
                            x: 0,
                            y: 0
                        )
                }
            }
            .frame(maxHeight: .infinity, alignment: .center)
        }
        .frame(minWidth: 28, maxWidth: .infinity)
        .frame(height: 14)
        .animation(TaskatyMetrics.springTactile, value: fillFraction)
    }

    // MARK: - Bottom Summary Row

    private var bottomSummaryRow: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(currentStepLabel)
                    .font(TaskatyTypography.taskTitleMedium)
                    .foregroundStyle(
                        (totalSteps > 0 && completedCount == totalSteps)
                            ? palette.textSecondary
                            : palette.textPrimary
                    )
                    .lineLimit(1)

                Text(currentStepSublabel)
                    .font(TaskatyTypography.caption)
                    .foregroundStyle(palette.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                withAnimation(TaskatyMetrics.springSnappy) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    Text(isExpanded
                         ? (l10n.isArabic ? "إخفاء الخطوات" : "Hide Steps")
                         : (l10n.isArabic ? "الخطوات" : "Steps"))
                        .font(TaskatyTypography.caption.weight(.medium))
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                }
                .foregroundStyle(palette.textSecondary)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background {
                    RoundedRectangle(cornerRadius: TaskatyMetrics.radiusPill, style: .continuous)
                        .fill(palette.interactive)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: TaskatyMetrics.radiusPill, style: .continuous)
                        .strokeBorder(palette.hairline, lineWidth: 0.75)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExpanded ? "Collapse step list" : "Expand step list")
        }
    }

    // MARK: - Expandable Inline Step Editor

    private var expandedStepList: some View {
        VStack(alignment: .leading, spacing: 2) {
            Rectangle()
                .fill(palette.hairline)
                .frame(height: 1)
                .padding(.bottom, 8)

            ForEach(Array(task.steps.enumerated()), id: \.element.id) { index, step in
                stepEditorRow(step: step, index: index)
            }

            // Inline "+ Add next step..." composer
            HStack(spacing: 10) {
                Image(systemName: "plus")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.textTertiary)
                    .frame(width: 24, height: 24)

                TextField(l10n.isArabic ? "أضف الخطوة التالية…" : "Add next step…", text: $newStepTitle)
                    .textFieldStyle(.plain)
                    .font(TaskatyTypography.stepTitle)
                    .foregroundStyle(palette.textPrimary)
                    .focused($isAddStepFocused)
                    .onSubmit {
                        submitNewStep()
                    }

                if !newStepTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        submitNewStep()
                    } label: {
                        KeycapBadge("↵")
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .background {
                RoundedRectangle(cornerRadius: TaskatyMetrics.radiusBadge, style: .continuous)
                    .fill(palette.panel.opacity(0.65))
            }
            .overlay {
                RoundedRectangle(cornerRadius: TaskatyMetrics.radiusBadge, style: .continuous)
                    .strokeBorder(
                        isAddStepFocused ? palette.hairlineStrong : palette.hairline,
                        lineWidth: 0.75
                    )
            }
            .padding(.top, 6)
        }
    }

    private func stepEditorRow(step: ProgressionStep, index: Int) -> some View {
        let isEditingThis = editingStepId == step.id
        let isRowHovered = hoveredStepId == step.id

        return HStack(spacing: 6) {
            CheckCircleControl(
                isChecked: step.isCompleted,
                size: 16,
                hitTargetSize: 28,
                accessibilityLabel: "Toggle step \(step.title)"
            ) {
                store.toggleProgressionStep(taskId: task.id, stepId: step.id)
            }

            if isEditingThis {
                TextField("Step title", text: $editingStepDraft)
                    .textFieldStyle(.plain)
                    .font(TaskatyTypography.stepTitle)
                    .foregroundStyle(palette.textPrimary)
                    .focused($isStepTitleFocused)
                    .onSubmit { commitStepEdit(stepId: step.id) }
                    .onExitCommand { editingStepId = nil }
                    .onChange(of: isStepTitleFocused) { _, focused in
                        if !focused && editingStepId == step.id {
                            commitStepEdit(stepId: step.id)
                        }
                    }
            } else {
                Text(step.title)
                    .font(TaskatyTypography.stepTitle)
                    .foregroundStyle(step.isCompleted ? palette.textCompleted : palette.textPrimary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        editingStepDraft = step.title
                        editingStepId = step.id
                        isStepTitleFocused = true
                    }
            }

            // Reorder & Delete Controls (subtle resting opacity for touch accessibility)
            HStack(spacing: 2) {
                if index > 0 {
                    smallIconButton(systemName: "chevron.up", label: "Move step up") {
                        withAnimation(TaskatyMetrics.springSnappy) {
                            store.reorderProgressionSteps(
                                taskId: task.id,
                                fromOffsets: IndexSet(integer: index),
                                toOffset: index - 1
                            )
                        }
                    }
                }
                if index < task.steps.count - 1 {
                    smallIconButton(systemName: "chevron.down", label: "Move step down") {
                        withAnimation(TaskatyMetrics.springSnappy) {
                            store.reorderProgressionSteps(
                                taskId: task.id,
                                fromOffsets: IndexSet(integer: index),
                                toOffset: index + 2
                            )
                        }
                    }
                }
                smallIconButton(systemName: "xmark", label: "Remove step", tint: palette.textTertiary) {
                    withAnimation(TaskatyMetrics.springSnappy) {
                        store.deleteProgressionStep(taskId: task.id, stepId: step.id)
                    }
                }
            }
            .opacity(isRowHovered ? 1.0 : 0.28)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
        .background {
            RoundedRectangle(cornerRadius: TaskatyMetrics.radiusBadge, style: .continuous)
                .fill(isRowHovered ? palette.interactive.opacity(0.45) : Color.clear)
        }
        .onHover { hovering in
            withAnimation(TaskatyMetrics.easeHover) {
                hoveredStepId = hovering ? step.id : (hoveredStepId == step.id ? nil : hoveredStepId)
            }
        }
    }

    private func smallIconButton(
        systemName: String,
        label: String,
        tint: Color? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint ?? palette.textSecondary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: - Actions

    private func submitNewStep() {
        let sanitized = TaskTextSanitizer.sanitizeTitle(newStepTitle)
        guard !sanitized.isEmpty else { return }
        withAnimation(TaskatyMetrics.springSnappy) {
            _ = store.addProgressionStep(taskId: task.id, title: sanitized)
        }
        newStepTitle = ""
        isAddStepFocused = true
    }

    private func commitStepEdit(stepId: UUID) {
        let sanitized = TaskTextSanitizer.sanitizeTitle(editingStepDraft)
        if !sanitized.isEmpty {
            store.updateProgressionStep(taskId: task.id, stepId: stepId, title: sanitized)
        }
        editingStepId = nil
        isStepTitleFocused = false
    }
}
