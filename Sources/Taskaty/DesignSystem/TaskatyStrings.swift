import SwiftUI
import TaskatyCore

// MARK: - Language Environment Key

private struct TaskatyLanguageKey: EnvironmentKey {
    static let defaultValue: AppLanguage = .english
}

public extension EnvironmentValues {
    var taskatyLanguage: AppLanguage {
        get { self[TaskatyLanguageKey.self] }
        set { self[TaskatyLanguageKey.self] = newValue }
    }
}

public extension View {
    /// Applies Taskaty's active language and corresponding layout direction (LTR for English, RTL for Arabic).
    func taskatyLanguage(_ language: AppLanguage) -> some View {
        self
            .environment(\.taskatyLanguage, language)
            .environment(\.layoutDirection, language.isRTL ? .rightToLeft : .leftToRight)
    }
}

// MARK: - Pure-Swift English & Arabic Localization Dictionary

/// Lightweight, zero-dependency localization helper supporting English (default) and Arabic (`العربية`).
public struct TaskatyL10n: Sendable {
    public let language: AppLanguage

    public var isArabic: Bool { language == .arabic }

    public init(_ language: AppLanguage) {
        self.language = language
    }

    private func t(_ en: String, _ ar: String) -> String {
        isArabic ? ar : en
    }

    // MARK: - Sidebar
    public var mainMenu: String { t("Main Menu", "القائمة الرئيسية") }
    public var newTask: String { t("New task", "مهمة جديدة") }
    public var dashboard: String { t("Dashboard", "لوحة المتابعة") }
    public var connections: String { t("Connections", "التكاملات") }
    public var settings: String { t("Settings", "الإعدادات") }
    public var profile: String { t("Profile", "الملف الشخصي") }

    // MARK: - Today Tasks
    public var tasksForToday: String { t("Tasks for Today", "مهام اليوم") }
    public var allClearToday: String { t("All clear for today", "لا توجد مهام اليوم") }
    public var emptySubtitle: String {
        t("Your day is clear — start with what matters most.", "يومك هادئ — ابدأ بما يهمك أكثر.")
    }
    public var addTaskPlaceholder: String { t("Add a task for today…", "أضف مهمة لليوم…") }
    public var returnKey: String { t("Return", "إدخال") }
    public var pressTabToAccept: String { t("Tab", "Tab") }
    public func greeting(hour: Int, name: String) -> String {
        if isArabic {
            let prefix = hour < 12 ? "صباح الخير" : "مساء الخير"
            return "\(prefix)، \(name)"
        } else {
            let prefix: String
            if hour < 12 { prefix = "Good morning" }
            else if hour < 17 { prefix = "Good afternoon" }
            else { prefix = "Good evening" }
            return "\(prefix), \(name)"
        }
    }
    public func timeUntilMidnightHelp(_ formatted: String) -> String {
        t("\(formatted) until 12:00 AM reset", "متبقي \(formatted) حتى منتصف الليل")
    }
    public var starterPriorityTitle: String { t("Top priority", "أولوية اليوم") }
    public var starterPrioritySub: String { t("Starts right away · Resets 12 AM", "تبدأ فوراً · تتجدد منتصف الليل") }
    public var starterProgressionTitle: String { t("Multi-step goal", "هدف بخطوات") }
    public var starterProgressionSub: String { t("Track milestones step by step", "تابع المراحل خطوة بخطوة") }
    public var starter24hTitle: String { t("Keep for 24h", "إبقاء لـ 24 ساعة") }
    public var starter24hSub: String { t("Survives tonight’s midnight reset", "تستمر بعد منتصف الليل") }
    public var progressionBadge: String { t("Progression", "متتابعة") }
    public var hours24Badge: String { t("24h", "٢٤ س") }
    public var thisDay: String { t("This Day", "هذا اليوم") }
    public var twentyFourHours: String { t("24 Hours", "24 ساعة") }
    public var customHours: String { t("Custom", "مخصص") }
    public var done: String { t("Done", "مكتمل") }
    public var steps: String { t("Steps", "الخطوات") }
    public func stepsCount(_ done: Int, _ total: Int) -> String {
        t("\(done) / \(total) steps", "\(done) / \(total) خطوات")
    }
    public var addStepPlaceholder: String { t("Add a step…", "أضف خطوة…") }
    public var archived: String { t("Archived", "المؤرشفة") }
    public var restore: String { t("Restore", "استعادة") }
    public var delete: String { t("Delete", "حذف") }
    public var rename: String { t("Rename", "إعادة تسمية") }
    public var period: String { t("Period", "المدة") }
    public var setToProgression: String { t("Set to Progression", "تحويل إلى متتابعة") }
    public var convertToSingleTask: String { t("Convert to Single Task", "تحويل إلى مهمة واحدة") }
    public var hoursLabel: String { t("Hours", "ساعات") }
    public var apply: String { t("Apply", "تطبيق") }
    public var cancel: String { t("Cancel", "إلغاء") }
    public var save: String { t("Save", "حفظ") }

