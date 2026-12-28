// ⌘
//  GymNutshellCore/Models/DayClosedAlert.swift
//
//  Propósito: Aviso da meia-noite com a conquista do dia que fechou. Decide quais dias avisar
//             (o de hoje e os próximos sem uso) e guarda quais já ficaram agendados, pra o app
//             não avisar de novo ao abrir no dia seguinte.
//
//  Created by Jonathas Motta (@jonathaxs) on 2026-12-27.
// ⌘

import Foundation

// MARK: - PlannedDayClosedAlert

/// Um aviso da meia-noite pronto pra ser agendado.
public struct PlannedDayClosedAlert: Equatable, Sendable {
    public let identifier: String
    /// Meio-dia do dia que fechou, pra uma troca de fuso não cair no dia vizinho.
    public let day: Date
    public let fireDate: Date
    public let level: DailyAchievement
}

// MARK: - DayClosedAlertPlanner

public enum DayClosedAlertPlanner {

    /// Máximo de avisos seguidos de "esqueceu de marcar" sem o app ser aberto.
    public static let maxForgotten = 3
    static let identifierPrefix = "notif.dayClosed."

    /// - Parameters:
    ///   - openDay: último dia em que o app foi aberto (o dia que ainda está em andamento).
    ///   - level: nível atual desse dia. Os dias seguintes, sem uso, fecham no nível 1.
    public static func plan(
        now: Date = Date(),
        openDay: Date,
        level: DailyAchievement,
        calendar: Calendar = .current
    ) -> [PlannedDayClosedAlert] {
        let start = min(calendar.startOfDay(for: openDay), calendar.startOfDay(for: now))
        var alerts: [PlannedDayClosedAlert] = []
        var forgotten = 0
        var offset = 0
        while forgotten < maxForgotten {
            guard let day = calendar.date(byAdding: .day, value: offset, to: start),
                  let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day),
                  let fireDate = fireDate(closing: day, calendar: calendar) else { break }
            let dayLevel = offset == 0 ? level : .level1
            if dayLevel == .level1 { forgotten += 1 }
            alerts.append(PlannedDayClosedAlert(
                identifier: identifier(for: day), day: noon, fireDate: fireDate, level: dayLevel
            ))
            offset += 1
        }
        return alerts.filter { $0.fireDate > now }
    }

    /// Logo depois da meia-noite que fecha o dia.
    static func fireDate(closing day: Date, calendar: Calendar = .current) -> Date? {
        calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day))?.addingTimeInterval(5)
    }

    static func identifier(for day: Date) -> String {
        identifierPrefix + AppDateFormatters.dayKey.string(from: day)
    }

    /// Pendentes que saíram do plano. Dias que já fecharam ficam: o aviso pode estar a
    /// segundos de aparecer quando o app vira o dia.
    static func staleIdentifiers(
        pending: [String],
        plan: [PlannedDayClosedAlert],
        now: Date = Date()
    ) -> [String] {
        let planned = Set(plan.map(\.identifier))
        let today = identifier(for: now)
        return pending.filter { $0.hasPrefix(identifierPrefix) && $0 >= today && !planned.contains($0) }
    }
}

// MARK: - DayClosedAlertLog

/// Dias com aviso da meia-noite agendado. Um dia que já fechou e está aqui já foi avisado.
enum DayClosedAlertLog {

    private static let storageKey = "notifications.dayClosed.scheduled"
    private static let keptPastDays = 7

    static func contains(_ day: Date, defaults: UserDefaults = .standard) -> Bool {
        (defaults.stringArray(forKey: storageKey) ?? []).contains(DayClosedAlertPlanner.identifier(for: day))
    }

    /// Troca os dias que ainda não fecharam pelos do plano novo e mantém os últimos que já fecharam.
    static func update(
        plan: [PlannedDayClosedAlert],
        now: Date = Date(),
        defaults: UserDefaults = .standard
    ) {
        let old = defaults.stringArray(forKey: storageKey) ?? []
        let today = DayClosedAlertPlanner.identifier(for: now)
        let past = old.filter { $0 < today }.sorted().suffix(keptPastDays)
        let updated = Array(past) + plan.map(\.identifier).filter { $0 >= today }
        // Só grava se mudou: cada gravação no UserDefaults reavalia os lembretes.
        if updated != old { defaults.set(updated, forKey: storageKey) }
    }
}
