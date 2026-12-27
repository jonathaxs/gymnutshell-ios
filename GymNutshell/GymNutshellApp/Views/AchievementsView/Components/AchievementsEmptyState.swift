// ⌘
//  GymNutshell/GymNutshellApp/Views/AchievementsView/Components/AchievementsEmptyState.swift
//
//  Propósito: Card de estado vazio da Conquistas, ícone na cor de destaque
//             do usuário e texto sem truncação. A mensagem muda se o dia é hoje,
//             passado ou futuro.
// ⌘

import SwiftUI
import GymNutshellCore

struct AchievementsEmptyState: View {
    let accentColor: Color
    /// Situação do dia escolhido no calendário. Na lista completa fica em `.today` (mensagem geral).
    var status: CalendarDayStatus = .today
    /// Abre a edição do dia vazio. O botão só aparece num dia passado dentro do prazo.
    var onAdd: () -> Void = {}

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 40))
                    .foregroundStyle(accentColor)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            // Empty state vira UM elemento de VoiceOver com title + description juntos
            // (o ícone já foi escondido por ser decorativo). O botão fica de fora, focável.
            .accessibilityElement(children: .combine)

            if status == .editable {
                Button(action: onAdd) {
                    Text(String(localized: "achievements.empty.past.add", bundle: .gymNutshellCore))
                        .fontWeight(.semibold)
                }
                .appProminentButton(accentColor, size: .regular)
            }
        }
        .frame(maxWidth: .infinity)
        // Pouco respiro em cima: na sheet baixa do iPad o botão precisa aparecer sem rolar.
        .padding(.top, 4)
        .padding(.bottom, 24)
        .padding(.horizontal)
    }

    // MARK: - Conteúdo por situação

    private var icon: String {
        status == .future ? "hourglass" : "trophy.fill"
    }

    private var title: String {
        switch status {
        case .today:
            return String(localized: "achievements.empty.title", bundle: .gymNutshellCore)
        case .editable, .expired:
            return String(localized: "achievements.empty.past.title", bundle: .gymNutshellCore)
        case .future:
            return String(localized: "achievements.empty.future.title", bundle: .gymNutshellCore)
        }
    }

    private var message: String {
        switch status {
        case .today:
            return String(localized: "achievements.empty.description", bundle: .gymNutshellCore)
        case .editable:
            return String(localized: "achievements.empty.past.description", bundle: .gymNutshellCore)
        case .expired:
            return String(format: String(localized: "achievements.empty.expired.description", bundle: .gymNutshellCore),
                          CalendarDayStatus.editWindowDays)
        case .future:
            return String(localized: "achievements.empty.future.description", bundle: .gymNutshellCore)
        }
    }
}
