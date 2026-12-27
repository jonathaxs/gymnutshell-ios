// ⌘
//  GymNutshellCore/Models/CalendarDayStatus.swift
//
//  Propósito: Diz se um dia do calendário é hoje, passado (editável ou não) ou futuro.
//             A tela de Conquistas usa pra escolher a mensagem de um dia sem conquista.
//
//  Created by Jonathas Motta (@jonathaxs) on 2026-12-26.
// ⌘

import Foundation

/// Situação de um dia do calendário em relação a hoje.
public enum CalendarDayStatus: Sendable {
    case today
    /// Passado, ainda dentro do prazo de edição.
    case editable
    /// Passado, fora do prazo de edição.
    case expired
    case future

    /// Por quantos dias um dia que passou continua editável.
    public static let editWindowDays = 30

    public init(date: Date, now: Date = Date(), calendar: Calendar = .current) {
        // Compara o começo dos dias, pra hora do registro não mudar o resultado.
        let daysAgo = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: date),
            to: calendar.startOfDay(for: now)
        ).day ?? 0

        switch daysAgo {
        case ..<0:                   self = .future
        case 0:                      self = .today
        case 1...Self.editWindowDays: self = .editable
        default:                     self = .expired
        }
    }

    /// Hoje e os dias dentro do prazo podem ser editados.
    public var canEdit: Bool { self == .today || self == .editable }
}
