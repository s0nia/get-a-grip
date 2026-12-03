// SPDX-License-Identifier: MPL-2.0
// Original contributions Copyright 2026 Nuri Bruner.

import SwiftData
import StoreKit
import SwiftUI

/// The ritual front door — the screen Nuri sees every single day, twice.
///
/// What you do today is the first thing on screen and one tap from starting; there is
/// no library to assemble. The card's plan row opens a preparation overview; its Edit
/// action and the card menu lead to the builder.
///
/// No footer disclaimer: nothing here is legally load-bearing. The Tindeq
/// non-affiliation line lives in Settings › About.
struct TodayView: View {
    var onShowHistory: () -> Void = {}
    /// Sorted the same way as `TemplateStore`, so the two never disagree about which
    /// routine is primary. The `id` tiebreak lives in `ordered` because `UUID` is not
    /// `Comparable` for a `SortDescriptor` — and without it, two devices that both reorder
    /// produce duplicate `sortIndex` values over CloudKit and render in opposite orders.
    @Query(sort: [SortDescriptor(\SessionTemplate.sortIndex),
                  SortDescriptor(\SessionTemplate.createdAt)])
    private var routines: [SessionTemplate]

    @Environment(DeviceStore.self) private var device
    @Environment(TemplateStore.self) private var templates
    @Environment(SettingsStore.self) private var settings
    @Environment(\.requestReview) private var requestReview
    @State private var sessionSavesSeen = 0
    @Environment(DayClock.self) private var clock
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var chosenRoutineID: UUID?
    @State private var chosenOnDay: DayStamp?
    @State private var builder: BuilderMode?
    @State private var overview: RoutineOverviewRequest?
    @State private var pendingOverviewEditID: UUID?

    @State private var running: SessionTemplate?
    /// The live gauge as a full-screen cover. Some people use the gauge and no routine
    /// at all (2026-09-20), so it is one tap from Today, like History's and Maxes' doors.
    @State private var showingGauge = false
    /// Whether the presented session was started without a gauge. Not part of the
    /// routine (the same routine runs both ways), so it rides alongside `running`.
    @State private var runningTimerOnly = false
    @State private var startTick = 0
    @State private var undoTick = 0
    @State private var loggingSession = false
    /// FROZEN at tap time — see `RoutineShareRequest` — so a swipe, edit or CloudKit merge
    /// cannot change the code under a camera pointed at it.
    @State private var shareRequest: RoutineShareRequest?
    @State private var shareFailed = false
    @State private var scanningRoutine = false
    @State private var scannedRoutine: String?
    /// "Create with AI": the sheet is up, and the routine it read, held until it has gone.
    @State private var creatingWithAI = false
    @State private var agentReading: AgentRoutine.Reading?
    /// "Edit before adding": the import to open in the builder once its preview is gone.
    @State private var importToEdit: RoutineDraft?
    /// The scanned routine ON SCREEN, claimed from the store's inbox by
    /// `drainImportInbox()`. Here, not in `RootTabView` where the link arrives, because
    /// this view owns every presentation a scan can collide with: presenting from the root
    /// over the builder or runner cover tore the cover down (a session died unlogged, a
    /// dirty builder lost its edits).
    @State private var importPreview: ImportRequest?
    @State private var importError: String?
    /// The category name being typed — for a new category (and the routine it is for),
    /// or a rename of an existing one — and the text field's contents.
    @State private var categoryPrompt: CategoryPrompt?
    @State private var categoryText = ""
    /// Search: the field is open, what is typed in it, and its keyboard focus.
    @State private var searching = false
    @State private var searchText = ""
    @FocusState private var searchFocused: Bool
    /// Where the search field sits on screen, so a tap anywhere else can close it.
    @State private var searchFieldFrame: CGRect = .zero
    /// Reordering categories: the routines fold away and each category is one row to
    /// drag. `arrangeOrder` is the rows' order (`TodaySections.Section.id`s).
    @State private var arranging = false
    @State private var arrangeOrder: [String] = []
    @State private var draggedSection: String?
    @State private var dragOffset: CGFloat = 0
    @State private var arrangeRowStep: CGFloat = 72
    /// How far the dragged row has already moved by swapping places.
    @State private var dragConsumed: CGFloat = 0
    @Namespace private var zoom

    /// Nothing this view presents is up or about to be.
    private var canPresentImport: Bool {
        builder == nil && running == nil
            && overview == nil && pendingOverviewEditID == nil
            && !loggingSession && shareRequest == nil && !scanningRoutine && !creatingWithAI
            && !showingGauge && importPreview == nil && importError == nil
            && categoryPrompt == nil
    }

