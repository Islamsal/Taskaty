import SwiftUI
import TaskatyCore

// MARK: - Honest Minimalist Dashboard View

/// Native SwiftUI Dashboard faithfully reflecting Taskaty's honest data philosophy:
/// zero extra user input, zero guesswork, monochrome obsidian/ivory aesthetics (zero green).
public struct DashboardView: View {
    @Environment(\.taskatyPalette) private var palette
    @Environment(\.taskatyLanguage) private var language

    public let store: TaskStore
    private let initiallySettled: Bool

    @ViewState private var selectedTimeframe: DashboardTimeframe = .week
    @ViewState private var animatedRatio: Double
    @ViewState private var hoveredSegment: RingSegment?
    @ViewState private var hoveredCell: HeatmapCell?

    private static let monthFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM"
        return f
    }()

    private static let fullDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d, yyyy"
        return f
    }()

    private var l10n: TaskatyL10n { TaskatyL10n(language) }

    private enum RingSegment {
        case done
        case incomplete
    }

    public init(store: TaskStore, initiallySettled: Bool = false) {
        self.store = store
        self.initiallySettled = initiallySettled
        if initiallySettled {
            _animatedRatio = State(initialValue: store.dashboardSnapshot(for: .week).completionRatio)
        } else {
            _animatedRatio = State(initialValue: 0.0)
        }
    }

    private var snapshot: DashboardSnapshot {
        store.dashboardSnapshot(for: selectedTimeframe, now: store.lastSweepDate)
    }

    private var physicalLeftHeaderPadding: CGFloat {
        store.settings.sidebarPosition == .right ? 84 : 26
    }

    public var body: some View {
        let current = snapshot

        VStack(spacing: 0) {
            headerBar(snapshot: current)

            Rectangle()
                .fill(palette.hairline)
                .frame(height: 1)

            GeometryReader { geo in
                let isCompactWidth = geo.size.width < 660

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        // Top Row: Responsive — stacks cleanly below 660pt canvas so cards never crush at 780pt window width
                        if isCompactWidth {
                            VStack(spacing: 14) {
                                completionRatioCard(snapshot: current)
                                numericRecordsRow(snapshot: current)
                                recurringTasksCard(snapshot: current)
                            }
                        } else {
                            HStack(alignment: .top, spacing: 14) {
                                completionRatioCard(snapshot: current)
                                    .frame(width: 288)

                                VStack(spacing: 14) {
                                    numericRecordsRow(snapshot: current)
                                    recurringTasksCard(snapshot: current)
                                        .frame(maxHeight: .infinity, alignment: .top)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }

                        // Bottom: 52-Week Monochrome Consistency Heatmap
                        consistencyHeatmapCard(snapshot: current)
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 20)
                    .frame(maxWidth: 900, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }
        }
        .onAppear {
            if !initiallySettled {
                triggerRingAnimation(to: current.completionRatio)
            }
        }
        .onChange(of: selectedTimeframe) { _, newValue in
            let nextRatio = store.dashboardSnapshot(for: newValue, now: store.lastSweepDate).completionRatio
            if initiallySettled {
                animatedRatio = nextRatio
            } else {
                triggerRingAnimation(to: nextRatio)
            }
        }
        .onChange(of: current.completionRatio) { _, newRatio in
            withAnimation(.easeOut(duration: 0.45)) {
                animatedRatio = newRatio
            }
        }
    }

    // MARK: - Header Bar

    private func headerBar(snapshot: DashboardSnapshot) -> some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(l10n.dashboard)
                    .font(TaskatyTypography.editorialWindowTitle(serif: store.settings.editorialSerifEnabled))
                    .foregroundStyle(palette.textPrimary)

                Text(snapshot.dateRangeLabel)
                    .font(TaskatyTypography.caption)
                    .foregroundStyle(palette.textTertiary)
            }

            Spacer(minLength: 12)

            timeframeSegmentedControl
        }
        .padding(.leading, language.isRTL ? 24 : physicalLeftHeaderPadding)
        .padding(.trailing, language.isRTL ? physicalLeftHeaderPadding : 24)
        .frame(height: 60)
        .background(palette.canvas)
    }

    private var timeframeSegmentedControl: some View {
        HStack(spacing: 3) {
            ForEach(DashboardTimeframe.allCases) { tf in
                let isSelected = selectedTimeframe == tf
                let title: String = {
                    switch tf {
                    case .week: return l10n.thisWeek
                    case .month: return l10n.thisMonth
                    case .year: return l10n.thisYear
                    }
                }()
                Button {
                    withAnimation(TaskatyMetrics.springSnappy) {
                        selectedTimeframe = tf
                    }
                } label: {
                    Text(title)
                        .font(TaskatyTypography.caption.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? palette.textPrimary : palette.textSecondary)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .fixedSize(horizontal: true, vertical: false)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(palette.cardElevated)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(palette.hairlineStrong, lineWidth: 0.75)
                                    }
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background {
            RoundedRectangle(cornerRadius: TaskatyMetrics.radiusBadge, style: .continuous)
                .fill(palette.panel)
        }
        .overlay {
            RoundedRectangle(cornerRadius: TaskatyMetrics.radiusBadge, style: .continuous)
                .strokeBorder(palette.hairline, lineWidth: 0.75)
        }
    }

    // MARK: - Hero Animated Circle Graph Card

    private func completionRatioCard(snapshot: DashboardSnapshot) -> some View {
        let clampedAnimated = min(max(animatedRatio, 0.0), 1.0)
        let ringSize: CGFloat = 152
        let strokeWidth: CGFloat = 11.5
        let pctText = snapshot.totalCount > 0 ? "\(Int((snapshot.completionRatio * 100).rounded()))%" : "—"

        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text(l10n.completionRate)
                    .taskatySectionLabel(palette: palette)
                Spacer()
                Text(snapshot.periodDaysLabel)
                    .font(TaskatyTypography.micro)
                    .foregroundStyle(palette.textTertiary)
            }

            // Center animated circle graph
            ZStack {
                // Subtle outer reference hairline
                Circle()
                    .stroke(palette.hairline.opacity(0.65), lineWidth: 1)
                    .frame(width: ringSize + 18, height: ringSize + 18)

                // Recessed inactive track (represents Not completed)
                Circle()
                    .stroke(
                        hoveredSegment == .incomplete
                            ? palette.hairlineStrong.opacity(1.5)
                            : palette.ringTrack,
                        lineWidth: strokeWidth
                    )
                    .frame(width: ringSize, height: ringSize)

                // Soft luminous bloom behind Done arc (dark theme only)
                if palette.isDark && clampedAnimated > 0.005 {
                    Circle()
                        .trim(from: 0, to: clampedAnimated)
                        .stroke(
                            palette.ringBloom.opacity(hoveredSegment == .done ? 0.42 : 0.24),
                            style: StrokeStyle(lineWidth: strokeWidth + 6, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .frame(width: ringSize, height: ringSize)
                        .blur(radius: 5.5)
                }

                // Primary Done arc sweeping clockwise from 12 o'clock
                if clampedAnimated > 0.002 {
                    Circle()
                        .trim(from: 0, to: clampedAnimated)
                        .stroke(
                            palette.ringActive.opacity(hoveredSegment == .incomplete ? 0.48 : 1.0),
                            style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .frame(width: ringSize, height: ringSize)
                }

                // Center tabular readout
                VStack(spacing: 3) {
                    Text(pctText)
                        .font(.system(size: 36, weight: .semibold, design: .default).monospacedDigit())
                        .tracking(-0.8)
                        .foregroundStyle(palette.textPrimary)

                    if snapshot.totalCount > 0 {
                        Text("\(snapshot.completedCount) / \(snapshot.totalCount) tasks")
                            .font(TaskatyTypography.numericSmall)
                            .foregroundStyle(palette.textSecondary)

                        Text("completed")
                            .font(TaskatyTypography.micro)
                            .foregroundStyle(palette.textTertiary)
                    } else {
                        Text("No tasks yet")
                            .font(TaskatyTypography.caption)
                            .foregroundStyle(palette.textTertiary)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)

            // Interactive Done / Not completed pills
            HStack(spacing: 8) {
                segmentPill(
                    label: l10n.completed,
                    count: snapshot.completedCount,
                    isFilledDot: true,
                    segment: .done
                )
                segmentPill(
                    label: l10n.incomplete,
                    count: snapshot.incompleteCount,
                    isFilledDot: false,
                    segment: .incomplete
                )
            }

            // Honest source caption
            HStack {
                Text("\(snapshot.thisDayCompleted) This Day · \(snapshot.twentyFourHourRescues) 24h")
                    .font(TaskatyTypography.micro)
                    .foregroundStyle(palette.textTertiary)
                Spacer()
                Text("Observed counts")
                    .font(TaskatyTypography.micro)
                    .foregroundStyle(palette.textMuted)
            }
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
        .smokedGlassSurface(cornerRadius: TaskatyMetrics.radiusCard, elevated: false)
    }

    private func segmentPill(
        label: String,
        count: Int,
        isFilledDot: Bool,
        segment: RingSegment
    ) -> some View {
        let isHovered = hoveredSegment == segment

        return HStack(spacing: 6) {
            Circle()
                .fill(isFilledDot ? palette.ringActive : Color.clear)
                .overlay {
                    if !isFilledDot {
                        Circle().strokeBorder(palette.textTertiary, lineWidth: 1.2)
                    }
                }
                .frame(width: 7, height: 7)

            Text(label)
                .font(TaskatyTypography.micro)
                .foregroundStyle(isHovered ? palette.textPrimary : palette.textSecondary)
                .lineLimit(1)

            Spacer(minLength: 2)

            Text("\(count)")
                .font(TaskatyTypography.numericSmall)
                .foregroundStyle(palette.textPrimary)
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .frame(maxWidth: .infinity)
        .background {
            RoundedRectangle(cornerRadius: TaskatyMetrics.radiusBadge, style: .continuous)
                .fill(isHovered ? palette.interactiveHover : palette.interactive.opacity(0.65))
        }
        .overlay {
            RoundedRectangle(cornerRadius: TaskatyMetrics.radiusBadge, style: .continuous)
                .strokeBorder(isHovered ? palette.hairlineStrong : palette.hairline, lineWidth: 0.75)
        }
        .onHover { hovering in
            withAnimation(TaskatyMetrics.easeHover) {
                hoveredSegment = hovering ? segment : (hoveredSegment == segment ? nil : hoveredSegment)
            }
        }
    }

    // MARK: - 3 Pure Numeric Record Cards

    private func numericRecordsRow(snapshot: DashboardSnapshot) -> some View {
        HStack(spacing: 12) {
            numericRecordCard(
                label: l10n.tasksCompleted,
                value: "\(snapshot.completedCount)",
                sublabel: l10n.isArabic ? "من \(snapshot.totalCount) مهام" : "of \(snapshot.totalCount) planned"
            )
            numericRecordCard(
                label: l10n.progressions,
                value: "\(snapshot.progressionsFinished)",
                sublabel: l10n.isArabic ? "\(snapshot.progressionStepsChecked) خطوة مكتملة" : "\(snapshot.progressionStepsChecked) steps checked"
            )
            numericRecordCard(
                label: l10n.rescues24h,
                value: "\(snapshot.twentyFourHourRescues)",
                sublabel: l10n.isArabic ? "بعد منتصف الليل" : "saved past 12am"
            )
        }
    }

    private func numericRecordCard(label: String, value: String, sublabel: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .font(TaskatyTypography.caption)
                .foregroundStyle(palette.textSecondary)
                .lineLimit(1)

            Text(value)
                .font(.system(size: 26, weight: .semibold, design: .default).monospacedDigit())
                .tracking(-0.5)
                .foregroundStyle(palette.textPrimary)

            Text(sublabel)
                .font(TaskatyTypography.micro)
                .foregroundStyle(palette.textTertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .smokedGlassSurface(cornerRadius: TaskatyMetrics.radiusPanel, elevated: false)
    }

    // MARK: - Recurring Tasks Card (Zero Manual Setup)

    private func recurringTasksCard(snapshot: DashboardSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(l10n.recurringTasks)
                    .taskatySectionLabel(palette: palette)
                Spacer()
                Text("Matched by title · zero setup")
                    .font(TaskatyTypography.micro)
                    .foregroundStyle(palette.textTertiary)
            }

            if snapshot.recurringTasks.isEmpty {
                VStack(spacing: 4) {
                    Text(l10n.noRecurringYet)
                        .font(TaskatyTypography.caption)
                        .foregroundStyle(palette.textTertiary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .padding(.vertical, 24)
            } else {
                VStack(spacing: 12) {
                    ForEach(snapshot.recurringTasks) { item in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(item.title)
                                    .font(TaskatyTypography.stepTitle.weight(.medium))
                                    .foregroundStyle(palette.textPrimary)
                                    .lineLimit(1)

                                Spacer(minLength: 8)

                                Text("\(item.completedDays) / \(item.plannedDays) days")
                                    .font(TaskatyTypography.numericSmall)
                                    .foregroundStyle(palette.textSecondary)
                            }

                            GeometryReader { proxy in
                                ZStack(alignment: .leading) {
                                    Capsule(style: .continuous)
                                        .fill(palette.ringTrack)
                                        .frame(height: 3.5)

                                    if item.ratio > 0 {
                                        Capsule(style: .continuous)
                                            .fill(palette.ringActive)
                                            .frame(
                                                width: max(4, proxy.size.width * CGFloat(min(max(item.ratio, 0), 1))),
                                                height: 3.5
                                            )
                                    }
                                }
                            }
                            .frame(height: 4)
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .smokedGlassSurface(cornerRadius: TaskatyMetrics.radiusCard, elevated: false)
    }

    // MARK: - 52-Week Monochrome Consistency Heatmap

    private func consistencyHeatmapCard(snapshot: DashboardSnapshot) -> some View {
        let cells = snapshot.heatmapCells
        let weeks: [[HeatmapCell]] = stride(from: 0, to: cells.count, by: 7).map { idx in
            Array(cells[idx..<min(idx + 7, cells.count)])
        }

        return VStack(alignment: .leading, spacing: 12) {
            // Header + Inline Streak Records
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(l10n.consistency)
                        .taskatySectionLabel(palette: palette)
                    Text("52-week archive")
                        .font(TaskatyTypography.micro)
                        .foregroundStyle(palette.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                HStack(spacing: 10) {
                    inlineStreakStat(label: l10n.currentStreak, value: "\(snapshot.currentStreak)d")
                    Rectangle().fill(palette.hairline).frame(width: 1, height: 11)
                    inlineStreakStat(label: l10n.longestStreak, value: "\(snapshot.longestStreak)d")
                    Rectangle().fill(palette.hairline).frame(width: 1, height: 11)
                    inlineStreakStat(label: l10n.activeDays, value: "\(snapshot.activeDaysInPeriod) / \(snapshot.totalDaysInPeriod)")
                }
            }

            // Month Labels + Grid (kept strictly chronological LTR even in Arabic RTL)
            VStack(alignment: .leading, spacing: 4) {
                // Month Labels aligned above week columns
                HStack(spacing: 0) {
                    Color.clear.frame(width: 18, height: 12)
                    GeometryReader { proxy in
                        let colCount = max(weeks.count, 1)
                        let step = proxy.size.width / CGFloat(colCount)
                        let cal = Calendar.current

                        ZStack(alignment: .leading) {
                            ForEach(Array(weeks.enumerated()), id: \.offset) { colIdx, weekCells in
                                if let firstDate = weekCells.first?.date {
                                    let thisMonth = cal.component(.month, from: firstDate)
                                    let prevMonth = colIdx > 0
                                        ? weeks[colIdx - 1].first.map { cal.component(.month, from: $0.date) }
                                        : nil
                                    let nextSoonChangesMonth: Bool = {
                                        guard colIdx == 0 else { return false }
                                        for offset in 1...min(2, max(0, weeks.count - 1)) {
                                            if let nextDate = weeks[offset].first?.date,
                                               cal.component(.month, from: nextDate) != thisMonth {
                                                return true
                                            }
                                        }
                                        return false
                                    }()
                                    let shouldShow = (colIdx == 0 && !nextSoonChangesMonth)
                                        || (colIdx > 0 && prevMonth != thisMonth && colIdx < weeks.count - 1)
                                    if shouldShow {
                                        Text(Self.monthFormatter.string(from: firstDate))
                                            .font(.system(size: 9.5, weight: .medium))
                                            .foregroundStyle(palette.textTertiary)
                                            .position(x: CGFloat(colIdx) * step + 10, y: 6)
                                    }
                                }
                            }
                        }
                    }
                    .frame(height: 12)
                }

                // 52 × 7 Monochrome Matrix
                HStack(alignment: .top, spacing: 6) {
                    // Weekday guide column (M / W / F)
                    VStack(spacing: 0) {
                        weekdayLabel("")
                        weekdayLabel("M")
                        weekdayLabel("")
                        weekdayLabel("W")
                        weekdayLabel("")
                        weekdayLabel("F")
                        weekdayLabel("")
                    }
                    .frame(width: 12)

                    HStack(spacing: 3) {
                        ForEach(Array(weeks.enumerated()), id: \.offset) { _, weekCells in
                            VStack(spacing: 3) {
                                ForEach(weekCells) { cell in
                                    heatmapSquare(cell)
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .environment(\.layoutDirection, .leftToRight)

            // Footer: Live Hovered Readout + Monochrome Legend
            HStack(alignment: .center, spacing: 10) {
                Text(heatmapFooterText)
                    .font(TaskatyTypography.micro)
                    .foregroundStyle(hoveredCell != nil ? palette.textPrimary : palette.textTertiary)
                    .lineLimit(1)

                Spacer()

                HStack(spacing: 4) {
                    Text("0%")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(palette.textTertiary)

                    ForEach(0...4, id: \.self) { level in
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(heatmapFillColor(level: level))
                            .overlay {
                                if level == 0 {
                                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                        .strokeBorder(palette.hairline, lineWidth: 0.5)
                                }
                            }
                            .frame(width: 9, height: 9)
                    }

                    Text("100%")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(palette.textTertiary)
                }
            }
        }
        .padding(16)
        .smokedGlassSurface(cornerRadius: TaskatyMetrics.radiusCard, elevated: false)
    }

    private func inlineStreakStat(label: String, value: String) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(TaskatyTypography.micro)
                .foregroundStyle(palette.textTertiary)
            Text(value)
                .font(TaskatyTypography.numericSmall.weight(.semibold))
                .foregroundStyle(palette.textPrimary)
        }
        .fixedSize()
    }

    private func weekdayLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .medium))
            .foregroundStyle(palette.textTertiary)
            .frame(height: 11, alignment: .center)
            .padding(.bottom, 3)
    }

    private func heatmapSquare(_ cell: HeatmapCell) -> some View {
        let isHovered = hoveredCell?.id == cell.id
        let baseOpacity: Double = cell.isInSelectedPeriod ? 1.0 : 0.34

        return RoundedRectangle(cornerRadius: 2.5, style: .continuous)
            .fill(heatmapFillColor(level: cell.intensityLevel))
            .overlay {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .strokeBorder(
                        isHovered
                            ? palette.textPrimary
                            : (cell.isToday
                               ? palette.lightCore.opacity(palette.isDark ? 0.85 : 0.70)
                               : (cell.intensityLevel == 0 ? palette.hairline : Color.clear)),
                        lineWidth: isHovered || cell.isToday ? 1.1 : 0.5
                    )
            }
            .shadow(
                color: palette.isDark && cell.intensityLevel == 4 && cell.isInSelectedPeriod
                    ? palette.lightBloom.opacity(0.35)
                    : .clear,
                radius: 3.5
            )
            .opacity(isHovered ? 1.0 : baseOpacity)
            .frame(maxWidth: .infinity)
            .aspectRatio(1, contentMode: .fit)
            .frame(minHeight: 8, maxHeight: 11)
            .contentShape(Rectangle())
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.10)) {
                    hoveredCell = hovering ? cell : (hoveredCell?.id == cell.id ? nil : hoveredCell)
                }
            }
    }

    private func heatmapFillColor(level: Int) -> Color {
        if palette.isDark {
            switch level {
            case 0: return palette.lightCore.opacity(0.042)
            case 1: return palette.lightCore.opacity(0.18)
            case 2: return palette.lightCore.opacity(0.40)
            case 3: return palette.lightCore.opacity(0.68)
            default: return palette.lightCore
            }
        } else {
            switch level {
            case 0: return Color(hex: 0x1B1A17).opacity(0.055)
            case 1: return Color(hex: 0x1B1A17).opacity(0.20)
            case 2: return Color(hex: 0x1B1A17).opacity(0.44)
            case 3: return Color(hex: 0x1B1A17).opacity(0.72)
            default: return Color(hex: 0x1B1A17)
            }
        }
    }

    private var heatmapFooterText: String {
        guard let cell = hoveredCell else {
            return l10n.isArabic
                ? "مظللة حسب نسبة الإنجاز اليومية — مرر على أي يوم لعرض الأرقام."
                : "Shaded strictly by daily completion ratio — hover any day to inspect exact counts."
        }
        let dateStr = Self.fullDateFormatter.string(from: cell.date)
        if cell.totalCount == 0 {
            return l10n.isArabic
                ? "\(dateStr) · لا توجد مهام مسجلة"
                : "\(dateStr) · No tasks recorded"
        }
        let pct = Int((cell.ratio * 100).rounded())
        return l10n.isArabic
            ? "\(dateStr) · اكتمل \(cell.completedCount) من \(cell.totalCount) (\(pct)%)"
            : "\(dateStr) · \(cell.completedCount) of \(cell.totalCount) completed (\(pct)%)"
    }

    // MARK: - Entrance Animation

    private func triggerRingAnimation(to target: Double) {
        let clampedTarget = target.isFinite ? min(max(target, 0.0), 1.0) : 0.0
        animatedRatio = 0.0
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
            withAnimation(.spring(response: 0.72, dampingFraction: 0.86)) {
                animatedRatio = clampedTarget
            }
        }
    }
}
