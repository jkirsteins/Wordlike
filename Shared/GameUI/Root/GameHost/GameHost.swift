import Combine
import DatadogRUM
import GameController
import SwiftUI

private enum ActiveSheet {
    case stats
    case help
    case settings
}

extension ActiveSheet: Identifiable {
    var id: Self {
        self
    }
}

/// Represents a game of a given languages, with its
/// own stats separate from other games.
struct GameHost: View { // swiftlint:disable:this type_body_length
    @AppStateStorage var dailyState: DailyState?

    @AppStateStorage var stats: Stats

    @AppStateStorage var shouldShowHelp: Bool

    @State var timer = Timer.publish(
        every: 1,
        on: .main,
        in: .common
    ).autoconnect()

    @StateObject var validator: WordValidator
    @StateObject var game: GameState = .init()

    @Environment(\.turnCounter) var turnCounter: TurnCounter
    @Environment(\.scenePhase) var scenePhase
    @Environment(\.toggleDebug) var toggleDebug
    @Environment(\.switchLanguage) var switchLanguage

    @ObservedObject private var flags = FlagImageLoader.shared
    @Environment(\.debug) var debugViz: Bool
    @Environment(\.palette) var palette: Palette

    @State fileprivate var activeSheet: ActiveSheet? = nil

    let locale: GameLocale
    /// App name (localized via InfoPlist.strings, e.g. "Vārdulis" in Latvian).
    /// Not the game language: the language is not what the title is about.
    let title = Bundle.main.displayName

    /** Propogated via preferences from the underlying EditableRow. */
    @StateObject var toastMessageCenter = ToastMessageCenter()

    init(_ locale: GameLocale, seed: Int? = nil) {
        self.init(
            locale,
            validator: WordValidator(
                locale: locale,
                seed: seed
            )
        )
    }

    fileprivate init(_ locale: GameLocale, validator: WordValidator) {
        self._validator = StateObject(
            wrappedValue: validator
        )

        self._stats = AppStateStorage(
            wrappedValue: Stats(),
            "stats.\(locale.fileBaseName)"
        )

        self._dailyState = AppStateStorage(
            wrappedValue: nil,
            "turnState.\(locale.fileBaseName)"
        )

        // Showing help should not be dependent
        // on the name (unlike turn state and stats)
        self._shouldShowHelp = AppStateStorage(
            wrappedValue: true, "shouldShowHelp"
        )

        self.locale = locale
    }

    /// Index of current turn (at time of invocation)
    var turnIndex: Int {
        turnCounter.turnIndex(at: Date())
    }

    func updateFromLoadedState(_ newState: DailyState, justUpdateKeyboard: Bool = false) {
        if !justUpdateKeyboard {
            game.expected = TurnAnswer(
                word: newState.expected,
                day: turnIndex,
                locale: locale,
                validator: validator
            )

            game.rows = newState.rows
            game.isTallied = newState.state.isTallied
            game.id = UUID()
            game.initialized = true
            game.date = newState.date
        }

        game.keyboardHints = game.calculateKeyboardHints(from: game.rows)
        keyboardHints = safeComputeKeyboardHints()
    }

    // Timer sets this to hh:mm:ss until next word
    // TODO: duplicated with StatsView
    @State var nextWordIn: String = "..."

    @Environment(\.rootGeometry) var geometry: GeometryProxy?

    @ViewBuilder var keyboardView: some View {
        switch locale {
        case .lv_LV(simplified: true):
            LatvianKeyboard_Simplified()
        case .lv_LV(simplified: false):
            LatvianKeyboard()
        case .fr_FR:
            FrenchKeyboard()
        default:
            EnglishKeyboard()
        }
    }

    func recalculateNextWord() {
        let remaining = turnCounter.remainingTtl(at: Date())
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.unitsStyle = .positional
        formatter.zeroFormattingBehavior = .pad
        guard let formatted = formatter.string(from: TimeInterval(remaining)) else {
            nextWordIn = "?"
            return
        }
        nextWordIn = formatted
    }

    /// When to clear message toast
    @State var clearToastAt: Date? = nil

    /// When this changes, we want to become
    /// first responder (e.g. on a tap anywhere in the
    /// window)
    @Environment(\.globalTapCount) var globalTapCount: Binding<Int>

    @Environment(\.rootGeometry) var rootGeometry: GeometryProxy?