    /// The single door from the store's inbox to the screen, called on arrival and from
    /// every presentation's `onDismiss`.
    /// Once, on Today, after the fifth saved session has closed — see `ReviewRequestPolicy`.
    /// Decided HERE, not in the summary: the settled screen, a beat after the cover is gone,
    /// never from a tap (it may show nothing). Read off the store's save counter, so a
    /// discarded session never counts.
    private func askForReviewIfDue() {
        guard templates.sessionsSavedThisLaunch > sessionSavesSeen else { return }
        sessionSavesSeen = templates.sessionsSavedThisLaunch
        guard ReviewRequestPolicy.shouldAsk(hangSessionsLogged: templates.hangSessionCount(),
                                            alreadyAsked: settings.reviewRequested) else { return }
        settings.reviewRequested = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            requestReview()
        }
    }

    private func drainImportInbox() {
        guard canPresentImport else { return }
        if let message = templates.claimPendingImportError() {
            importError = message
        } else if let request = templates.claimPendingImportRequest() {
            importPreview = ImportRequest(draft: request.draft, origin: request.origin)
        }
    }

    var body: some View {
        // Folded ONCE per evaluation and handed down — see `TodaySelection`.
        let deck = makeDeck()
        // 12 rather than the house 22: four blocks that must fit under a large
        // title without scrolling, and the gaps were the easiest points to find.
        ScreenScaffold(title: String(localized: "Today"), subtitle: dateLine, spacing: 12,
                       fitsOnePage: true, gridsOnWideScreens: true,
                       titleDisplayMode: .inlineLarge,
                       onTap: searchTapHandler) {
            header(deck)
                .staggerIn(0)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        GaugeToolbarButton { showingGauge = true }
                    }
                    // Once a routine exists, making another is a corner door, not a card:
                    // it never weighs the same as the routines (Sonia, 2026-12-01). With
                    // no routine the empty card offers all three ways in itself.
                    if !deck.ordered.isEmpty {
                        ToolbarItem(placement: .topBarTrailing) { searchButton }
                        ToolbarItem(placement: .topBarTrailing) { addRoutineMenu }
                    }
                }

            if searching, !arranging, !deck.ordered.isEmpty {
                searchField
                    .transition(.opacity)
            }

            Group {
                if deck.ordered.isEmpty {
                    emptyCard
                } else if arranging {
                    categoryArranger(deck)
                } else if sizeClass == .regular {
                    // A wide window shows the routines SIDE BY SIDE as full cards.
                    routineGrid(deck)
                } else {
                    routineRows(deck)
                }
            }

            // Motion.state: routines appearing is a state change nobody flicked, so no bounce.
            .animation(Motion.state(reduceMotion), value: deck.ordered.count)
            .staggerIn(1)

            if isFiltering, visibleCards(deck).isEmpty {
                Text("No routines match “\(searchText)”.")
                    .font(.system(.footnote))
                    .foregroundStyle(Ink.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 4)
            }

            // With no routine there is no ritual for the strip to describe. On a regular-
            // width window the strip is a cell of the routine grid.
            // Hidden while a search narrows the list: the strip is not a routine.
            if !deck.ordered.isEmpty, sizeClass != .regular, !isFiltering, !arranging {
                consistencyCard.staggerIn(2)
            }
        }
        // The builder is FULL SCREEN, not a sheet: a sheet's top edge sits ~50 pt below
        // the Dynamic Island, which the grip panel must reach, and the builder needs the
        // 50 pt. A COVER and never a push: nothing touches SwiftData until Save, so
        // Cancel IS undo and a back chevron would promise save-as-you-go.
        .sheet(item: $overview, onDismiss: {
            // Let the sheet finish dismissing before presenting the editor. A queued
            // import waits for the edit, as it waits for a runner.
            if let id = pendingOverviewEditID {
                pendingOverviewEditID = nil
                if ordered.contains(where: { $0.id == id }) { builder = .edit(id) }
            }
            drainImportInbox()
        }) { request in
            RoutineOverviewSheet(request: request, onEdit: {
                pendingOverviewEditID = request.id
                overview = nil
            }, onClose: { overview = nil })
        }
        .fullScreenCover(item: $builder,
                         onDismiss: { drainImportInbox() }) { mode in
            // Closing is OURS: the builder must not read `@Environment(\.dismiss)`, which
            // re-ran its whole document on every keystroke. See `BuilderDocument`.
            RoutineBuilderView(mode: mode, onClose: { builder = nil }) { routineID in
                // Whatever the builder just produced is what you meant to be looking at.
                chosenRoutineID = routineID
                chosenOnDay = clock.today
            }
            .navigationTransition(.zoom(sourceID: mode.zoomID, in: zoom))
        }
        .fullScreenCover(item: $running, onDismiss: { drainImportInbox(); askForReviewIfDue() }) { routine in
            RunnerView(template: routine, timerOnly: runningTimerOnly)
                .onAppear { templates.noteSessionStarted(routine) }
        }
        // A COVER, like the runner, not a push: the phone is on a bench and the graph
        // wants the whole screen. Its own stack, for the inline title and Done.
        .fullScreenCover(isPresented: $showingGauge, onDismiss: { drainImportInbox() }) {
            NavigationStack { GaugeView(presentedAsCover: true) }
        }
        #if DEBUG
        // `initial: true`: the routine list is a `@Query`, unknowable on the first frame,
        // so `onAppear` would find no routine to open or start.
        .onChange(of: deck.ordered.count, initial: true) { _, _ in
            // Headless verification: `-previewBuilder` opens the first routine's editor
            // (`simctl` cannot tap).
            if ProcessInfo.processInfo.arguments.contains("-previewBuilder"),
               builder == nil, let first = ordered.first {
                builder = .edit(first.id)
            }
            // `-previewBuilderNew`: the create door (a new routine), for headless screenshots.
            if ProcessInfo.processInfo.arguments.contains("-previewBuilderNew"), builder == nil {
                builder = ordered.isEmpty ? .firstRun : .addAnother
            }
            // `-startFirstRoutine`: the "Connect and start" tap for a headless run; with
            // `-mockDevice`, a whole measured session through the real store and runner.
            if ProcessInfo.processInfo.arguments.contains("-startFirstRoutine"),
               running == nil, let first = ordered.first {
                start(first)
            }
        }
        #endif
        .sheet(isPresented: $loggingSession, onDismiss: { drainImportInbox() }) {
            SessionLogSheet(onClose: { loggingSession = false })
        }
        .sheet(item: $shareRequest, onDismiss: { drainImportInbox() }) { request in
            RoutineShareSheet(request: request) { shareRequest = nil }
        }
        .sheet(isPresented: $creatingWithAI, onDismiss: {
            // Same hand-off as a scan: into the inbox once this sheet is gone, so the
            // preview never stacks on top of it.
            if let reading = agentReading {
                agentReading = nil
                templates.receiveAgentRoutine(reading)
            }
            drainImportInbox()
        }) {
            AgentRoutineSheet(onRoutine: { reading in
                agentReading = reading
                creatingWithAI = false
            }, onClose: { creatingWithAI = false })
        }
        .sheet(isPresented: $scanningRoutine, onDismiss: {
            // Route only after the camera sheet has dismissed; the inbox owns
            // validation, errors and the preview.
            if let raw = scannedRoutine {
                scannedRoutine = nil
                if let url = URL(string: raw) {
                    templates.receiveShareLink(url)
                } else {
                    importError = String(localized: "This link isn't a routine from Get a Grip.")
                }
            }
            drainImportInbox()
        }) {
            RoutineScannerSheet(onScanned: { raw in
                scannedRoutine = raw
                scanningRoutine = false
            }, onClose: { scanningRoutine = false })
        }
        // Fires when a routine cannot become a WORKING code (no pulls, or past the
        // 50-set import ceiling). Rare — which is why a silent no-op would read as a
        // missed tap.
        .alert("Couldn't share", isPresented: $shareFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Couldn't build a share code for this routine.")
        }
        // The import inbox's two outlets. Every presentation above drains again on
        // dismissal, so a scan that landed mid-cover appears once the screen is free.
        .sheet(item: $importPreview, onDismiss: {
            // The builder opens only once the preview has gone, never stacked on it.
            if let draft = importToEdit {
                importToEdit = nil
                builder = .importing(draft)
            } else {
                drainImportInbox()
            }
        }) { request in
            RoutineImportSheet(draft: request.draft, origin: request.origin, onEdit: { draft in
                importToEdit = draft
                importPreview = nil
            })
        }
        // Non-constant binding, same reason as the saveError alert in RootTabView; the
        // setter drains so an import queued behind the error appears once it is read.
        .alert("Couldn't import",
               isPresented: Binding(get: { importError != nil },
                                    set: { if !$0 { importError = nil; drainImportInbox() } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
        .onChange(of: templates.pendingImport) { _, incoming in
            if incoming != nil { drainImportInbox() }
        }
        .onChange(of: templates.pendingImportError) { _, incoming in
            if incoming != nil { drainImportInbox() }
        }
        // A cold-launch link can land before the observers above exist; sweep it.
        .onAppear { drainImportInbox() }
        .safeAreaInset(edge: .bottom) { undoBar }
        .sensoryFeedback(.impact(weight: .medium, intensity: 0.7), trigger: startTick)
        .sensoryFeedback(.success, trigger: undoTick)
        .alert(categoryPromptTitle, isPresented: Binding(
            get: { categoryPrompt != nil },
            set: { if !$0 { categoryPrompt = nil } })) {
            TextField("Category name", text: $categoryText)
            Button("Cancel", role: .cancel) { categoryPrompt = nil }
            Button("Save") { commitCategoryPrompt() }
        }
        .onChange(of: scenePhase) { _, phase in
            // A new day always re-asserts `upNext` — "what meets you every time you
            // open the app". (Within a day, becoming active refreshes which routine is
            // calling, so answering a reminder lands on the routine that sent it.)
            guard phase == .active, chosenOnDay != clock.today else { return }
            chosenRoutineID = nil
            chosenOnDay = nil
        }
    }

    // MARK: - Header

    /// The chip and the reminder time share a row while both fit on one line each; when
    /// they cannot, they STACK, rather than the row squeezing the chip into a circle that
    /// hyphenates "Not con- nected" (accessibility3 on a 17 Pro) or a tall pill beside the
    /// time (accessibility-medium on a 13 mini), both measured 2026-10-31. Width-only, on
    /// one row, so the page-level `ViewThatFits` trap (the large-title proposal) does not
    /// apply.
    private func header(_ deck: Deck) -> some View {
        let next = deck.selectedSummary?.nextReminder
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                DeviceChip(titleOnOneLine: true)
                Spacer(minLength: 8)
                reminderLabel(next)
            }
            VStack(alignment: .leading, spacing: 6) {
                DeviceChip()
                reminderLabel(next)
            }
        }
        // Room under the date line, matched by the first category header sitting a
        // little higher, so the chip has the same air above and below (Sonia, 2026-12-02).
        .padding(.top, 6)
    }

    @ViewBuilder
    private func reminderLabel(_ next: ReminderTime?) -> some View {
        if let next {
            Label(next.displayText(), systemImage: "bell")
                .font(.system(.footnote))
                .monospacedDigit()
                .foregroundStyle(Ink.tertiary)
                // "19:30" is fine to read and too terse to hear.
                .accessibilityLabel("Next reminder at \(next.displayText())")
        }
    }

    /// "Monday 3 August" — a daily-ritual screen says what day it is. Read off `DayClock`,
    /// not `Date.now`, so it re-renders when the day rolls under an open phone.
    private var dateLine: String {
        clock.today.date().formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    // MARK: - The routines

    /// Size CLASS, never the idiom: an iPad in Slide Over is a phone and gets the rows.
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// Accessibility sizes put the full card back in place of the slim row.
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The regular-width layout: the same cards, the strip and the ghost, two wide where
    /// the window allows. No pin and no settle — every routine is on screen, and the
    /// up-next border still says which one Today opens on.
    ///
    /// **The strip is a CELL, after the routines and before the ghost** (2026-10-31). An
    /// unfolded iPhone Duo is 669 × 951 pt: with 280 pt as the grid's minimum the cards go
    /// two to a row at ≈303, and one routine stands beside its strip — `[routine | strip]
    /// [new]`, two routines `[A | B] [strip | new]` — on one page. Below the grid, the strip
    /// was a 629 pt band under a half-empty row, and on a 13-inch iPad a 1080 pt one. A
    /// deck-beside-the-strip variant was built and measured first: one 275 pt card and a
    /// strip, with the lower half of the screen empty — a phone layout in a bigger frame,
    /// which is the complaint this screen is answering. Reading order stays the phone's:
    /// what you do, how it went, make another.
    ///
    /// With categories, each gets a header and a grid of its own, and the strip and the
    /// ghost close the page in a last grid.
    @ViewBuilder private func routineGrid(_ deck: Deck) -> some View {
        let sections = placedSections(visibleCards(deck))
        if TodaySections.showsHeaders(sections) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                    sectionHeader(section.name, first: index == 0, deck: deck)
                    CardGrid {
                        ForEach(section.items) { card in routineCard(card, deck: deck) }
                    }
                }
                if !isFiltering {
                    CardGrid {
                        consistencyCard
                        newRoutineGhost
                    }
                    .padding(.top, 8)
                }
            }
        } else {
            CardGrid {
                ForEach(visibleCards(deck)) { card in
                    routineCard(card, deck: deck)
                }
                if !isFiltering {
                    consistencyCard
                    newRoutineGhost
                }
            }
        }
    }

    private var consistencyCard: some View {
        ConsistencyCard(days: templates.consistency, onShowHistory: onShowHistory)
    }

    /// A phone's routines, stacked as SLIM ROWS so several share one screen and none
    /// needs a sideways swipe (Sonia, 2026-12-01). This replaced a paged deck that showed
    /// one card at a time with the next peeking from the edge: its accepted cost — sibling
    /// names needed a swipe — was the complaint. At accessibility text sizes each routine
    /// is the full card again, which is tuned for big type; the screen already scrolls.
    /// No pin and no settle, as on the regular-width grid: the up-next border still says
    /// which routine Today opens on.
    ///
    /// Grouped under the climber's categories — see `TodaySections`. No header at all
    /// until a routine has a category.
    private func routineRows(_ deck: Deck) -> some View {
        let sections = placedSections(visibleCards(deck))
        let headed = TodaySections.showsHeaders(sections)
        let density: RoutineCard.Density = typeSize.isAccessibilitySize ? .regular : .compact
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                if headed { sectionHeader(section.name, first: index == 0, deck: deck) }
                ForEach(section.items) { card in
                    routineCard(card, deck: deck, density: density)
                }
            }
        }
    }

    /// A category's name, with Rename and Remove behind its own ⋯. The routines with no
    /// category are headed "Other", which has nothing to rename.
    private func sectionHeader(_ name: String?, first: Bool, deck: Deck) -> some View {
        HStack(spacing: 8) {
            CapsLabel(name ?? String(localized: "Other"))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let name {
                Menu {
                    Button { beginArranging(deck) } label: {
                        Label("Reorder categories", systemImage: "arrow.up.arrow.down")
                    }
                    Button {
                        categoryText = name
                        categoryPrompt = .rename(name)
                    } label: {
                        Label("Rename…", systemImage: "pencil")
                    }
                    // Not destructive: the routines stay, they just have no category.
                    Button {
                        withAnimation(Motion.state(reduceMotion)) { templates.removeCategory(name) }
                    } label: {
                        Label("Remove category", systemImage: "folder.badge.minus")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(.footnote, weight: .semibold))
                        .foregroundStyle(Ink.tertiary)
                        .frame(width: 44, height: 32)
                        .contentShape(.rect)
                }
                .accessibilityLabel(String(localized: "Category options"))
            }
        }
        .padding(.leading, 4)
        .padding(.top, first ? -8 : 10)
        .frame(minHeight: 32)
        .contentShape(.rect)
        // Holding a header folds the routines away to reorder the categories.
        .onLongPressGesture(minimumDuration: 0.4) { beginArranging(deck) }
        .accessibilityAction(named: Text("Reorder categories")) { beginArranging(deck) }
        .accessibilityIdentifier("today.category.header")
    }

    // MARK: - Reordering categories

    /// Today's sections, each placed where the climber put its category.
    private func placedSections(_ cards: [Deck.Card]) -> [TodaySections.Section<Deck.Card>] {
        TodaySections.sections(cards, category: { $0.routine.categoryName },
                               rank: { $0.routine.sortIndex })
    }

    private func beginArranging(_ deck: Deck) {
        if searching { closeSearch() }
        arrangeOrder = placedSections(deck.cards).map(\.id)
        withAnimation(Motion.state(reduceMotion)) { arranging = true }
    }

    private func finishArranging() {
        draggedSection = nil
        dragOffset = 0
        withAnimation(Motion.state(reduceMotion)) { arranging = false }
    }

    /// One slim row per category, dragged to reorder. Each drop is saved at once; Done
    /// brings the routines back.
    private func categoryArranger(_ deck: Deck) -> some View {
        let sections = Dictionary(placedSections(deck.cards).map { ($0.id, $0) }) { a, _ in a }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                CapsLabel(String(localized: "Reorder categories"))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button("Done", action: finishArranging)
                    .font(.system(.subheadline, weight: .semibold))
                    .tint(Accent.graphite)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("today.arrange.done")
            }
            .padding(.leading, 4)
            ForEach(arrangeOrder, id: \.self) { id in
                if let section = sections[id] { arrangeRow(section) }
            }
        }
        .sensoryFeedback(.selection, trigger: arrangeOrder)
        .sensoryFeedback(.impact(weight: .light), trigger: arranging)
    }

    private func arrangeRow(_ section: TodaySections.Section<Deck.Card>) -> some View {
        let id = section.id
        let dragged = draggedSection == id
        let index = arrangeOrder.firstIndex(of: id) ?? 0
        return MaterialCard(verticalPadding: 12, surface: .flat) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: section.name ?? String(localized: "Other"))
                        .font(.system(.headline, weight: .semibold))
                        .foregroundStyle(Ink.primary)
                    Text(section.items.map(\.summary.name).formatted(.list(type: .and)))
                        .font(.system(.footnote))
                        .foregroundStyle(Ink.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "line.3.horizontal")
                    .font(.system(.body, weight: .semibold))
                    .foregroundStyle(Ink.tertiary)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { arrangeRowStep = $0 + 8 }
        .scaleEffect(dragged && !reduceMotion ? 1.02 : 1)
        .shadow(color: .black.opacity(dragged ? 0.12 : 0), radius: 10, y: 4)
        .offset(y: dragged ? dragOffset : 0)
        .zIndex(dragged ? 1 : 0)
        .contentShape(.rect)
        .highPriorityGesture(
            DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { dragChanged(id, translation: $0.translation.height) }
                .onEnded { _ in dragEnded() })
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Drag to reorder."))
        .accessibilityAction(named: Text("Move up")) { moveSection(id, to: index - 1) }
        .accessibilityAction(named: Text("Move down")) { moveSection(id, to: index + 1) }
        .accessibilityIdentifier("today.arrange.row")
    }

    /// The dragged row follows the finger; passing half a neighbour swaps the two, and the
    /// offset gives back the step the row just moved so it stays under the finger.
    private func dragChanged(_ id: String, translation: CGFloat) {
        if draggedSection != id {
            draggedSection = id
            dragConsumed = 0
        }
        var offset = translation - dragConsumed
        guard var index = arrangeOrder.firstIndex(of: id) else { return }
        let step = max(arrangeRowStep, 1)
        while offset > step / 2, index < arrangeOrder.count - 1 {
            withAnimation(Motion.state(reduceMotion)) { arrangeOrder.swapAt(index, index + 1) }
            index += 1
            dragConsumed += step
            offset -= step
        }
        while offset < -step / 2, index > 0 {
            withAnimation(Motion.state(reduceMotion)) { arrangeOrder.swapAt(index, index - 1) }
            index -= 1
            dragConsumed -= step
            offset += step
        }
        dragOffset = offset
    }

    private func dragEnded() {
        withAnimation(Motion.momentum(reduceMotion)) {
            dragOffset = 0
            draggedSection = nil
        }
        dragConsumed = 0
        templates.arrangeCategories(arrangeOrder)
    }

    /// VoiceOver's Move up / Move down.
    private func moveSection(_ id: String, to target: Int) {
        guard let index = arrangeOrder.firstIndex(of: id),
              arrangeOrder.indices.contains(target) else { return }
        withAnimation(Motion.state(reduceMotion)) { arrangeOrder.swapAt(index, target) }
        templates.arrangeCategories(arrangeOrder)
    }

    // MARK: - Search

    /// A search with something typed in it.
    private var isFiltering: Bool {
        searching && !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The routines on screen: every one, or those whose name or category matches.
    private func visibleCards(_ deck: Deck) -> [Deck.Card] {
        guard isFiltering else { return deck.cards }
        return TodaySections.matching(deck.cards, query: searchText) {
            [$0.summary.name, $0.routine.categoryName]
        }
    }

    private var searchButton: some View {
        Button {
            if searching { closeSearch() } else {
                if arranging { finishArranging() }
                withAnimation(Motion.state(reduceMotion)) { searching = true }
            }
        } label: {
            Label("Search routines", systemImage: "magnifyingglass")
        }
        .labelStyle(.iconOnly)
        .tint(Accent.graphite)
        .accessibilityIdentifier("today.search")
    }

    /// Opens focused, so the keyboard is up at once; the cross clears and closes it.
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(.subheadline, weight: .medium))
                .foregroundStyle(Ink.tertiary)
                .accessibilityHidden(true)
            TextField("Search routines", text: $searchText)
                .font(.system(.body))
                .focused($searchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityIdentifier("today.search.field")
            Button(action: closeSearch) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(.body))
                    .foregroundStyle(Ink.tertiary)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(PressFeedbackButtonStyle())
            .accessibilityLabel(String(localized: "Close search"))
        }
        .padding(.leading, 14)
        .frame(minHeight: 44)
        .background(Color.adaptive(Color(hex: "FFFFFF"), Color(hex: "343A44")), in: .capsule)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
            searchFieldFrame = $0
        }
        .onAppear { searchFocused = true }
    }

    /// Only while the search is open does a tap on the page mean anything.
    private var searchTapHandler: ((CGPoint) -> Void)? {
        guard searching else { return nil }
        return { tapOutsideSearch($0) }
    }

    /// A tap off the field closes an empty search. With something typed it only lowers
    /// the keyboard, so the matches stay on screen to pick from.
    private func tapOutsideSearch(_ location: CGPoint) {
        guard !searchFieldFrame.contains(location) else { return }
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            closeSearch()
        } else {
            searchFocused = false
        }
    }

    private func closeSearch() {
        searchFocused = false
        withAnimation(Motion.state(reduceMotion)) {
            searching = false
            searchText = ""
        }
    }

    private enum CategoryPrompt: Equatable {
        case new(routineID: UUID)
        case rename(String)
    }

    private var categoryPromptTitle: String {
        switch categoryPrompt {
        case .rename: String(localized: "Rename category")
        default: String(localized: "New category")
        }
    }

    /// An empty name does nothing: a new category needs a name, and emptying a rename
    /// is not how a category is removed.
    private func commitCategoryPrompt() {
        let text = categoryText
        let prompt = categoryPrompt
        categoryPrompt = nil
        guard !TemplateStore.cleanedCategoryName(text).isEmpty else { return }
        withAnimation(Motion.state(reduceMotion)) {
            switch prompt {
            case .new(let id):
                if let routine = ordered.first(where: { $0.id == id }) {
                    templates.setCategory(text, for: routine)
                }
            case .rename(let old):
                templates.renameCategory(old, to: text)
            case nil:
                break
            }
        }
    }

    /// The iPad grid's last cell. NOT a `MaterialCard`: a hairline outline reads as
    /// "provisional", like an unselected chip — a routine that could exist, next to ones
    /// that do. A phone has the toolbar's `+` instead (`addRoutineMenu`).
    private var newRoutineGhost: some View {
        VStack(spacing: 12) {
            Button { builder = .addAnother } label: {
                VStack(spacing: 10) {
                    Image(systemName: "plus")
                        .font(.system(.title2, weight: .medium))
                        .foregroundStyle(Ink.secondary)
                    Text("New routine")
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(Ink.primary)
                    Text("For rest days, max days and more.")
                        .font(.system(.footnote))
                        .foregroundStyle(Ink.tertiary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.vertical, 12)
                .contentShape(RoundedRectangle(cornerRadius: Metrics.radiusCard, style: .continuous))
            }
            .buttonStyle(PressFeedbackButtonStyle())
            .accessibilityLabel("New routine")
            .accessibilityHint("Opens the routine builder.")
            .matchedTransitionSource(id: BuilderMode.addAnother.zoomID, in: zoom)
            otherWaysIn
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: Metrics.radiusCard, style: .continuous)
                .strokeBorder(Ink.tertiary.opacity(0.35), lineWidth: 1)
        )
    }

    /// The three ways a routine arrives, and logging a session done without a routine
    /// (a climb, or hangs away from the gauge), behind one `+`. Plain `Label`s: a menu.
    private var addRoutineMenu: some View {
        Menu {
            Button { loggingSession = true } label: {
                Label("Log a session", image: "glyph.log")
            }
            .accessibilityLabel(String(localized: "Log a climb or hangs without the gauge"))
            .accessibilityIdentifier("today.log")
            Divider()
            Button { builder = .addAnother } label: {
                Label("New routine", systemImage: "plus")
            }
            Button { scanningRoutine = true } label: {
                Label("Scan a routine", systemImage: "qrcode.viewfinder")
            }
            Button { creatingWithAI = true } label: {
                Label("Create with AI", systemImage: "sparkles")
            }
        } label: {
            Label("Add", systemImage: "plus")
        }
        .labelStyle(.iconOnly)
        .tint(Accent.graphite)
        .accessibilityIdentifier("today.add")
    }

    /// The two other ways a routine arrives, as quiet secondary actions under the one that
    /// builds it (the scan action hierarchy rule): side by side, stacked when big text
    /// will not fit them on one row.
    private var otherWaysIn: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                scanRoutineButton
                createWithAIButton
            }
            VStack(spacing: 0) {
                scanRoutineButton
                createWithAIButton
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var scanRoutineButton: some View {
        quietAction(String(localized: "Scan a routine"), systemImage: "qrcode.viewfinder") {
            scanningRoutine = true
        }
    }

    private var createWithAIButton: some View {
        quietAction(String(localized: "Create with AI"), systemImage: "sparkles") {
            creatingWithAI = true
        }
        .accessibilityIdentifier("today.createWithAI")
    }

    private func quietAction(_ title: String, systemImage: String,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(.footnote, weight: .medium))
                .foregroundStyle(Ink.secondary)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(PressFeedbackButtonStyle())
    }

    // MARK: - Cards

    /// VALUE-COMPARED (`.equatable()`): with eleven closures the card never compared equal,
    /// so every Today render re-ran every card's body. See `RoutineCard.==`.
    private func routineCard(_ card: Deck.Card, deck: Deck,
                             density: RoutineCard.Density = .regular) -> some View {
        let routine = card.routine
        return RoutineCard(
            summary: card.summary,
            completionText: templates.completionText(routine),
            // Only where there are siblings to distinguish.
            isUpNext: deck.ordered.count > 1 && routine.id == deck.upNextID,
            deviceState: device.state,
            battery: device.batteryFraction,
            density: density,
            category: routine.categoryName,
            categories: deck.categories,
            onStart: { start(routine) },
            onStartTimerOnly: { start(routine, timerOnly: true) },
            onEdit: { builder = .edit(routine.id) },
            onOverview: {
                overview = RoutineOverviewRequest(id: routine.id, plan: routine.plan,
                                                  summary: templates.summary(for: routine))
            },
            onDuplicate: { _ = templates.duplicate(routine) },
            onShare: { share(routine) },
            // Zooms out of the "New routine" card; from the menu there is no source on
            // screen and it degrades to the standard presentation.
            onNew: { builder = .addAnother },
            onMakePrimary: { templates.makePrimary(routine) },
            onDelete: { _ = templates.delete(routine) },
            onSetCategory: { name in
                withAnimation(Motion.state(reduceMotion)) { templates.setCategory(name, for: routine) }
            },
            onNewCategory: {
                categoryText = ""
                categoryPrompt = .new(routineID: routine.id)
            }
        )
        .equatable()
        .matchedTransitionSource(id: routine.id.uuidString, in: zoom)
    }

    /// Exactly ONE button. The builder opens BLANK (Nuri, 2026-08-10 and 2026-08-19), so the
    /// line under the heading promises that and nothing more. It once described a six-set
    /// prefill and kept saying so for a month after the prefill left, through the 1.0.3
    /// App Store build. Copy that describes a mechanism has to move with the mechanism.
    private var emptyCard: some View {
        MaterialCard {
            VStack(alignment: .leading, spacing: 12) {
                CapsLabel(String(localized: "YOUR ROUTINE"))

                FingerGlyph(fingers: .four, position: .halfCrimp, dot: 12, gap: 6,
                            tint: Ink.tertiary.opacity(0.55))
                    .accessibilityHidden(true)

                Text("Build your hang routine")
                    .font(.system(.title3, weight: .semibold))
                    .foregroundStyle(Ink.primary)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Name it, add your grips and timing, and set reminders.")
                    .font(.system(.footnote, weight: .medium))
                    .foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                PrimaryGlassButton(title: String(localized: "Build my routine"), tint: Accent.graphite) {
                    builder = .firstRun
                }

                otherWaysIn

                if !device.state.isConnected {
                    // Answers "do I need the hardware first?" exactly when it occurs.
                    Text("You can connect your gauge later.")
                        .font(.system(.caption))
                        .foregroundStyle(Ink.tertiary)
                }
            }
        }
        .matchedTransitionSource(id: "build-routine", in: zoom)
    }

    // MARK: - Bottom chrome

    @ViewBuilder
    private var undoBar: some View {
        VStack(spacing: 0) {
            if let deleted = templates.lastDeleted {
                UndoBar(message: undoMessage(sessions: deleted.sessions.count)) {
                    templates.undoDelete()
                    undoTick += 1
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        // 8, not 4: a reach for Undo could land on the tab strip.
        .padding(.bottom, 8)
        .animation(Motion.state(reduceMotion),
                   value: templates.lastDeleted)
    }

    /// Names the sessions because nobody expects them on the line: a routine's history
    /// goes with it (`TemplateStore.delete`), and "Routine deleted" alone undersells it.
    private func undoMessage(sessions: Int) -> String {
        switch sessions {
        case 0: String(localized: "Routine deleted")
        case 1: String(localized: "Routine and its session deleted")
        default: String(localized: "Routine and its \(sessions) sessions deleted")
        }
    }

    // MARK: - Selection

    /// The store's TOTAL order, re-applied for the `id` tiebreak `@Query` cannot express,
    /// so the two never disagree about which one is primary.
    private var ordered: [SessionTemplate] {
        routines.sorted { a, b in
            // Rituals lead the deck; whenever-routines sit behind them (Nuri,
            // 2026-08-10). Within each group the user's own order holds.
            if a.isOnDemand != b.isOnDemand { return !a.isOnDemand }
            if a.sortIndex != b.sortIndex { return a.sortIndex < b.sortIndex }
            if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
            return a.id.uuidString < b.id.uuidString
        }
    }

    /// Everything the body asks about the routines, folded once per evaluation.
    private struct Deck {
        let ordered: [SessionTemplate]
        /// Rungs 2–4 — see `TodaySelection.upNextID`. Split from `selectedID` because the
        /// border ignores rung 1: swipe away to browse and the border stays on the called
        /// card, which makes it information rather than decoration on whatever is in front.
        let upNextID: UUID?
        /// Four rungs, in order:
        /// 1. an explicit tap or swipe made TODAY — cleared by a day change, never
        ///    persisted;
        /// 2. the routine whose reminder CALLED most recently;
        /// 3. the routine started today on this device, so doing the rest-day one this
        ///    morning means the evening open shows it again;
        /// 4. the primary (lowest `sortIndex`).
        ///
        /// Rung 4 is also what self-heals when a CloudKit merge deletes the chosen
        /// routine: rung 1 simply misses and the rule falls through.
        let selectedID: UUID?
        /// One per routine, in `ordered`'s order, with its summary (built once, shared by card
        /// and header).
        let cards: [Card]
        /// Every category in use, in Today's order — the routine menu's list.
        let categories: [String]

        struct Card: Identifiable {
            let routine: SessionTemplate
            let summary: RoutineSummary
            var id: UUID { routine.id }
        }

        var selectedSummary: RoutineSummary? {
            selectedID.flatMap { id in cards.first { $0.id == id }?.summary }
        }
    }

    /// "Calling" is computed from the SCHEDULE, not the delivered-notification list: it is
    /// synchronous (the deck must not jump a frame after appearing), it works with
    /// notifications off, and the planner's suppression of trained days is mirrored by
    /// the `isDoneForToday` filter — a finished routine has been answered.
    ///
    /// Freshness rides on re-render: this view reads `scenePhase`, so returning to the app
    /// (the notification-tap path) recomputes it and the deck scrolls to whoever called. A
    /// crossing while the app sits open is picked up on the next render.
    private func makeDeck() -> Deck {
        let ordered = self.ordered
        let candidates = ordered.map { routine in
            TodaySelection.Candidate(
                id: routine.id,
                callingMinutes: routine.remindersEnabled && !templates.isDoneForToday(routine)
                    ? routine.reminders.map(\.minutesFromMidnight) : [])
        }
        let upNextID = TodaySelection.upNextID(candidates, suggestedID: templates.suggestedRoutineID,
                                               nowMinutes: TodaySelection.minutesNow())
        let selectedID = TodaySelection.selectedID(chosenID: chosenRoutineID,
                                                   chosenToday: chosenOnDay == clock.today,
                                                   among: candidates.map(\.id), upNextID: upNextID)
        let cards = ordered.map { Deck.Card(routine: $0, summary: templates.summary(for: $0)) }
        return Deck(ordered: ordered, upNextID: upNextID, selectedID: selectedID, cards: cards,
                    categories: TodaySections.names(ordered, category: { $0.categoryName },
                                                    rank: { $0.sortIndex }))
    }

    // MARK: - Starting

    private func start(_ routine: SessionTemplate, timerOnly: Bool = false) {
        // Prepare the destination. The agreement gate records the start only when
        // it actually admits the runner; declining does not mark a routine started.
        startTick += 1
        // Set BEFORE `running`, which presents the cover: a flag written afterwards
        // arrives a frame late, a lead-in spent connecting to an unwanted gauge.
        runningTimerOnly = timerOnly
        running = routine
    }

    // MARK: - Sharing

    /// Builds the code HERE, not in the sheet: the URL and the name beside it come from
    /// the same routine in the same turn, so they cannot describe two plans.
    ///
    /// Reminders, `templateID` and everything store-derived stay behind — the payload is
    /// the plan and its cadence, nothing personal.
    private func share(_ routine: SessionTemplate) {
        guard let url = RoutineShare.url(for: routine.draft) else {
            shareFailed = true
            return
        }
        let summary = templates.summary(for: routine)
        shareRequest = RoutineShareRequest(
            name: summary.name,
            metaLine: summary.metaLine,
            signatureFingers: summary.signatureFingers,
            peakIntensity: summary.peakIntensity,
            url: url)
    }
}

// MARK: - Gauge button

/// A LEAF, so a connection change re-renders this button and nothing around it.
/// The trace glyph wears `Accent.bleu` while a gauge is connected — the one place the
/// live-force colour appears at rest, because there is live force to show. Graphite
/// otherwise, like every other control.
private struct GaugeToolbarButton: View {
    @Environment(DeviceStore.self) private var device
    let action: () -> Void

    // No tap effect: the live gauge covers the screen the instant this is tapped, so a
    // symbol effect here would play underneath it (recorded 2026-09-30), and a toolbar
    // item ignores SwiftUI's `.symbolEffect` anyway — see `TabBarSymbolEffects`.
    var body: some View {
        Button(action: action) {
            Label("Live gauge", image: "glyph.gauge")
        }
        .labelStyle(.iconOnly)
        .tint(device.state.isConnected ? Accent.bleu : Accent.graphite)
        // Colour is never the sole carrier: the state is spoken too.
        .accessibilityValue(device.state.isConnected ? String(localized: "Connected")
                                                     : String(localized: "Not connected"))
        .accessibilityHint("Opens the live gauge")
        .accessibilityIdentifier("today.gauge")
    }
}
