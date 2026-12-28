// ⌘
//  GymNutshell/GymNutshellApp/Views/AchievementsView/AchievementsView.swift
//
//  Propósito: Página Conquistas: calendário com o emoji de cada dia (padrão) ou a lista de todos os
//             DailyRecords e bônus de sequência, e edição dos registros dos últimos 30 dias.
//
//  Created by Jonathas Motta (@jonathaxs) on 2025-11-14.
// ⌘

import SwiftUI
import GymNutshellCore
import SwiftData

// View de calendário customizado pra exibir emojis de conquista por dia.
// (Definida em MonthlyCalendarView.swift)

// MARK: - Tela de conquistas
// Exibe todos os DailyRecord salvos via SwiftData, ordenados do mais recente pro mais antigo.
struct AchievementsView: View {

    /// Query do SwiftData que busca todos os registros diários.
    /// Ordenar por data em ordem reversa coloca o dia mais recente primeiro.
    @Query(sort: \DailyRecord.date, order: .reverse) private var records: [DailyRecord]

    @Environment(\.modelContext) private var modelContext
    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppTheme.storageKey) private var selectedTheme: AppTheme = .gym
    @AppStorage(AppAccentColor.storageKey) private var storedColorRaw: String = AppAccentColor.blue.rawValue
    private var accentColor: Color { (AppAccentColor(rawValue: storedColorRaw) ?? .blue).color }
    @AppStorage(UserProfile.sexKey) private var sex: String = "male"

    /// Controla qual registro está sendo exibido em um sheet.
    /// - view: detalhes somente leitura pra qualquer dia
    /// - edit: sheet editável pra entradas recentes
    @State private var activeSheet: ActiveSheet?
    @State private var showBonusInfoSheet = false

    private enum ActiveSheet: Identifiable {
        case view(DailyRecord)
        case edit(DailyRecord)

        var id: String {
            switch self {
            case .view(let record):
                return "view-\(record.id)"
            case .edit(let record):
                return "edit-\(record.id)"
            }
        }

        var record: DailyRecord {
            switch self {
            case .view(let record), .edit(let record):
                return record
            }
        }
    }

    private enum FilterMode: String {
        case all
        case day
    }

    // Modo pedido por quem abriu a página (ex: "ver todos" no Histórico). É lido uma vez e volta pro
    // calendário: o padrão é sempre o calendário, a lista só quando o usuário troca na hora.
    @AppStorage(UserProfile.achievementsFilterModeKey) private var requestedFilterMode: String = FilterMode.day.rawValue
    @AppStorage(UserProfile.achievementsSelectedDateKey) private var storedSelectedDateTimestamp: Double = Date().timeIntervalSince1970

    // Controla a filtragem da lista na tela de conquistas.
    @State private var filterMode: FilterMode = .day
    @State private var selectedDate: Date = Date()
    @State private var visibleMonthDate: Date = Date()

    // MARK: - Lista de histórico

    /// Registros visíveis, do mais recente pro mais antigo.
    /// No modo de filtro "day", só os do dia selecionado.
    private var visibleRecords: [DailyRecord] {
        switch filterMode {
        case .all:
            return records
        case .day:
            return records.filter { Calendar.current.isDate($0.date, inSameDayAs: selectedDate) }
        }
    }

    // MARK: - Bônus de sequência

    /// Bônus calculados a partir dos dias salvos (mais recente primeiro).
    private var bonuses: [EarnedStreakBonus] { StreakBonusCalculator.bonuses(from: records) }

    /// Item da lista: um dia salvo ou um bônus, pra entrar num ForEach só, em ordem de data.
    private enum HistoryItem: Identifiable {
        case daily(DailyRecord)
        case bonus(EarnedStreakBonus)

        var id: String {
            switch self {
            case .daily(let r): return "daily-\(r.id)"
            case .bonus(let b): return "bonus-\(b.id)"
            }
        }
    }

    /// Dias e bônus visíveis. O bônus vem logo acima do dia que fechou o período.
    private var visibleItems: [HistoryItem] {
        let calendar = Calendar.current
        let visibleBonuses: [EarnedStreakBonus]
        switch filterMode {
        case .all: visibleBonuses = bonuses
        case .day: visibleBonuses = bonuses.filter { calendar.isDate($0.anchorDate, inSameDayAs: selectedDate) }
        }
        var items: [HistoryItem] = []
        var pending = visibleBonuses[...]
        for record in visibleRecords {
            while let next = pending.first, calendar.startOfDay(for: next.anchorDate) >= calendar.startOfDay(for: record.date) {
                items.append(.bonus(next))
                pending = pending.dropFirst()
            }
            items.append(.daily(record))
        }
        items.append(contentsOf: pending.map { .bonus($0) })
        return items
    }

    // MARK: - Mapeamento de emojis do calendário

    // Cria um mapeamento de cada dia registrado -> emoji pra mostrar no calendário.
    // Emojis diários são convertidos pro tema atual.
    private var emojiByDay: [Date: String] {
        let calendar = Calendar.current

        // Usa o emoji do tema atual pra cada registro diário (não o achievementEmoji salvo)
        // pra que o calendário sempre reflita o tema ativo, mesmo pra registros antigos.
        // No dia que fecha um bônus aparece o emoji do bônus (o mensal vence o semanal).
        var result = Dictionary(
            records.map {
                let tier = DailyAchievement.from(emoji: $0.achievementEmoji)
                return (calendar.startOfDay(for: $0.date), selectedTheme.emoji(for: tier))
            },
            uniquingKeysWith: { first, _ in first }
        )
        for bonus in bonuses.reversed().sorted(by: { !$0.kind.isMonthly && $1.kind.isMonthly }) {
            result[calendar.startOfDay(for: bonus.anchorDate)] = bonus.kind.emoji
        }
        return result
    }

    /// Mesmo conjunto de dias que `emojiByDay`, mas com o nome a ser falado no
    /// VoiceOver (nome do tier do tema atual).
    private var tierNameByDay: [Date: String] {
        let calendar = Calendar.current
        var result = Dictionary(
            records.map {
                let tier = DailyAchievement.from(emoji: $0.achievementEmoji)
                return (calendar.startOfDay(for: $0.date), selectedTheme.name(for: tier, sex: sex))
            },
            uniquingKeysWith: { first, _ in first }
        )
        for bonus in bonuses.reversed().sorted(by: { !$0.kind.isMonthly && $1.kind.isMonthly }) {
            result[calendar.startOfDay(for: bonus.anchorDate)] = bonus.kind.title
        }
        return result
    }

    // MARK: - Ações

    // Apaga o registro diário selecionado do banco de dados. Bônus não se apagam: saem dos dias.
    private func deleteItem(offsets: IndexSet) {
        let items = visibleItems
        for index in offsets {
            if case .daily(let record) = items[index] {
                modelContext.delete(record)
            }
        }
    }

    // Um registro só pode ser editado dentro da janela de edição configurada (30 dias).
    private func canEdit(_ record: DailyRecord) -> Bool {
        CalendarDayStatus(date: record.date).canEdit
    }

    /// Abre a edição de um dia sem registro. O registro só é salvo se o usuário confirmar.
    private func addRecord(on date: Date) {
        let tier = DailyAchievement.level1
        activeSheet = .edit(DailyRecord(
            date: Calendar.current.startOfDay(for: date),
            water: 0, protein: 0, carbs: 0, goodFat: 0, fiber: 0, sleep: 0,
            percent: 0,
            achievementTitle: selectedTheme.name(for: tier, sex: sex),
            achievementEmoji: selectedTheme.emoji(for: tier),
            points: tier.points
        ))
    }

    /// Abre a edição do dia pedido pela notificação. Sem registro (apagado) ou fora do prazo,
    /// fica só o dia escolhido no calendário.
    private func openRequestedEdit() {
        guard let day = router.dayToEdit else { return }
        router.dayToEdit = nil
        let start = Calendar.current.startOfDay(for: day)
        guard let end = Calendar.current.date(byAdding: .day, value: 1, to: start) else { return }
        // Busca direto no banco: a @Query pode ainda não ter o dia que acabou de ser criado.
        let descriptor = FetchDescriptor<DailyRecord>(predicate: #Predicate { $0.date >= start && $0.date < end })
        guard let record = try? modelContext.fetch(descriptor).first, canEdit(record) else { return }
        showBonusInfoSheet = false
        activeSheet = .edit(record)
    }

    private func dailyAchievement(for record: DailyRecord) -> DailyAchievement {
        // Usa o emoji salvo como fonte da verdade pro nível histórico.
        // Isso evita inconsistências quando `percent` é arredondado perto dos limiares.
        return DailyAchievement.from(emoji: record.achievementEmoji)
    }

    // Retorna o início do mês pra qualquer data fornecida.
    private func startOfMonth(for date: Date) -> Date {
        let calendar = Calendar.current
        let components = calendar.dateComponents([.year, .month], from: date)
        return calendar.date(from: components) ?? date
    }

    // Título do mês legível usado acima do calendário customizado.
    private var visibleMonthTitle: String {
        AppDateFormatters.monthYear.string(from: visibleMonthDate)
    }

    // Move o mês visível pelo offset fornecido (ex.: -1 = mês anterior).
    private func changeMonth(by offset: Int) {
        let calendar = Calendar.current
        if let next = calendar.date(byAdding: .month, value: offset, to: visibleMonthDate) {
            visibleMonthDate = startOfMonth(for: next)
        }
    }

    // MARK: - Gráfico por dia da semana (só na lista, com 7+ dias)

    @ViewBuilder
    private var weekdayChartSection: some View {
        if filterMode == .all && records.count >= 7 {
            Section {
                WeekdayAverageChart(
                    averages: WeekdayStats.averages(days: records.map(TrainingDay.init(record:)),
                                                    calendar: StreakBonusCalculator.weekCalendar),
                    accentColor: accentColor
                )
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
            }
        }
    }

    // MARK: - Seção de calendário (extraída pra reuso no layout wide/narrow)

    @ViewBuilder
    private var calendarSection: some View {
        Section {
            if filterMode == .day {
                // Calendário num card próprio (o card já traz fundo e cantos).
                AchievementsCalendarSection(
                    visibleMonthTitle: visibleMonthTitle,
                    visibleMonthDate: visibleMonthDate,
                    selectedDate: $selectedDate,
                    emojiByDay: emojiByDay,
                    tierNameByDay: tierNameByDay,
                    onChangeMonth: { changeMonth(by: $0) }
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets())
            }
        }
    }

    // MARK: - Body

    var body: some View {
        GeometryReader { geo in
            let isWide = geo.size.width >= 700
            Group {
                if isWide {
                    // Wide: cap em 860pt e centralizado.
                    VStack(alignment: .leading, spacing: 0) {
                        if filterMode == .day {
                            // Calendário à esquerda, histórico à direita.
                            HStack(alignment: .top, spacing: 0) {
                                List {
                                    calendarSection
                                }
                                .frame(maxWidth: 400)
                                .listStyle(.insetGrouped)

                                Divider()

                                List {
                                    if visibleItems.isEmpty {
                                        Section {
                                            emptyState
                                        }
                                    } else {
                                        // Section header invisível só pra forçar o mesmo
                                        // inset superior que o calendário tem por causa do
                                        // header da `calendarSection`. Sem isso, no macOS e
                                        // iPhone landscape o `.insetGrouped` deixa a lista
                                        // colada no topo enquanto o calendário tem respiro.
                                        Section {
                                            historySection
                                        } header: {
                                            Color.clear.frame(height: 0)
                                        }
                                    }
                                }
                                .listStyle(.insetGrouped)
                            }
                        } else {
                            // Lista completa: painel único sem coluna de calendário.
                            List {
                                weekdayChartSection
                                calendarSection

                                if visibleItems.isEmpty {
                                    Section {
                                        emptyState
                                    }
                                } else {
                                    historySection
                                }
                            }
                            .listStyle(.insetGrouped)
                        }
                    }
                    .frame(maxWidth: 860)
                    .frame(maxWidth: .infinity)
                } else {
                    // Narrow (iPhone portrait): uma List só pros dois modos. Trocar entre duas Lists fazia o
                    // topo da sheet piscar (a barra perde o scroll que acompanha e redesenha o efeito de borda),
                    // então o calendário e as linhas entram e saem dentro da mesma List.
                    narrowList
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Fundo cinza por toda a viewport, sem isso, no modo wide, as
            // margens fora do cap de 860pt ficam brancas em light mode.
            .background(Color(.systemGroupedBackground))
        }
        // Sem título na barra: o botão de troca muda de largura (Lista ↔ Calendário) e o título centralizado
        // deslizava junto. O nome da página fica no botão de troféu da Hoje.
        // Troca calendário ↔ lista (como o botão lista/grade da Hoje), com ícone e texto.
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                filterModeButton
            }
        }
        .onAppear {
            filterMode = FilterMode(rawValue: requestedFilterMode) ?? .day
            requestedFilterMode = FilterMode.day.rawValue
            selectedDate = Date(timeIntervalSince1970: storedSelectedDateTimestamp)
            visibleMonthDate = startOfMonth(for: selectedDate)
            openRequestedEdit()
        }
        .onChange(of: router.dayToEdit) { openRequestedEdit() }
        .onChange(of: selectedDate) { _, newValue in
            storedSelectedDateTimestamp = newValue.timeIntervalSince1970
            visibleMonthDate = startOfMonth(for: newValue)
        }
        // Deep-link da notificação de Conquista, força filtro "dia" na data
        // que veio no userInfo (data real da conquista); cai pra hoje se ausente.
        .onReceive(NotificationCenter.default.publisher(for: .gaAchievementsShowToday)) { note in
            let target: Date
            if let ts = note.userInfo?["achievementDate"] as? Double {
                target = Date(timeIntervalSince1970: ts)
            } else {
                target = Date()
            }
            filterMode = .day
            selectedDate = target
            visibleMonthDate = startOfMonth(for: target)
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .view(let record):
                NavigationStack {
                    RecordDetailView(
                        canEdit: canEdit(record),
                        onEdit: {
                            activeSheet = .edit(record)
                        },
                        record: record
                    )
                }
            case .edit(let record):
                EditTodayView(record: record)
            }
        }
        .sheet(isPresented: $showBonusInfoSheet) {
            NavigationStack {
                StreakBonusInfoView(isSheet: true)
            }
        }
    }

    /// Mensagem de quando não há nada pra mostrar: no calendário depende do dia escolhido.
    private var emptyState: some View {
        AchievementsEmptyState(
            accentColor: accentColor,
            status: filterMode == .day ? CalendarDayStatus(date: selectedDate) : .today,
            onAdd: { addRecord(on: selectedDate) }
        )
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
    }

    /// List do iPhone em retrato (calendário + dia escolhido, ou todos os dias).
    private var narrowList: some View {
        List {
            weekdayChartSection
            calendarSection

            if visibleItems.isEmpty {
                Section {
                    emptyState
                }
                // Mais perto do calendário, pra caber na sheet baixa do iPad.
                .listSectionSpacing(12)
            } else {
                historySection
            }
        }
        // Sem fundo próprio: o cinza vem de fora, igual ao layout largo.
        .scrollContentBackground(.hidden)
    }

    // MARK: - Botão calendário ↔ lista

    /// Mostra o modo pra onde vai: no calendário, "Lista"; na lista, "Calendário".
    private var filterModeButton: some View {
        let next: FilterMode = filterMode == .day ? .all : .day
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.5, dampingFraction: 0.85)) {
                filterMode = next
            }
        } label: {
            // HStack em vez de Label: na barra o Label vira só ícone.
            HStack(spacing: 6) {
                Image(systemName: next == .all ? "list.bullet" : "calendar")
                    .contentTransition(.symbolEffect(.replace))
                Text(String(localized: next == .all ? "achievements.filter.list" : "achievements.filter.calendar",
                            bundle: .gymNutshellCore))
            }
        }
    }

    // MARK: - Seção de histórico (extraída pra reuso no layout wide/narrow)

    @ViewBuilder
    private var historySection: some View {
        ForEach(visibleItems) { item in
            switch item {
            case .daily(let record):
                let achievement = dailyAchievement(for: record)
                HistoryDailyRow(
                    record: record,
                    tierName: selectedTheme.name(for: achievement, sex: sex),
                    tierEmoji: selectedTheme.emoji(for: achievement),
                    canEdit: canEdit(record),
                    onTap: { activeSheet = .view(record) },
                    onEdit: { activeSheet = .edit(record) }
                )
            case .bonus(let bonus):
                HistoryBonusRow(bonus: bonus, onTap: { showBonusInfoSheet = true })
                    .deleteDisabled(true)
            }
        }
        .onDelete { offsets in
            deleteItem(offsets: offsets)
        }
    }
}

#Preview {
    AchievementsView()
        .environment(AppRouter())
        .modelContainer(for: DailyRecord.self, inMemory: true)
}
