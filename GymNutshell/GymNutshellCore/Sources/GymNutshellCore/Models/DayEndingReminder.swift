// ⌘
//  GymNutshellCore/Models/DayEndingReminder.swift
//
//  Propósito: Aviso das 22h ("o dia está acabando"). Decide em quais dias avisar e lê do
//             UserDefaults se o dia de hoje já está completo.
//
//  Created by Jonathas Motta (@jonathaxs) on 2026-12-26.
// ⌘

import Foundation

// MARK: - PlannedDayEndingReminder

/// Um aviso das 22h pronto pra ser agendado.
public struct PlannedDayEndingReminder: Equatable, Sendable {
    public let identifier: String
    public let fireDate: Date
}

// MARK: - DayEndingReminderPlanner

/// Monta os avisos dos próximos dias. Cada abertura do app refaz a lista, então quem para de
/// usar o app deixa de receber depois de uma semana.
public enum DayEndingReminderPlanner {

    public static let hour = 22
    public static let daysAhead = 7
    static let identifierPrefix = "notif.dayEnding."

    /// - Parameter todayComplete: dia em 100%, hoje fica sem aviso.
    public static func plan(
        now: Date = Date(),
        todayComplete: Bool,
        calendar: Calendar = .current
    ) -> [PlannedDayEndingReminder] {
        dates(now: now, calendar: calendar).enumerated().compactMap { offset, date in
            if offset == 0 && todayComplete { return nil }
            guard date > now else { return nil }
            return PlannedDayEndingReminder(identifier: identifier(for: date), fireDate: date)
        }
    }

    /// Todos os identifiers que podem estar pendentes agora, usado pra limpar os que saíram do plano.
    static func possibleIdentifiers(now: Date = Date(), calendar: Calendar = .current) -> [String] {
        dates(now: now, calendar: calendar).map(identifier(for:))
    }

    private static func dates(now: Date, calendar: Calendar) -> [Date] {
        let today = calendar.startOfDay(for: now)
        return (0..<daysAhead).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: today)
                .flatMap { calendar.date(bySettingHour: hour, minute: 0, second: 0, of: $0) }
        }
    }

    private static func identifier(for date: Date) -> String {
        identifierPrefix + AppDateFormatters.dayKey.string(from: date)
    }
}

// MARK: - TodayProgress

/// Progresso de hoje lido do UserDefaults, com a mesma conta da tela Hoje
/// (metas fixas ativas + metas personalizadas).
public enum TodayProgress {

    /// Progresso (0.0 a 1.0) de cada meta ativa.
    static func values(defaults: UserDefaults = .standard) -> [Double] {
        var values = OrderedGoalsResolver.orderedActiveBuiltinKeys()
            .map { WidgetSnapshot.intakeProgress(key: $0, defaults: defaults) }

        let categories = CustomGoalCategoriesStore.load()
        let intakes = CustomTrackingIntakesStore.load()
        let restDays = CustomTrackingRestDaysStore.load()
        for goal in CustomTrackingGoalsStore.load() {
            let id = goal.id.uuidString
            if goal.kind(in: categories) == .restDay, restDays[id] == true {
                values.append(1.0)
            } else {
                values.append(ProgressHelpers.normalizedProgress(current: intakes[id] ?? 0, goal: goal.goal))
            }
        }
        return values
    }

    /// Nível do dia em andamento, igual ao do anel da Hoje.
    public static func level(defaults: UserDefaults = .standard) -> DailyAchievement {
        let values = values(defaults: defaults)
        guard !values.isEmpty else { return .level1 }
        return .from(progress: values.reduce(0, +) / Double(values.count))
    }

    /// True quando todas as metas de hoje estão em 100%. Se o app ainda não abriu hoje, os
    /// valores salvos são de ontem e o dia conta como incompleto.
    public static func isComplete(now: Date = Date(), defaults: UserDefaults = .standard) -> Bool {
        guard defaults.string(forKey: "lastFinishedDate") == AppDateFormatters.dayKey.string(from: now) else {
            return false
        }
        let values = values(defaults: defaults)
        return !values.isEmpty && values.allSatisfy { $0 >= 1.0 }
    }
}