    // MARK: - Pre-Midnight Banner
    public var preMidnightTitle: String { t("Close to midnight", "قريب من منتصف الليل") }
    public func preMidnightBody(_ taskTitle: String) -> String {
        t(
            "“\(taskTitle)” resets at 12:00 AM. Keep it active for 24 hours instead?",
            "ستتجدد مهمة \"\(taskTitle)\" عند منتصف الليل. هل تفضل إبقاءها لمدة 24 ساعة؟"
        )
    }
    public var switchTo24h: String { t("Switch to 24h", "تحويل إلى 24 ساعة") }
    public var keepThisDay: String { t("Keep This Day", "إبقاء لهذا اليوم") }

    // MARK: - Morning Rollover Grace Pill
    public func unfinishedFromYesterday(_ count: Int) -> String {
        if isArabic {
            if count == 1 { return "مهمة غير مكتملة من الأمس" }
            if count == 2 { return "مهمتان غير مكتملتين من الأمس" }
            if count >= 3 && count <= 10 { return "\(count) مهام غير مكتملة من الأمس" }
            return "\(count) مهمة غير مكتملة من الأمس"
        } else {
            return count == 1 ? "1 unfinished from yesterday" : "\(count) unfinished from yesterday"
        }
    }
    public var rolloverSubtitle: String {
        t("Held gently past midnight — carry forward or dismiss.", "محفوظة بهدوء بعد منتصف الليل — انقلها لليوم أو أرشفها.")
    }
    public var carryIntoToday: String { t("Carry into Today", "نقل إلى اليوم") }
    public var dismissRollover: String { t("Archive", "أرشفة") }

    // MARK: - All-Clear Halo Caption
    public var allClearQuietBanner: String { t("All clear for today", "أنجزت مهام اليوم بالكامل") }

    // MARK: - Dynamic Island Focus Timer
    public var focusSection: String { t("Focus", "التركيز") }
    public var focusInIsland25m: String { t("Focus in Dynamic Island (25m)", "التركيز في الجزيرة التفاعلية (25 د)") }
    public var switchFocusToThisTask: String { t("Switch Focus to This Task (25m)", "نقل التركيز لهذه المهمة (25 د)") }
    public var pauseFocus: String { t("Pause Focus", "إيقاف مؤقت للتركيز") }
    public var resumeFocus: String { t("Resume Focus", "استئناف التركيز") }
    public var stopFocus: String { t("Stop Focus", "إنهاء التركيز") }
    public var resetFocus: String { t("Reset", "إعادة ضبط") }
    public var focusPulseLabel: String { t("Focus Pulse", "نبض التركيز") }
    public var focusingNow: String { t("Focusing", "قيد التركيز") }
    public var allStepsCompleted: String { t("All steps completed", "اكتملت جميع الخطوات") }
    public var nextStepPrefix: String { t("Next:", "التالي:") }

