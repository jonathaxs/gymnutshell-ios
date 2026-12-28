// ⌘
//  GymNutshellCore/Services/NotificationManager.swift
//
//  Propósito: Singleton que centraliza todo o sistema de notificações locais do app.
//             Pede autorização, agenda lembretes baseados em intervalo pras Metas e
//             Progresso, dispara notificações de evento e cancela/reagenda tudo.
//
//  Estratégia: só notificações locais. Sem APNs, sem servidor, sem entitlement novo.
//
//  Created by Jonathas Motta (@jonathaxs) on 2026-04-23.
// ⌘

import Foundation
import UserNotifications

// MARK: - Rotas de deep-link

extension Notification.Name {
    public static let gaNotificationRoute      = Notification.Name("ga.notificationRoute")
    public static let gaAchievementsShowToday  = Notification.Name("ga.achievementsShowToday")
    /// Pede pra Hoje fechar o dia anterior agora, antes de abrir a edição dele.
    public static let gaCloseDayIfNeeded       = Notification.Name("ga.closeDayIfNeeded")
}

// MARK: - NotificationManager

public final class NotificationManager: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {

    // MARK: Singleton

    public static let shared = NotificationManager()
    private override init() { super.init() }

    private let center = UNUserNotificationCenter.current()

    // Identifiers já gravados no histórico nesta sessão, evita duplicatas entre willPresent e didReceive.
    private var loggedNotificationIdentifiers: Set<String> = []

    // Toque que abriu o app do zero: chega antes de a MainView existir pra ouvir o evento.
    private var pendingRouteInfo: [String: Any]?

    /// Devolve (uma vez só) o destino de um toque que ainda ninguém tratou.
    public func takePendingRoute() -> [String: Any]? {
        defer { pendingRouteInfo = nil }
        return pendingRouteInfo
    }

    // MARK: - Setup

