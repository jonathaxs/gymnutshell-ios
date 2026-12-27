// ⌘
//  GymNutshell/GymNutshellApp/Views/SettingsView/Profile/AboutView.swift
//
//  Propósito: Exibe a versão do app, a seção Detalhes (conquista, bônus, anel e frase do dia) e o
//             contato do desenvolvedor.
//
//  Created by Jonathas Motta (@jonathaxs) on 2026-03-12.
// ⌘

import SwiftUI
import GymNutshellCore

/// Mostra as informações básicas do app: versão, número de build e link pra enviar feedback.
struct AboutView: View {

    @AppStorage(AppAccentColor.storageKey) private var storedColorRaw: String = AppAccentColor.blue.rawValue
    private var accentColor: Color { (AppAccentColor(rawValue: storedColorRaw) ?? .blue).color }

    // Abre o e-mail de feedback.
    @Environment(\.openURL) private var openURL

    // Easter egg: toques seguidos no ícone do app.
    @State private var iconTapCount = 0
    @State private var lastIconTap: Date?
    /// Escala do ícone no "pulinho" de cada toque.
    @State private var iconScale: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Tema e sexo, passados pra página da conquista do dia.
    @AppStorage(AppTheme.storageKey) private var selectedTheme: AppTheme = .gym
    @AppStorage(UserProfile.sexKey) private var sex: String = "male"

    /// Páginas da seção Detalhes, na ordem da lista.
    private static let detailPages: [SettingsPage] = [.tier, .bonus, .ring, .dayInsight]

    private static let feedbackURL = URL(string: "mailto:contato@jonathasmotta.com")!
    private static let iconTapGoal = 10
    private static let iconTapWindow: TimeInterval = 2

    // MARK: - Body

    var body: some View {
        List {

            // Seção de identidade do app, ícone real, nome e string de versão.
            Section {
                HStack {
                    Spacer()
                    VStack(spacing: 12) {
                        appIcon
                        Text("\(String(localized: "settings.about.version", bundle: .gymNutshellCore)) \(appVersion)")
                            .font(.subheadline)
                            .foregroundStyle(accentColor)
                    }
                    Spacer()
                }
                .padding(.top, 12)
                .padding(.bottom, 0)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 6, trailing: 16))
            }

            // Descrição do app, texto centralizado explicando o conceito.
            Section {
                Text(String(localized: "settings.about.description", bundle: .gymNutshellCore))
                    .font(.body)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 16, leading: 16, bottom: 24, trailing: 16))
            }

            // Seção Detalhes: como funcionam a conquista do dia, o bônus, o anel e a frase do dia.
            Section(header: Text(String(localized: "settings.about.section.details", bundle: .gymNutshellCore))
                .foregroundStyle(accentColor)) {
                ForEach(Self.detailPages) { page in
                    NavigationLink {
                        detailDestination(for: page)
                    } label: {
                        Label {
                            Text(String(localized: String.LocalizationValue(page.titleKey), bundle: .gymNutshellCore))
                        } icon: {
                            GlassIcon(systemName: page.symbol, color: page.color)
                        }
                        .foregroundStyle(.primary)
                    }
                }
            }

            // Botão de feedback por e-mail, sem fundo nem separador, centralizado.
            Section {
                HStack {
                    Spacer()
                    Button {
                        openURL(Self.feedbackURL)
                    } label: {
                        Label(String(localized: "settings.about.feedback", bundle: .gymNutshellCore),
                              systemImage: "envelope")
                            .font(.headline)
                            .padding(.vertical, 4)
                    }
                    .appSecondaryButton(accentColor)
                    Spacer()
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
        }
        .listSectionSpacing(.compact)
        // Limita a largura da lista no iPad e paisagem.
        .navigationTitle(String(localized: "settings.about.title", bundle: .gymNutshellCore))
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Detalhes

    @ViewBuilder
    private func detailDestination(for page: SettingsPage) -> some View {
        switch page {
        case .tier:       TierInfoView(theme: selectedTheme, sex: sex)
        case .bonus:      StreakBonusInfoView()
        case .ring:       ProgressRingInfoView()
        case .dayInsight: DayInsightInfoView()
        default:          EmptyView()
        }
    }

    // MARK: - Ícone do app

    private var appIcon: some View {
        let size: CGFloat = 80
        return Image("AboutIcon")
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
            .scaleEffect(iconScale)
            .accessibilityLabel(String(localized: "a11y.app.icon", bundle: .gymNutshellCore))
            .onTapGesture { registerIconTap() }
    }

    // MARK: - Easter egg

    /// 10 toques seguidos no ícone (no máximo ~2 s entre eles) reabrem a Welcome View.
    /// Volta a flag do onboarding pra false e o app troca na hora pra WelcomeView.
    private func registerIconTap() {
        bounceIcon()
        let now = Date()
        if let last = lastIconTap, now.timeIntervalSince(last) > Self.iconTapWindow {
            iconTapCount = 0
        }
        lastIconTap = now
        iconTapCount += 1

        if iconTapCount >= Self.iconTapGoal {
            iconTapCount = 0
            lastIconTap = nil
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            UserDefaults.standard.set(false, forKey: UserProfile.didCompleteOnboardingKey)
        } else {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    /// Cada toque dá um zoom rápido no ícone, que volta com mola.
    private func bounceIcon() {
        guard !reduceMotion else { return }
        withAnimation(.spring(response: 0.18, dampingFraction: 0.6)) { iconScale = 1.18 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.55)) { iconScale = 1 }
        }
    }

    // MARK: - Helpers de versão

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "-"
    }
}