    // MARK: - Top-Center Avatar & Add by iCode
    public var addByICode: String { t("Add by iCode", "إضافة عبر iCode") }
    public var addByICodeSubtitle: String {
        t(
            "Enter someone’s unique Taskaty iCode to send a quiet invitation. Performance sharing is optional and chosen per invite.",
            "أدخل رمز iCode الخاص بشخص ما لإرسال دعوة هادئة. مشاركة الأداء اختيارية لكل دعوة."
        )
    }
    public var iCodePlaceholder: String { "TSK-8P4R-19" }
    public var send: String { t("Send", "إرسال") }
    public var iCodeEmptyError: String {
        t("Enter a valid iCode (for example: TSK-8P4R-19).", "أدخل رمز iCode صحيح (مثال: TSK-8P4R-19).")
    }
    public var invalidICodeError: String {
        t("Enter a valid iCode (format: TSK-XXXX-XX).", "أدخل رمز iCode صحيح (الصيغة: TSK-XXXX-XX).")
    }
    public var selfInviteError: String {
        t("You can’t invite your own iCode.", "لا يمكنك دعوة رمز iCode الخاص بك.")
    }
    public func iCodeQueuedPreview(_ code: String) -> String {
        t("Preview: Invitation ready for \(code).", "معاينة: الدعوة جاهزة للرمز \(code).")
    }
    public var yourUniqueICode: String { t("Your unique iCode", "رمز iCode الخاص بك") }
    public var iCodeNote: String {
        t("Generated locally on first launch. Share it when friend invites launch.", "يُنشأ محلياً عند أول تشغيل لمشاركته عند إطلاق الدعوات.")
    }
    public var copy: String { t("Copy", "نسخ") }
    public var copied: String { t("Copied", "تم النسخ") }

    // MARK: - Hollow-to-Color Connect Popover
    public var connectTitle: String { t("Connect", "اتصال") }
    public var connectCloudflareButton: String { t("Connect Cloudflare", "ربط Cloudflare") }
    public var cloudflareFreeAutoNote: String {
        t("Free · Automatic setup · Access auto-revoked", "مجاني · إعداد تلقائي · يُلغى التفويض فورًا")
    }
    public var cloudflareConnectedStatus: String { t("Cloudflare · Connected", "Cloudflare · متصل") }
    public var cloudflareZeroStandingNote: String {
        t("Private hub active · No standing account access", "مركزك الخاص نشط · بلا صلاحيات دائمة للحساب")
    }
    public var disconnectShort: String { t("Disconnect", "فصل") }
    public var stepAuthorizing: String { t("Sign in", "تسجيل الدخول") }
    public var stepSettingUp: String { t("Setting up", "جاري الإعداد") }
    public var stepRevokingAccess: String { t("Locking access", "تأمين الصلاحية") }
    public var stepConnectedFree: String { t("Connected · $0", "متصل · $0") }
    public var cloudflareLabel: String { t("Cloudflare", "Cloudflare") }
    public var cloudflareTag: String { t("Free · 1-Click", "مجاني · نقرة واحدة") }
    public var friendHubLabel: String { t("Friend’s Hub", "مركز صديق") }
    public var friendHubTag: String { t("No account", "بدون حساب") }
    public var privateKeyLabel: String { t("Private Key", "مفتاح خاص") }
    public var privateKeyTag: String { t("End-to-end", "تشفير طرفي") }
    public var stepSignIn: String { t("Sign in", "تسجيل") }
    public var stepCreatingHub: String { t("Creating hub", "إنشاء المركز") }
    public var stepReadyFree: String { t("Ready · $0", "جاهز · 0$") }
    public var addShort: String { t("Add", "إضافة") }
    public var yourUCodeShort: String { t("Your uCode", "رمز uCode") }
    public var rotateCode: String { t("Rotate", "تدوير") }
    public var duplicateFriendError: String { t("Already in your circle.", "موجود بالفعل في دائرتك.") }
    public var circleFullError: String { t("Circle limit reached.", "تم بلوغ الحد الأقصى للدائرة.") }
    public func friendAddedNotice(_ name: String) -> String {
        t("Added \(name)", "تمت إضافة \(name)")
    }