    /** Sometimes the view appears to go out of bounds of
     the screen. Sometimes after rotation (on a device),
     or (in Swift Playgrounds) when first opening the LV view.

     The rootGeometry proxy should communicate our bounds,
     so we can set that as the max.

     Not clear if this definitively solves the issue, but
     the problem seems to be less prevalent. */
    var body: some View {
        ZStack(alignment: .top) {
            VStack(alignment: .center) {
                Spacer()
                bodyUnconstrained
                Spacer()
            }
            /* Without `maxWidth: .infinity`, the content
             might not be wide enough to fill
             the available space.

             So e.g. messages might appear off-center.*/
            .frame(maxWidth: .infinity)
            .border(debugViz ? .red : .clear)

            /* Toast message comes second, so it
             shows on top of the content. */
            if let toastMessage = toastMessageCenter.message {
                VStack {
                    Spacer().frame(maxHeight: 24)
                    Text(toastMessage.message)
                        .foregroundColor(palette.toastForeground)
                        .fontWeight(.bold)
                        .padding(16)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(palette.toastBackground)
                        )
                }
                .transition(.opacity)
                .padding()
                .border(debugViz ? .red : .clear)
            }
        }
        .environment(\.gameLocale, locale)
        .trackRUMView(name: "Game")
    }

    /// This is called when a row was edited/submitted.
    /// Persists every change so state survives navigation.
    func turnStateChanged(_ newRows: [RowModel]) {
        guard let dailyState = dailyState else { return }
        guard dailyState.rows != newRows else { return }

        let newSubmitted = newRows.submittedCount
        let newState: DailyState.State = newSubmitted > 0 ? .inProgress : .notStarted

        let isFirstSubmission = dailyState.state == .notStarted && newSubmitted > 0
        let submissionDate = isFirstSubmission ? Date() : dailyState.firstSubmissionDate

        if isFirstSubmission {
            Analytics.shared.trackAction(
                name: "game.started",
                attributes: ["game_locale": locale.fileBaseName]
            )
        }

        self.dailyState = DailyState(
            expected: dailyState.expected,
            date: dailyState.date,
            rows: newRows,
            state: newState,
            firstSubmissionDate: submissionDate
        )
    }

    /// This is called after the turn is finished, and after
    /// all the tile flip animations have completed.
    ///
    /// This is called even if we just opened a previously
    /// finished turn.
    func turnCompletedAfterAnimations(_ state: GameState) {
        if let dailyState = dailyState {
            self.dailyState = DailyState(
                expected: dailyState.expected,
                date: dailyState.date,
                rows: dailyState.rows,
                state: .finished(
                    isTallied: true,
                    isWon: state.isWon
                ),
                firstSubmissionDate: dailyState.firstSubmissionDate
            )
        }

        stats = stats.update(from: game, with: turnCounter)

        // Without this, the day rollover would tally this game a second time.
        game.isTallied = true

        if activeSheet == nil {
            activeSheet = .stats
        }
    }

    /// This is called when a turn is finished. It is called
    /// immediately, while there might still be tiles
    /// animating.
    ///
    /// This will ONLY be called if the game was just
    /// finished. Previously finished and restored states
    /// will not call this.
    func turnCompletedBeforeAnimations(_ newState: GameState) {
        if let dailyState = dailyState {
            if !dailyState.state.isTallied {
                /* Game has just been
                 completed, so
                 we can show some messages while
                 the tiles are finishing animating. */

                let durationSeconds: Int? = dailyState.firstSubmissionDate.map {
                    Int(Date().timeIntervalSince($0))
                }

                if !newState.isWon {
                    var attrs: [String: any Encodable] = ["game_locale": locale.fileBaseName]
                    if let dur = durationSeconds { attrs["game.duration_seconds"] = dur }
                    Analytics.shared.trackAction(
                        name: "game.lost",
                        attributes: attrs
                    )
                    // When losing, show the word
                    toastMessageCenter.set(LocalizedStringKey(dailyState.expected.displayValue))
                } else {
                    var attrs: [String: any Encodable] = [
                        "game_locale": locale.fileBaseName,
                        "attempts": "\(newState.submittedRows)",
                    ]
                    if let dur = durationSeconds { attrs["game.duration_seconds"] = dur }
                    Analytics.shared.trackAction(
                        name: "game.won",
                        attributes: attrs
                    )
                    // When winning, show a flavor message
                    let message: LocalizedStringKey?

                    switch newState.submittedRows {
                    case 6: message = "Phew!"
                    case 5: message = "Great"
                    case 4: message = "Splendid"
                    case 3: message = "Impressive"
                    case 2: message = "Magnificent"
                    case 1: message = "Genius"
                    default:
                        message = nil
                    }

                    if let message = message {
                        toastMessageCenter.set(message)
                    }
                }
            }
        }
    }

    /// If the saved state belongs to a previous day, closes it out
    /// (breaking the streak if it was not finished) and starts today's word.
    func checkForRollover(at now: Date) {
        guard let dailyState = dailyState,
              // Answer might not be available before validator has initialized
              let answer = validator.answer(at: turnCounter.turnIndex(at: now)),
              !turnCounter.isFresh(dailyState.date, at: now)
        else { return }

        if !dailyState.state.isTallied {
            stats = stats.update(from: game, with: turnCounter)
        }

        // A stats sheet left open would show the new, empty game.
        if activeSheet == .stats {
            activeSheet = nil
        }

        self.dailyState = DailyState(expected: answer)
    }

    /// Asks for notification permission (if not asked yet), then
    /// schedules the evening reminders.
    func requestNotificationsAndSchedule() {
        DailyReminder.requestAuthorization {
            DailyReminder.rescheduleForDefaultLanguage(turnCounter: turnCounter)
        }
    }

    /// Removes logic from the UI hierarchy
    var turnDataToDisplay: GameState? {
        if game.initialized, turnCounter.isFresh(
            game.date, at: Date()
        ) {
            return game
        }

        return nil
    }

    var leadingToolbarPlacement: ToolbarItemPlacement {
        return .navigationBarLeading
    }

    var trailingToolbarPlacement: ToolbarItemPlacement {
        return .navigationBarTrailing
    }

    @State var keyboardHints = KeyboardHints()
    @State var hasHardwareKeyboard: Bool = false

    /// If we haven't set the right validator in GameState,
    /// we should not attempt to calculate KeyboardHints yet
    func safeComputeKeyboardHints() -> KeyboardHints {
        guard turnDataToDisplay != nil else {
            return KeyboardHints(
                hints:
                [CharacterModel: TileBackgroundType](),
                locale: game.expected.locale
            )
        }

        return game.keyboardHints
    }

    var bodyUnconstrained: some View {
        VStack {
            if debugViz {
                if turnDataToDisplay != nil {
                    Text("Have game")
                } else {
                    Text("No game")
                }
            }

            if let game = turnDataToDisplay {
                ZStack {
                    // Allow input from keyboard
                    // on iPad and macOS Catalyst
                    //
                    // Put behind other views to not
                    // obscure input (that can break
                    // context menus e.g.)
                    HardwareKeyboardInput(
                        focusRequests: globalTapCount
                    )
                    .debugBorder(.red)

                    GameBoard(
                        state: game,
                        earlyCompleted: turnCompletedBeforeAnimations,
                        completed: turnCompletedAfterAnimations
                    )
                    /* A new game (e.g. the day rolled over while the app stayed
                     open) must not reuse the previous game's board, which keeps
                     its own reveal/flip state. */
                    .id(game.id)
                    .onChange(of: game.rows, perform: turnStateChanged)
                    .contentShape(Rectangle())
                }

                if debugViz {
                    Text(dailyState?.expected.displayValue ?? "none")

                    if let s = dailyState?.state {
                        if s == .inProgress {
                            Text("In progress")
                        } else if s == .notStarted {
                            Text("Not started")
                        } else {
                            Text("Finished")
                        }
                    } else {
                        Text("No state")
                    }
                }

                keyboardView
                    .environment(
                        \.keyboardSubmitEnabled,
                        validator.ready
                    )
            }

            if (turnDataToDisplay == nil && dailyState == nil) ||
                (dailyState != nil && !turnCounter.isFresh(dailyState!.date, at: Date()))
            {
                Text("Rummaging in the sack for a new word...")
                    .multilineTextAlignment(.center)
                    .border(debugViz ? .red : .clear)
            }

            if dailyState == nil, validator.ready {
                Text("Initializing state...")
            }
        }
        .border(debugViz ? .yellow : .clear)
        .task(id: validator.locale.nativeLocale.identifier) {
            guard !validator.ready else { return }
            let seed = validator.seed
            let locale = validator.locale
            let (answers, guessTree) = await Task.detached(priority: .userInitiated) {
                let a = WordValidator.loadAnswers(seed: seed, locale: locale)
                let gt = WordValidator.loadGuessTree(locale: locale)
                return (a, gt)
            }.value
            guard !Task.isCancelled else { return }
            validator.initialize(answers: answers, guessTree: guessTree)
        }
        .environmentObject(game)
        .environmentObject(toastMessageCenter)
        .environment(
            \.keyboardHints, keyboardHints
        )
        .environment(
            \.hasHardwareKeyboard, hasHardwareKeyboard
        )
        .environmentObject(validator)
        .onAppear {
            if shouldShowHelp {
                activeSheet = .help
            } else {
                requestNotificationsAndSchedule()
            }

            hasHardwareKeyboard = GCKeyboard.coalesced != nil
            flags.loadIfNeeded()

            if let newState = self.dailyState {
                updateFromLoadedState(newState)
            } else if validator.ready, let answer = validator.answer(at: turnIndex) {
                self.dailyState = DailyState(expected: answer)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidConnect)) { _ in
            hasHardwareKeyboard = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidDisconnect)) { _ in
            hasHardwareKeyboard = GCKeyboard.coalesced != nil
        }
        .onChange(of: validator.ready) { isReady in
            guard isReady, dailyState == nil,
                  let answer = validator.answer(at: turnIndex)
            else { return }
            self.dailyState = DailyState(expected: answer)
        }
        .onChange(of: toastMessageCenter.message) {
            _ in
            self.clearToastAt = Date() + 2.0
        }
        .onChange(of: dailyState) {
            newState in
            guard let newState = newState else { return }

            DailyReminder.rescheduleForDefaultLanguage(turnCounter: turnCounter)

            let isFresh = turnCounter.isFresh(
                game.date, at: Date()
            )
            let newIsFresh = turnCounter.isFresh(
                newState.date, at: Date()
            )

            if !game.initialized || (!isFresh && newIsFresh) {
                updateFromLoadedState(newState)
            } else {
                updateFromLoadedState(newState, justUpdateKeyboard: true)
            }
        }
        .onReceive(timer) { newTime in
            recalculateNextWord()

            if let clearToastAt = clearToastAt, Date() > clearToastAt {
                self.clearToastAt = nil
                withAnimation {
                    self.toastMessageCenter.message = nil
                }
            }

            checkForRollover(at: newTime)
        }
        .onChange(of: scenePhase) { phase in
            guard phase == .active else { return }
            // The timer does not fire in the background, so check right away
            // to avoid showing (or accepting input on) yesterday's board.
            recalculateNextWord()
            checkForRollover(at: Date())
            DailyReminder.rescheduleForDefaultLanguage(turnCounter: turnCounter)
            SeasonalIcon.apply()
        }
        .safeSheet(
            item: $activeSheet,
            onDismiss: {
                // assuming this is the first
                // sheet to ever be dismissed
                if shouldShowHelp {
                    shouldShowHelp = false
                    // Ask for notification permission after the intro, not over it
                    requestNotificationsAndSchedule()
                }
            }
        ) { item in
            PaletteSetterView {
                switch item {
                case .help:
                    HelpView()
                case .stats:
                    StatsView(stats: stats, state: game)
                case .settings:
                    SettingsView()
                }
            }
        }
        .navigationTitle(title)
        .toolbar {
            // One control on each side keeps the logo centered on screen.
            ToolbarItem(placement: .principal) {
                CompactLogo()
                    .accessibilityLabel(title)
                    // Hidden developer shortcut (replaces the old gear long-press)
                    .onLongPressGesture(perform: toggleDebug)
            }
            ToolbarItem(placement: leadingToolbarPlacement) {
                Button(
                    action: {
                        activeSheet = .stats
                    },
                    label: {
                        Label(
                            "Stats",
                            systemImage: "chart.bar"
                        )
                    }
                )
            }
            ToolbarItem(placement: trailingToolbarPlacement) {
                Menu {
                    Button {
                        switchLanguage()
                    } label: {
                        // Menus show this as title, subtitle and icon: the language
                        // being played is shown by its name and flag.
                        Text("Switch language")
                        Text(locale.localeDisplayName)
                        if let icon = flags.menuIcon(for: locale.nativeLocale) {
                            Image(uiImage: icon)
                        } else {
                            Image(systemName: "globe")
                        }
                    }
                    Button {
                        activeSheet = .help
                    } label: {
                        Label("How to play", systemImage: "questionmark.circle")
                    }
                    Button {
                        activeSheet = .settings
                    } label: {
                        Label("Settings", systemImage: "gear")
                    }
                } label: {
                    Label("Menu", systemImage: "ellipsis.circle")
                }
            }
        }
    }
}

struct GameHostView_Previews: PreviewProvider {
    static var previews: some View {
        GameHost(.en_US)
        GameHost(.fr_FR)
        GameHost(.lv_LV(simplified: true))
        GameHost(.lv_LV(simplified: false))
    }
}
