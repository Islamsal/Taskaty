import SwiftUI
import TaskatyCore

// MARK: - Standard Task Row

/// Clean single-line task row featuring `CheckCircleControl` on the left,
/// crisp title (double-click to rename inline), optional non-default period pill,
/// and Notion-style 6-dot `NotionGripButton` (`⋮⋮`) on the right edge.
public struct TaskRowView: View {
    @Environment(\.taskatyPalette) private var palette
    @Environment(\.taskatyLanguage) private var language

    public let task: TaskItem
    public let store: TaskStore

    private var l10n: TaskatyL10n { TaskatyL10n(language) }

    @ViewState private var isHovered = false
    @ViewState private var isPopoverPresented = false
    @ViewState private var isEditing = false
    @ViewState private var draftTitle = ""
    @FocusState private var isTitleFocused: Bool

    public init(task: TaskItem, store: TaskStore) {
        self.task = task
        self.store = store
    }

    public var body: some View {
        HStack(spacing: 8) {
            CheckCircleControl(
                isChecked: task.isCompleted,
                accessibilityLabel: "Mark \(task.title) as \(task.isCompleted ? "incomplete" : "completed")"
            ) {
                store.toggleTaskCompletion(taskId: task.id)
            }

            if isEditing {
                TextField("Task title", text: $draftTitle)
                    .textFieldStyle(.plain)
                    .font(TaskatyTypography.taskTitle)
                    .foregroundStyle(palette.textPrimary)
                    .focused($isTitleFocused)
                    .onSubmit { commitInlineRename() }
                    .onExitCommand { cancelInlineRename() }
                    .onChange(of: isTitleFocused) { _, focused in
                        if !focused && isEditing {
                            commitInlineRename()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(task.title)
                    .font(TaskatyTypography.taskTitle)
                    .foregroundStyle(task.isCompleted ? palette.textCompleted : palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        beginInlineRename()
                    }
            }

            // Show period pill ONLY when period differs from default `.thisDay`
            if task.period != .thisDay {
                periodPill
            }

            // Notion-style 6-dot customization grip (`⋮⋮`) — strictly hover-only
            NotionGripButton(
                isRowHovered: isHovered,
                isActive: isPopoverPresented,
                restingOpacity: 0.0,
                accessibilityLabel: "Customize \(task.title)"
            ) {
                isPopoverPresented.toggle()
            }
            .popover(isPresented: $isPopoverPresented, arrowEdge: language.isRTL ? .leading : .trailing) {
                TaskCustomizationPopover(
                    task: task,
                    store: store,
                    onRequestAddStep: nil,
                    onDismiss: { isPopoverPresented = false }
                )
                .taskatyPalette(palette)
                .taskatyLanguage(language)
            }
        }
        .padding(.leading, 4)
        .padding(.trailing, 4)
        .frame(minHeight: TaskatyMetrics.rowMinHeight)
        .background {
            RoundedRectangle(cornerRadius: TaskatyMetrics.radiusRow, style: .continuous)
                .fill(
                    (isHovered || isPopoverPresented || isEditing)
                        ? palette.interactive.opacity(palette.isDark ? 0.55 : 0.72)
                        : Color.clear
                )
        }
        .overlay {
            if isEditing {
                RoundedRectangle(cornerRadius: TaskatyMetrics.radiusRow, style: .continuous)
                    .strokeBorder(palette.hairlineStrong, lineWidth: 0.75)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(TaskatyMetrics.easeHover) {
                isHovered = hovering
            }
        }
        .contextMenu {
            Button(l10n.isArabic ? "تخصيص…" : "Customize…") {
                isPopoverPresented = true
            }
            Divider()
            Button(l10n.thisDay) {
                store.updateTaskPeriod(taskId: task.id, period: .thisDay)
            }
            Button(l10n.twentyFourHours) {
                store.updateTaskPeriod(taskId: task.id, period: .twentyFourHours)
            }
            Divider()
            Button(l10n.setToProgression) {
                store.convertToProgression(taskId: task.id)
            }
            Button(l10n.isArabic ? "إعادة التسمية" : "Rename") {
                beginInlineRename()
            }
            Divider()
            Button(l10n.isArabic ? "حذف" : "Delete", role: .destructive) {
                store.deleteTask(taskId: task.id)
            }
        }
        .animation(TaskatyMetrics.easeHover, value: task.isCompleted)
    }

    // MARK: - Subviews

    private var periodPill: some View {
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
                .fill(palette.keycapFill.opacity(palette.isDark ? 0.85 : 0.95))
        }
        .overlay {
            RoundedRectangle(cornerRadius: TaskatyMetrics.radiusKeycap, style: .continuous)
                .strokeBorder(palette.hairline, lineWidth: 0.75)
        }
        .fixedSize()
    }

    // MARK: - Inline Rename

    private func beginInlineRename() {
        draftTitle = task.title
        isEditing = true
        isTitleFocused = true
    }

    private func commitInlineRename() {
        let sanitized = TaskTextSanitizer.sanitizeTitle(draftTitle)
        if !sanitized.isEmpty {
            store.updateTaskTitle(taskId: task.id, title: sanitized)
        }
        isEditing = false
        isTitleFocused = false
    }

    private func cancelInlineRename() {
        isEditing = false
        isTitleFocused = false
    }
}