    // MARK: - Balanced Wings Friend Popover (Private 1:1 Reactions)
    public var activeToday: String { t("Active today", "نشط اليوم") }
    public var todayWord: String { t("Today", "اليوم") }
    public var shareSnapshot: String { t("Share Snapshot", "مشاركة لقطة اليوم") }
    public var snapshotSent: String { t("Snapshot sent", "تم إرسال اللقطة") }
    public var nudgeWhatsOnToday: String { t("What’s on today?", "ما جدولك اليوم؟") }
    public var nudgeRootingForYou: String { t("Rooting for you", "بالتوفيق اليوم") }
    public var nudgeQuickCheckIn: String { t("Quick check-in", "اطمئنان سريع") }
    public var nudgeSent: String { t("Sent", "أُرسل") }
    public var privateReactionHint: String { t("Private 1:1 reaction", "تفاعل خاص بينكما فقط") }
    public func friendReactedLabel(_ name: String, _ emoji: String) -> String {
        t("\(name) reacted \(emoji)", "تفاعل \(name) بـ \(emoji)")
    }
    public var removeFriend: String { t("Remove", "إزالة") }
    public var dailyAutoShort: String { t("Daily", "يومي") }
    public var weeklyShort: String { t("Weekly", "أسبوعي") }
    public var monthlyShort: String { t("Monthly", "شهري") }
    public var offShort: String { t("Off", "إيقاف") }

    // MARK: - Red-Dot Hover Profile Invitations
    public var pendingInviteSubtitle: String { t("wants to connect", "دعوة تواصل") }
    public var acceptInvite: String { t("Accept", "قبول") }
    public var declineInvite: String { t("Decline", "رفض") }
    public func pendingInviteCounter(_ current: Int, of total: Int) -> String {
        t("\(current) / \(total)", "\(current) / \(total)")
    }
    public func inviteCadenceTag(_ cadenceLabel: String) -> String {
        if isArabic {
            switch cadenceLabel {
            case "يومي": return "مشاركة يومية"
            case "أسبوعي": return "مشاركة أسبوعية"
            case "شهري": return "مشاركة شهرية"
            default: return "مشاركة \(cadenceLabel)"
            }
        } else {
            return "Shares \(cadenceLabel.lowercased())"
        }
    }
    public var profilePhotoReadyHint: String {
        t("Profile photo shared privately", "تُشارك صورتك بشكل خاص")
    }
    public func inviteAcceptedNotice(_ name: String) -> String {
        t("\(name) joined your circle", "انضم \(name) إلى دائرتك")
    }
    public func pendingInvitesAccessibility(_ count: Int) -> String {
        if isArabic {
            return count == 1 ? "دعوة واحدة معلّقة" : "\(count) دعوات معلّقة"
        } else {
            return count == 1 ? "1 pending invitation" : "\(count) pending invitations"
        }
    }

    // MARK: - Wing-Integrated Pending Friend & D1 Avatar Sync
    public var pendingFriendBadge: String { t("Pending", "معلّقة") }
    public func pendingFriendWhisper(_ name: String, cadence: String) -> String {
        t("\(name) · Pending · \(cadence)", "\(name) · معلّقة · \(cadence)")
    }
    public var d1AvatarSynced: String { t("Synced to D1", "مُزامنة مع D1") }
    public var d1AvatarSyncing: String { t("Syncing to D1…", "جاري المزامنة…") }
    public var d1AvatarLocalOnly: String { t("Ready for D1", "جاهزة لـ D1") }
    public var d1AvatarSyncFailed: String { t("Sync paused", "توقّفت المزامنة") }
    public var hubHostPlaceholder: String { t("your-hub.workers.dev", "your-hub.workers.dev") }
    public var syncNowShort: String { t("Sync", "مزامنة") }