    public func configure() {
        center.delegate = self
        registerSupplementCategory()
        // Check-in, horários e metas moram no UserDefaults: qualquer mudança (Hoje, Watch,
        // Ajustes, backup) reavalia os lembretes dos suplementos.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(userDefaultsDidChange),
            name: UserDefaults.didChangeNotification,
            object: UserDefaults.standard
        )
    }

    // MARK: - Delegate

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        appendIntervalNotificationToHistoryIfNeeded(notification.request)
        completionHandler([.banner, .sound, .badge])
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let request = response.notification.request
        // "Tomei" marca o check-in sem abrir o app.
        if response.actionIdentifier == Self.supplementDoneAction,
           let ids = request.content.userInfo["supplementIds"] as? [String] {
            SupplementCheckIn.markDone(ids: ids, on: response.notification.date)
            completionHandler()
            return
        }
        if let raw = request.content.userInfo["route"] as? String,
           let route = NotificationRoute(rawValue: raw) {
            var userInfo: [String: Any] = ["route": route.rawValue]
            if let ts = request.content.userInfo["achievementDate"] as? Double {
                userInfo["achievementDate"] = ts
            }
            pendingRouteInfo = userInfo
            NotificationCenter.default.post(
                name: .gaNotificationRoute,
                object: nil,
                userInfo: userInfo
            )
        }
        // Grava no histórico somente se não foi gravado via willPresent (foreground).
        appendIntervalNotificationToHistoryIfNeeded(request)
        center.removeDeliveredNotifications(withIdentifiers: [request.identifier])
        completionHandler()
    }

    // Grava notificações de intervalo (água, progresso, metas) no histórico.
    // Notificações de evento (conquista, saúde, backup) já são gravadas no ponto de disparo.
    private func appendIntervalNotificationToHistoryIfNeeded(_ request: UNNotificationRequest) {
        guard !loggedNotificationIdentifiers.contains(request.identifier) else { return }
        let userInfo = request.content.userInfo
        guard let kindIdRaw = userInfo["kindId"] as? String,
              let routeRaw = userInfo["route"] as? String,
              let route = NotificationRoute(rawValue: routeRaw) else { return }
        // Evento puros (achievement, streakBonus, appleHealth, backup) são gravados no ponto de
        // disparo, não precisam de segunda gravação aqui.
        // O aviso das 22h é agendado com antecedência, então entra aqui como os de intervalo.
        if let kind = NotificationKind(rawValue: kindIdRaw), !kind.isIntervalBased, kind != .dayEnding { return }
        loggedNotificationIdentifiers.insert(request.identifier)
        let title = request.content.title
        let body  = request.content.body
        Task { @MainActor in
            if let kind = NotificationKind(rawValue: kindIdRaw) {
                NotificationHistoryStore.shared.append(
                    kind: kind, title: title, body: body, route: route
                )
            }
        }
    }

    private func route(for kind: NotificationKind) -> NotificationRoute {
        switch kind {
        case .achievement, .streakBonus: return .achievementsToday
        case .backup:                    return .backup
        default:                         return .today
        }
    }

    private static let scheduleLookaheadCount = 4

    // MARK: - Autorização

    @MainActor
    public func requestAuthorization() async -> Bool {
        do {
            return try await center.requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            return false
        }
    }

    public func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    // MARK: - Abre Ajustes do iOS

    /// URL pra abrir a tela do app dentro de Ajustes do iOS.
    /// Em watchOS retorna nil, o Watch não tem tela de app específica em Settings.
    /// Constante `app-settings:` é o mesmo valor de `UIApplication.openSettingsURLString`,
    /// hardcoded aqui pra manter o Core livre de UIKit.
    public static var systemSettingsURL: URL? {
        #if os(watchOS)
        return nil
        #else
        if ProcessInfo.processInfo.isiOSAppOnMac || ProcessInfo.processInfo.isMacCatalystApp {
            return URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension")
        }
        return URL(string: "app-settings:")
        #endif
    }

    // MARK: - Onboarding inicial

    public func applyDefaultEnabledKinds() {
        NotificationPreferences.setEnabled(true, for: .progress)
        NotificationPreferences.setEnabled(true, for: .dayEnding)
        NotificationPreferences.setEnabled(true, for: .achievement)
        NotificationPreferences.setEnabled(true, for: .streakBonus)
        NotificationPreferences.setEnabled(false, for: .appleHealth)
        NotificationPreferences.setEnabled(false, for: .backup)
        NotificationPreferences.setEnabled(true, for: .water)
        for kind in [NotificationKind.sleep, .protein, .carbs, .goodFat, .fiber,
                     .workout, .cardio, .creatine] {
            NotificationPreferences.setEnabled(false, for: kind)
        }
    }

    // MARK: - Agendamento baseado em intervalo

    public func reschedule(kind: NotificationKind, currentIntake: Int? = nil, goal: Int? = nil) {
        if kind == .dayEnding {
            Task { @MainActor in self.rescheduleDayEndingReminder(force: true) }
            return
        }
        if kind == .achievement {
            Task { @MainActor in self.rescheduleDayClosedAlerts(force: true) }
            return
        }
        guard kind.isIntervalBased else { return }

        // Creatina é check-in: avisa por horário, não por intervalo.
        if kind == .creatine {
            cancel(kind: kind)
            Task { @MainActor in self.rescheduleSupplementReminders(force: true) }
            return
        }

        guard NotificationPreferences.isEnabled(kind) else {
            cancel(kind: kind)
            return
        }

        if let intake = currentIntake, let target = goal, target > 0, intake >= target {
            cancel(kind: kind)
            return
        }

        let interval = NotificationPreferences.intervalMinutes(kind)
        scheduleInterval(
            kindId: kind.rawValue,
            title: NotificationPreferences.withEmoji(
                kind.emoji, NSLocalizedString(kind.titleKey, bundle: .gymNutshellCore, comment: "")
            ),
            bodyKey: "notifications.kind.\(kind.rawValue).body",
            intervalMinutes: interval,
            startHour: kind.dailyStartHour,
            cutoffHour: kind.dailyCutoffHour,
            route: route(for: kind),
            sound: NotificationPreferences.sound(for: kind).systemSound
        )
    }

    public func rescheduleCustom(goal: CustomTrackingGoal, currentIntake: Int?) {
        // Meta check-in avisa por horário, não por intervalo.
        if goal.kind(in: CustomGoalCategoriesStore.load()) == .checkIn {
            cancelCustom(id: goal.id)
            Task { @MainActor in self.rescheduleSupplementReminders(force: true) }
            return
        }
        guard NotificationPreferences.isCustomEnabled(id: goal.id) else {
            cancelCustom(id: goal.id)
            return
        }
        if let intake = currentIntake, goal.goal > 0, intake >= goal.goal {
            cancelCustom(id: goal.id)
            return
        }
        let interval = NotificationPreferences.customIntervalMinutes(id: goal.id, fallback: goal.increment > 0 ? 120 : 120)
        scheduleInterval(
            kindId: "custom.\(goal.id.uuidString)",
            title: NotificationPreferences.withEmoji(goal.emoji, goal.name),
            body: String(format: String(localized: "notifications.custom.body", bundle: .gymNutshellCore), goal.name),
            intervalMinutes: interval,
            startHour: 6,
            cutoffHour: 22,
            route: .today,
            sound: NotificationPreferences.customSound(id: goal.id).systemSound
        )
    }

    public func cancel(kind: NotificationKind) {
        removePending(withPrefix: "notif.\(kind.rawValue).")
    }

    public func cancelCustom(id: UUID) {
        removePending(withPrefix: "notif.custom.\(id.uuidString).")
    }

    public func rescheduleAllActive() {
        Task {
            let status = await authorizationStatus()
            guard status == .authorized || status == .provisional else {
                center.removeAllPendingNotificationRequests()
                return
            }
            for kind in NotificationKind.allCases where kind.isIntervalBased {
                reschedule(kind: kind)
            }
            for goal in CustomTrackingGoalsStore.load() {
                rescheduleCustom(goal: goal, currentIntake: nil)
            }
            await MainActor.run {
                rescheduleSupplementReminders(force: true)
                rescheduleDayEndingReminder(force: true)
                rescheduleDayClosedAlerts(force: true)
            }
        }
    }

    // MARK: - Lembretes por horário (suplementos)

    private static let supplementCategory   = "supplement.reminder"
    private static let supplementDoneAction = "supplement.done"

    /// Assinatura do último plano agendado, evita reagendar quando nada mudou.
    @MainActor private var lastSupplementSignature: String?
    @MainActor private var supplementDebounce: Task<Void, Never>?
    @MainActor private var supplementTask: Task<Void, Never>?

    private func registerSupplementCategory() {
        let done = UNNotificationAction(
            identifier: Self.supplementDoneAction,
            title: String(localized: "notifications.supplement.action.done", bundle: .gymNutshellCore),
            options: [],
            icon: UNNotificationActionIcon(systemImageName: "checkmark.circle")
        )
        let category = UNNotificationCategory(
            identifier: Self.supplementCategory,
            actions: [done],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
    }

    @objc private func userDefaultsDidChange() {
        Task { @MainActor in
            // Junta várias gravações seguidas (slider, restore de backup) num reagendamento só.
            self.supplementDebounce?.cancel()
            self.supplementDebounce = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                self.rescheduleSupplementReminders()
                self.rescheduleDayEndingReminder()
                self.rescheduleDayClosedAlerts()
            }
        }
    }

    /// Reagenda os avisos por horário das metas check-in dos próximos dias.
    /// Só mexe nos pendentes quando o plano muda, a não ser com `force`.
    @MainActor
    public func rescheduleSupplementReminders(force: Bool = false) {
        let plan = SupplementReminderPlanner.plan(
            entries: SupplementReminderState.entries(),
            grouped: NotificationPreferences.groupSupplements,
            showEmoji: NotificationPreferences.showEmoji
        )
        let signature = plan.map { "\($0.identifier)|\($0.title)|\($0.body)" }.joined(separator: "\n")
        guard force || signature != lastSupplementSignature else { return }
        lastSupplementSignature = signature

        // Em fila: cada reagendamento espera o anterior terminar de remover e adicionar.
        let previous = supplementTask
        supplementTask = Task {
            await previous?.value
            await self.applySupplementPlan(plan)
        }
    }

    private func applySupplementPlan(_ plan: [PlannedSupplementReminder]) async {
        let pending = await center.pendingNotificationRequests()
        let old = pending.map(\.identifier).filter { $0.hasPrefix(SupplementReminderPlanner.identifierPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: old)

        let status = await authorizationStatus()
        guard status == .authorized || status == .provisional else { return }

        let calendar = Calendar.current
        for item in plan {
            let content = UNMutableNotificationContent()
            content.title = item.title
            content.body = item.body
            content.sound = sound(forSupplements: item.entryIds)
            content.categoryIdentifier = Self.supplementCategory
            content.threadIdentifier = "supplements"
            content.userInfo = [
                "route": NotificationRoute.today.rawValue,
                "supplementIds": item.entryIds
            ]
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: item.fireDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            let request = UNNotificationRequest(identifier: item.identifier, content: content, trigger: trigger)
            try? await center.add(request)
        }
    }

    // Silencioso só se todas as metas do aviso estão no silencioso.
    private func sound(forSupplements ids: [String]) -> UNNotificationSound? {
        let sounds = ids.map { id -> NotificationSound in
            if id == NotificationPreferences.creatineReminderId {
                return NotificationPreferences.sound(for: .creatine)
            }
            let raw = UserDefaults.standard.string(forKey: "notifications.sound.\(id)") ?? ""
            return NotificationSound(rawValue: raw) ?? .default
        }
        return sounds.contains(.default) ? .default : nil
    }

    // MARK: - Aviso das 22h (o dia está acabando)

    @MainActor private var lastDayEndingSignature: String?
    @MainActor private var dayEndingTask: Task<Void, Never>?

    /// Reagenda o aviso das 22h dos próximos dias. Hoje fica de fora se o dia já está em 100%.
    /// Só mexe nos pendentes quando o plano muda, a não ser com `force`.
    @MainActor
    public func rescheduleDayEndingReminder(force: Bool = false) {
        let plan = NotificationPreferences.isEnabled(.dayEnding)
            ? DayEndingReminderPlanner.plan(todayComplete: TodayProgress.isComplete())
            : []
        let sound = NotificationPreferences.sound(for: .dayEnding)
        let signature = (plan.map(\.identifier) + [sound.rawValue]).joined(separator: "|")
        guard force || signature != lastDayEndingSignature else { return }
        lastDayEndingSignature = signature

        // Em fila, igual aos suplementos: um reagendamento não atropela o outro.
        let previous = dayEndingTask
        dayEndingTask = Task {
            await previous?.value
            await self.applyDayEndingPlan(plan, sound: sound)
        }
    }

    private func applyDayEndingPlan(_ plan: [PlannedDayEndingReminder], sound: NotificationSound) async {
        let planned = Set(plan.map(\.identifier))
        let stale = DayEndingReminderPlanner.possibleIdentifiers().filter { !planned.contains($0) }
        center.removePendingNotificationRequests(withIdentifiers: stale)

        let status = await authorizationStatus()
        guard status == .authorized || status == .provisional else { return }

        let calendar = Calendar.current
        for item in plan {
            let content = UNMutableNotificationContent()
            content.title = String(localized: "notifications.kind.dayEnding.alertTitle", bundle: .gymNutshellCore)
            content.body = String(localized: "notifications.kind.dayEnding.body", bundle: .gymNutshellCore)
            content.sound = sound.systemSound
            content.userInfo = [
                "route": NotificationRoute.today.rawValue,
                "kindId": NotificationKind.dayEnding.rawValue
            ]
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: item.fireDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            // Mesmo identifier por dia: adicionar de novo substitui o pendente.
            try? await center.add(UNNotificationRequest(identifier: item.identifier, content: content, trigger: trigger))
        }
    }

    // MARK: - Eventos

    /// Aviso de bônus de sequência ganho (semana ou mês).
    public func fireStreakBonus(_ bonus: EarnedStreakBonus) {
        guard NotificationPreferences.isEnabled(.streakBonus) else { return }
        let title = String(localized: "notifications.kind.streakBonus.title", bundle: .gymNutshellCore)
        let body = NotificationPreferences.withEmoji(bonus.kind.emoji, String(
            format: String(localized: "notifications.kind.streakBonus.body", bundle: .gymNutshellCore),
            bonus.kind.title, bonus.points
        ))
        scheduleImmediate(
            identifier: "notif.streakBonus.\(bonus.id)",
            title: title,
            body: body,
            route: .achievementsToday,
            achievementDate: bonus.anchorDate,
            sound: NotificationPreferences.sound(for: .streakBonus).systemSound
        )
        Task { @MainActor in
            NotificationHistoryStore.shared.append(
                kind: .streakBonus, title: title, body: body,
                route: .achievementsToday, achievementDate: bonus.anchorDate
            )
        }
    }

    /// Registra um dia que fechou no histórico e avisa, a não ser que o aviso da meia-noite
    /// já tenha feito isso.
    /// - Parameter missed: dia em que o app nem foi aberto, só entra no histórico se foi avisado.
    public func announceClosedDay(
        _ date: Date, level: DailyAchievement, tierName: String, emoji: String, missed: Bool = false
    ) {
        guard NotificationPreferences.isEnabled(.achievement) else { return }
        let alreadyAlerted = DayClosedAlertLog.contains(date)
        guard alreadyAlerted || !missed else { return }

        let text = closedDayText(level: level, tierName: tierName, emoji: emoji)
        if !alreadyAlerted {
            scheduleImmediate(
                identifier: "notif.achievement.\(Int(Date().timeIntervalSince1970))",
                title: text.title,
                body: text.body,
                route: text.route,
                achievementDate: date,
                sound: NotificationPreferences.sound(for: .achievement).systemSound
            )
        }
        let timestamp = alreadyAlerted ? DayClosedAlertPlanner.fireDate(closing: date) : nil
        Task { @MainActor in
            NotificationHistoryStore.shared.append(
                kind: .achievement, title: text.title, body: text.body,
                route: text.route, achievementDate: date, timestamp: timestamp ?? Date()
            )
        }
    }

    private typealias ClosedDayText = (title: String, body: String, route: NotificationRoute)

    /// Nível 1 vira "esqueceu de marcar?" e abre a edição do dia; os outros mostram a conquista.
    private func closedDayText(level: DailyAchievement, tierName: String, emoji: String) -> ClosedDayText {
        if level == .level1 {
            return (
                String(localized: "notifications.kind.achievement.forgot.title", bundle: .gymNutshellCore),
                String(localized: "notifications.kind.achievement.forgot.body", bundle: .gymNutshellCore),
                .achievementsEdit
            )
        }
        return (
            String(localized: "notifications.kind.achievement.title", bundle: .gymNutshellCore),
            achievementBody(tierName: tierName, emoji: emoji),
            .achievementsToday
        )
    }

    /// "Você fechou o dia como Monstro!", com o emoji do nível na frente só se a opção estiver ligada.
    private func achievementBody(tierName: String, emoji: String) -> String {
        NotificationPreferences.withEmoji(emoji, String(
            format: String(localized: "notifications.kind.achievement.body", bundle: .gymNutshellCore),
            tierName
        ))
    }

    public enum HealthLogKind: Sendable { case cardio, workout, sleep }

    public func fireHealthLogged(_ kind: HealthLogKind, value: Int, activityName: String? = nil) {
        guard NotificationPreferences.isEnabled(.appleHealth) else { return }
        let title = String(localized: "notifications.kind.appleHealth.title", bundle: .gymNutshellCore)
        let body: String
        switch kind {
        case .cardio:
            body = String(
                format: String(localized: "notifications.kind.appleHealth.body.cardio", bundle: .gymNutshellCore),
                value, activityName ?? String(localized: "healthkit.activity.other", bundle: .gymNutshellCore)
            )
        case .workout:
            body = String(
                format: String(localized: "notifications.kind.appleHealth.body.workout", bundle: .gymNutshellCore),
                value, activityName ?? String(localized: "healthkit.activity.other", bundle: .gymNutshellCore)
            )
        case .sleep:
            body = String(format: String(localized: "notifications.kind.appleHealth.body.sleep", bundle: .gymNutshellCore), value)
        }
        scheduleImmediate(
            identifier: "notif.appleHealth.\(Int(Date().timeIntervalSince1970))",
            title: title,
            body: body,
            route: .today,
            sound: NotificationPreferences.sound(for: .appleHealth).systemSound
        )
        Task { @MainActor in
            NotificationHistoryStore.shared.append(
                kind: .appleHealth, title: title, body: body, route: .today
            )
        }
    }

    public func fireBackupCompleted() {
        guard NotificationPreferences.isEnabled(.backup) else { return }
        let title = String(localized: "notifications.kind.backup.title", bundle: .gymNutshellCore)
        let body = String(localized: "notifications.kind.backup.body", bundle: .gymNutshellCore)
        scheduleImmediate(
            identifier: "notif.backup.\(Int(Date().timeIntervalSince1970))",
            title: title,
            body: body,
            route: .backup,
            sound: NotificationPreferences.sound(for: .backup).systemSound
        )
        Task { @MainActor in
            NotificationHistoryStore.shared.append(
                kind: .backup, title: title, body: body, route: .backup
            )
        }
    }

    // MARK: - Agendamento da conquista de meia-noite

    /// Identifier único usado até a 2.0, limpo pra não avisar em dobro depois de atualizar.
    private static let legacyMidnightId = "notif.achievement.midnight"

    @MainActor private var lastDayClosedSignature: String?
    @MainActor private var dayClosedTask: Task<Void, Never>?

    /// Reagenda os avisos da meia-noite: o dia de hoje, com o nível atual, e os próximos sem uso.
    /// Só mexe nos pendentes quando o plano muda, a não ser com `force`.
    @MainActor
    public func rescheduleDayClosedAlerts(force: Bool = false) {
        let defaults = UserDefaults.standard
        var plan: [PlannedDayClosedAlert] = []
        if NotificationPreferences.isEnabled(.achievement),
           defaults.bool(forKey: UserProfile.didCompleteOnboardingKey) {
            let openDay = AppDateFormatters.dayKey.date(from: defaults.string(forKey: "lastFinishedDate") ?? "")
            plan = DayClosedAlertPlanner.plan(openDay: openDay ?? Date(), level: TodayProgress.level())
        }

        let theme = AppTheme(rawValue: defaults.string(forKey: AppTheme.storageKey) ?? "") ?? .gym
        let sound = NotificationPreferences.sound(for: .achievement)
        let messages = plan.map { alert in
            closedDayText(level: alert.level, tierName: theme.name(for: alert.level), emoji: theme.emoji(for: alert.level))
        }
        let signature = (zip(plan, messages).map { "\($0.identifier)|\($1.title)|\($1.body)" } + [sound.rawValue])
            .joined(separator: "\n")
        guard force || signature != lastDayClosedSignature else { return }
        lastDayClosedSignature = signature

        // Em fila, igual aos outros: um reagendamento não atropela o outro.
        let previous = dayClosedTask
        dayClosedTask = Task {
            await previous?.value
            await self.applyDayClosedPlan(plan, messages: messages, sound: sound)
        }
    }

    private func applyDayClosedPlan(
        _ plan: [PlannedDayClosedAlert], messages: [ClosedDayText], sound: NotificationSound
    ) async {
        let pending = await center.pendingNotificationRequests().map(\.identifier)
        let stale = DayClosedAlertPlanner.staleIdentifiers(pending: pending, plan: plan)
        center.removePendingNotificationRequests(withIdentifiers: stale + [Self.legacyMidnightId])

        let status = await authorizationStatus()
        guard status == .authorized || status == .provisional else {
            DayClosedAlertLog.update(plan: [])
            return
        }
        for (alert, text) in zip(plan, messages) {
            let content = UNMutableNotificationContent()
            content.title = text.title
            content.body = text.body
            content.sound = sound.systemSound
            content.userInfo = [
                "route": text.route.rawValue,
                "achievementDate": alert.day.timeIntervalSince1970
            ]
            let components = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute, .second], from: alert.fireDate
            )
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            // Mesmo identifier por dia: adicionar de novo substitui o pendente.
            try? await center.add(UNNotificationRequest(identifier: alert.identifier, content: content, trigger: trigger))
        }
        DayClosedAlertLog.update(plan: plan)
    }

    // MARK: - Núcleo de agendamento

    private func scheduleInterval(
        kindId: String,
        title: String? = nil,
        body: String? = nil,
        titleKey: String? = nil,
        bodyKey: String? = nil,
        intervalMinutes: Int,
        startHour: Int,
        cutoffHour: Int,
        route: NotificationRoute,
        sound: UNNotificationSound? = .default
    ) {
        removePending(withPrefix: "notif.\(kindId).")

        guard intervalMinutes > 0 else { return }

        let content = UNMutableNotificationContent()
        content.title = title ?? NSLocalizedString(titleKey ?? "", bundle: .gymNutshellCore, comment: "")
        content.body  = body  ?? NSLocalizedString(bodyKey  ?? "", bundle: .gymNutshellCore, comment: "")
        content.sound = sound
        content.userInfo = ["route": route.rawValue, "kindId": kindId]

        let calendar = Calendar.current
        var next = Date().addingTimeInterval(TimeInterval(intervalMinutes * 60))

        for slot in 0..<Self.scheduleLookaheadCount {
            let hour = calendar.component(.hour, from: next)
            if hour >= cutoffHour || hour < startHour {
                break
            }
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: next)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            let identifier = "notif.\(kindId).\(Int(next.timeIntervalSince1970))-\(slot)"
            let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
            center.add(request) { _ in }

            next = next.addingTimeInterval(TimeInterval(intervalMinutes * 60))
        }
    }

    private func scheduleImmediate(
        identifier: String,
        title: String,
        body: String,
        route: NotificationRoute,
        achievementDate: Date? = nil,
        sound: UNNotificationSound? = .default
    ) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = sound
        var userInfo: [String: Any] = ["route": route.rawValue]
        if let date = achievementDate {
            userInfo["achievementDate"] = date.timeIntervalSince1970
        }
        content.userInfo = userInfo

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        center.add(request) { _ in }
    }

    // MARK: - Limpeza

    private func removePending(withPrefix prefix: String) {
        center.getPendingNotificationRequests { requests in
            let ids = requests.map(\.identifier).filter { $0.hasPrefix(prefix) }
            if !ids.isEmpty {
                self.center.removePendingNotificationRequests(withIdentifiers: ids)
            }
        }
    }
}