    // MARK: - Profile Details
    public var yourName: String { t("Your name", "اسمك") }
    public var personalDetailsSubtitle: String {
        t("Personal details only · App settings live in the menu.", "بياناتك الشخصية فقط · إعدادات التطبيق في القائمة.")
    }
    public func completedTodaySummary(_ completed: Int, _ total: Int) -> String {
        t("\(completed) of \(total) completed today", "أنجزت \(completed) من \(total) اليوم")
    }
    public var storedLocally: String { t("Stored locally on this Mac", "محفوظ محلياً على هذا الجهاز") }
    public var uploadPhoto: String { t("Upload Photo", "رفع صورة") }
    public var changePhoto: String { t("Change Photo", "تغيير الصورة") }
    public var adjustFocus: String { t("Adjust Focus", "ضبط التركيز") }
    public var remove: String { t("Remove", "إزالة") }
    public var openAppSettings: String { t("Open App Settings", "فتح إعدادات التطبيق") }
    public var viewFullPhotoHelp: String { t("Click to view full original photo", "انقر لعرض الصورة الأصلية كاملة") }
    public var uploadPhotoHelp: String { t("Click to upload a profile photo", "انقر لرفع صورة شخصية") }

    // MARK: - Settings
    public var dynamicIslandSection: String { t("Dynamic Island", "الجزيرة التفاعلية") }
    public var autoPopupInterval: String { t("Auto-Popup Interval", "فترة الظهور التلقائي") }
    public var autoPopupSubtitle: String {
        t("Briefly surface your active task from the MacBook notch.", "إظهار مهامك لفترة وجيزة أسفل الكاميرا.")
    }
    public var previewNow: String { t("Preview Now", "معاينة الآن") }
    public var hoverIslandTitle: String { t("Hover Dynamic Island to Expand", "التوسيع عند التمرير") }
    public var hoverIslandSubtitle: String {
        t("Move your cursor over the notch to reveal today’s tasks and progression.", "مرّر المؤشر فوق الكاميرا لعرض مهام اليوم والتقدم.")
    }
    public var appearanceLayoutSection: String { t("Appearance & Layout", "المظهر والتخطيط") }
    public var languageTitle: String { t("Language", "اللغة") }
    public var languageSubtitle: String {
        t("Choose English (default) or Arabic with right-to-left layout.", "اختر الإنجليزية (الافتراضية) أو العربية باتجاه من اليمين لليسار.")
    }
    public var themeTitle: String { t("Theme", "السمة") }
    public var themeSubtitle: String {
        t("Obsidian dark by default, or calm warm ivory light.", "داكن افتراضياً، أو عاجي دافئ فاتح.")
    }
    public var accentLightTitle: String { t("Accent Light", "لون الإضاءة") }
    public var accentLightSubtitle: String {
        t("Directional backlight color behind controls and edges.", "لون الإضاءة الموجّهة خلف العناصر والحواف.")
    }
    public var editorialSerifTitle: String { t("Editorial Serif", "الخط التحريري") }
    public var editorialSerifSubtitle: String {
        t("Refined serif titles paired with crisp SF Pro task rows.", "عناوين تحريرية أنيقة مع صفوف مهام واضحة.")
    }
    public var navSideTitle: String { t("Navigation Bar Side", "جهة القائمة الجانبية") }
    public var navSideSubtitle: String {
        t("Dock the main menu on the left (default) or right edge.", "تثبيت القائمة الرئيسية في اليسار (افتراضياً) أو اليمين.")
    }
    public var scheduleSystemSection: String { t("Schedule & System", "الجدولة والنظام") }
    public var preMidnightAlertTitle: String { t("Pre-Midnight 3-Hour Alert", "تنبيه 3 ساعات قبل منتصف الليل") }
    public var preMidnightAlertSubtitle: String {
        t("Ask to switch new “This Day” tasks to 24h when added within 3 hours of 12:00 AM.", "يسأل إن كنت تفضل تحويل المهام الجديدة إلى 24 ساعة قبل منتصف الليل.")
    }
    public var launchAtLoginTitle: String { t("Launch at Login", "التشغيل عند تسجيل الدخول") }
    public var launchAtLoginBundled: String {
        t("Start Taskaty quietly in the menu bar when you sign in.", "تشغيل Taskaty بهدوء في الشريط العلوي عند بدء التشغيل.")
    }
    public var launchAtLoginUnbundled: String {
        t("Available when running from the packaged Taskaty.app bundle.", "متاح عند التشغيل من حزمة التطبيق Taskaty.app.")
    }
    public var appIconTitle: String { t("App Icon", "أيقونة التطبيق") }
    public var appIconSubtitle: String {
        t("Choose a sculpted icon and lighting theme for Dock & Finder.", "اختر تصميماً وإضاءة للأيقونة في Dock و Finder.")
    }

    // Enum helpers
    public func themeName(_ mode: ThemeMode) -> String {
        switch (mode, language) {
        case (.dark, .english): return "Dark"
        case (.light, .english): return "Light"
        case (.dark, .arabic): return "داكن"
        case (.light, .arabic): return "فاتح"
        }
    }

    public func sideName(_ side: SidebarPosition) -> String {
        switch (side, language) {
        case (.left, .english): return "Left"
        case (.right, .english): return "Right"
        case (.left, .arabic): return "يسار"
        case (.right, .arabic): return "يمين"
        }
    }

    // MARK: - Connections (UI Chrome Only — Connector Items Untouched)
    public var localFirst: String { t("Local-first", "محلي أولاً") }
    public var comingSoon: String { t("Coming Soon", "قريباً") }
    public var connectionsIntro: String {
        t(
            "All tasks currently stay private and local on your Mac. Optional connections are planned for a future update.",
            "جميع المهام تبقى خاصة ومحلية على جهازك حالياً. التكاملات الاختيارية قادمة في تحديث مستقبلي."
        )
    }

    // MARK: - Dashboard
    public var thisWeek: String { t("This Week", "هذا الأسبوع") }
    public var thisMonth: String { t("This Month", "هذا الشهر") }
    public var thisYear: String { t("This Year", "هذه السنة") }
    public var completionRate: String { t("COMPLETION RATE", "معدل الإنجاز") }
    public var tasksCompleted: String { t("Tasks Completed", "المهام المنجزة") }
    public var progressions: String { t("Progressions", "المتتابعات") }
    public var rescues24h: String { t("24h Rescues", "إنقاذ 24 ساعة") }
    public var completed: String { t("Completed", "مكتمل") }
    public var incomplete: String { t("Incomplete", "غير مكتمل") }
    public var consistency: String { t("CONSISTENCY", "الاستمرارية") }
    public var currentStreak: String { t("Current Streak", "السلسلة الحالية") }
    public var longestStreak: String { t("Longest Streak", "أطول سلسلة") }
    public var activeDays: String { t("Active Days", "الأيام النشطة") }
    public var recurringTasks: String { t("RECURRING TASKS", "المهام المتكررة") }
    public var noRecurringYet: String {
        t("Repeat tasks across days to see them here automatically.", "كرّر المهام عبر الأيام لتظهر هنا تلقائياً.")
    }

    // MARK: - Menu Bar
    public var openTaskaty: String { t("Open Taskaty", "فتح Taskaty") }
    public var newTaskMenuBar: String { t("New Task", "مهمة جديدة") }
    public var showIsland: String { t("Show Dynamic Island", "إظهار الجزيرة التفاعلية") }
    public var hideIsland: String { t("Hide Dynamic Island", "إخفاء الجزيرة التفاعلية") }
    public var quitTaskaty: String { t("Quit Taskaty", "إنهاء Taskaty") }
    public func menuBarStatus(_ completed: Int, _ total: Int) -> String {
        if total == 0 {
            return t("Taskaty — All clear today", "Taskaty — لا توجد مهام اليوم")
        }
        return t("Taskaty — \(completed) of \(total) completed", "Taskaty — \(completed) من \(total) منجزة")
    }
}
