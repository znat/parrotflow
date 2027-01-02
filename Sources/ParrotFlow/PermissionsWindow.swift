import AppKit
import Combine
import SwiftUI

/// The two things macOS will not let this app do without being asked.
///
/// Both are required, and the walk is not skippable: the only way past a screen
/// is to grant it, and the only other button quits. The microphone is what the
/// app hears with, accessibility is what it writes and reads selections with,
/// and an install missing either is one that fails later, quietly, at the
/// moment someone is trying to use it — which is a worse place to find out.
/// Why the window is open, which decides what the second button says and does.
///
/// The same screen means two different things at two moments. During setup a
/// permission is a condition of having the app at all, and the way out is to
/// stop installing it. Afterwards the app is installed, running, and in the
/// menu bar — "cancel installation" there would be a threat about something
/// that already happened, and pressing it would quit an app the user opened a
/// window from. So the way out becomes a skip, and the window gets its close
/// button back.
enum PermissionsContext {
    case installing
    case revisiting

    /// Setting up has one way out and it does what it says: the app quits.
    /// Both permissions are required, and a requirement you can walk past is
    /// not one. Revisiting has no installation left to cancel.
    var declineTitle: String {
        self == .installing ? "Cancel installation" : "Not now"
    }
}

enum PermissionStep: CaseIterable {
    case microphone
    case accessibility

    var title: String {
        switch self {
        case .microphone: return "Microphone"
        case .accessibility: return "Accessibility"
        }
    }

    /// Says only why this permission, not what the app is or how it works —
    /// one sentence, read once, standing between someone and the thing they
    /// just installed.
    var reason: String {
        switch self {
        case .microphone:
            return "ParrotFlow needs microphone access to turn what you say into text."
        case .accessibility:
            return "ParrotFlow needs Accessibility access to type that text into "
                + "the app you're using."
        }
    }

    /// Named for what pressing it does, not for what it is for. Neither button
    /// grants anything: one makes macOS ask, the other opens the pane where you
    /// answer. Saying "Allow" would take credit for a decision this app does
    /// not get to make, and then the system dialog would read as a second ask.
    var actionTitle: String {
        switch self {
        case .microphone: return "Show the macOS prompt"
        case .accessibility: return "Open System Settings"
        }
    }

    /// The same on both screens, and different in the two contexts.
    func declineTitle(in context: PermissionsContext) -> String {
        context.declineTitle
    }

    /// Shown after the ask, while the answer is somewhere else.
    var waiting: String {
        switch self {
        case .microphone:
            return "Answer the prompt macOS just put up."
        case .accessibility:
            return "Find ParrotFlow in the list and tick it. This window updates itself."
        }
    }
}

/// A screen in the walk. The languages are asked for, then the permissions one at a time, then the
/// models this launch is fetching are listed, then eSpeak NG is asked for, then
/// the tour plays while the models come down, and the walk ends on Ready.
enum SetupStep: Equatable {
    /// What they dictate in. First, so the models fetched are for those.
    case languages
    case permission(PermissionStep)
    case models
    /// eSpeak NG, the one thing the app cannot fetch. Before the tour, so the
    /// one job with a person in it is done while there is still a download to
    /// wait on.
    case espeak
    /// The demonstration of what the app does, played while the models
    /// download. See `NativeOnboardingView`.
    case tour
    case setup
}

final class PermissionsModel: ObservableObject {
    @Published var micStatus: Permissions.Status = .notDetermined
    @Published var axStatus: Permissions.Status = .notGranted
    @Published var axBlocker: String?
    /// Pushed from AppDelegate.updateUI, but only the name of a hotkey that
    /// actually registered — the menu bar's own fallback text (the
    /// *configured* key, shown even when registration failed) would tell
    /// someone to press a key that does nothing, in the one screen whose
    /// whole job is telling them what to press.
    @Published var hotkeyDisplay: String = "your hotkey"
    @Published var hotkeyRegistered: Bool = true
    /// Whether espeak-ng is on this Mac. Polled on the same timer as the
    /// permissions, so a Terminal install lands on the row without a button.
    @Published var espeak: EspeakPresence = .missing
    /// "Not now" was pressed, this launch or an earlier one. Leaving without
    /// eSpeak NG should be a decision, and a decision is only asked for once.
    @Published var espeakDeclined: Bool = EspeakInstall.declined

    /// What the languages screen has ticked, first ticked first. Never empty.
    @Published private(set) var languages = ["en"]

    func toggle(language: String) {
        guard languages.contains(language) else { return languages.append(language) }
        if languages.count > 1 { languages.removeAll { $0 == language } }
    }

    /// Every model this launch is fetching. Held so `begin` can tell whether
    /// there is a Downloads step at all; the panes observe the same object as
    /// an environment object.
    let downloads: ModelDownloads

    init(downloads: ModelDownloads = .shared) {
        self.downloads = downloads
    }

    enum EspeakPresence: Equatable {
        case missing
        /// Terminal has been opened on the command. Nothing to press until it
        /// lands or does not.
        case opening
        case found
    }

    /// What is left to ask for, fixed when the window opens.
    ///
    /// Fixed rather than recomputed so "1 of 2" does not become "1 of 1" under
    /// the reader the moment they grant the first one — a counter that changes
    /// its own total reads as the app losing count.
    @Published private(set) var steps: [SetupStep] = []
    @Published private(set) var index = 0
    /// The system has been asked and the answer is not here yet.
    @Published private(set) var asked = false
    @Published private(set) var context: PermissionsContext = .installing

    var current: SetupStep { steps.indices.contains(index) ? steps[index] : .setup }

    func status(of step: PermissionStep) -> Permissions.Status {
        switch step {
        case .microphone: return micStatus
        case .accessibility: return axStatus
        }
    }

    func refresh() {
        micStatus = Permissions.microphone
        axStatus = Permissions.accessibility
        axBlocker = Permissions.accessibilityBlocker
    }

    /// Start the walk. Anything already granted is not a screen — nobody needs
    /// to be told about a permission they have given.
    ///
    /// The setup screen is always the last step, and it is where the walk ends.
    /// It reports the fetches that started at launch rather than starting them,
    /// so there is nothing to wait for on it and nothing after it.
    func begin(context: PermissionsContext, languages: [String] = ["en"]) {
        self.context = context
        self.languages = languages
        refresh()
        espeak = Phonemes.locate() == nil ? .missing : .found
        espeakDeclined = EspeakInstall.declined
        steps = PermissionStep.allCases
            .filter { status(of: $0) != .granted }
            .map(SetupStep.permission)
        // Only while installing, and only when there is something to list. It
        // says what is about to be downloaded, which is news once. Opening the
        // window from the menu bar a week later, it is a screen to click past.
        //
        // The tour belongs to installation, not to whether a download list
        // happens to be populated. Cached models must not skip onboarding.
        if context == .installing {
            steps.insert(.languages, at: 0)
            if !downloads.rows.isEmpty { steps.append(.models) }
            if espeak != .found { steps.append(.espeak) }
            steps.append(.tour)
        }
        steps.append(.setup)
        index = 0
        asked = false
        tourStartedAt = nil
        tourSkew = 0
        tourPausedAt = nil
    }

    func markAsked() { asked = true }

    // MARK: - The tour's clock

    /// When the tour went up.
    ///
    /// Nil until it is on screen: the time somebody spent granting permissions
    /// is not time the tour has been playing. Held here rather than in the view
    /// because the poll that ends the tour has to be able to read it.
    @Published private(set) var tourStartedAt: Date?
    /// One moment of the tour and no clock at all, for `--tutorial-sheet walk`.
    /// A start put in the past drifts by however long the sheet spends
    /// measuring and drawing, which is enough to land on the next screen.
    @Published private(set) var tourFrozenAt: TimeInterval?
    /// What navigation and replay have moved the clock by.
    @Published private(set) var tourSkew: TimeInterval = 0
    @Published private(set) var tourPausedAt: TimeInterval?

    func toggleTourPause() {
        if let at = tourPausedAt {
            tourPausedAt = nil
            seekTour(to: at)
        } else {
            tourPausedAt = tourElapsed()
        }
    }

    func startTour() {
        guard tourStartedAt == nil else { return }
        tourStartedAt = Date()
    }

    /// Play from an example boundary, keeping a paused tour paused.
    func seekTour(to at: TimeInterval) {
        guard let tourStartedAt else { return }
        if tourPausedAt != nil { tourPausedAt = at }
        tourSkew = at - max(0, Date().timeIntervalSince(tourStartedAt))
    }

    func tourElapsed(at moment: Date = Date()) -> TimeInterval {
        if let tourFrozenAt { return tourFrozenAt }
        if let tourPausedAt { return tourPausedAt }
        guard let tourStartedAt else { return 0 }
        return max(0, moment.timeIntervalSince(tourStartedAt) + tourSkew)
    }

    /// How long the tour has been up, whatever the dots did to the clock it is
    /// drawn from.
    ///
    /// What "it has played through once" is measured on. The drawn clock cannot
    /// answer that: a click on the last dot moves it past the end, and the tour
    /// would close over a screen somebody had just asked to see.
    func tourOnScreen(at moment: Date = Date()) -> TimeInterval {
        guard let tourStartedAt else { return 0 }
        return max(0, moment.timeIntervalSince(tourStartedAt))
    }

    /// Move on one screen: Next on the models screen, and the skip a revisit
    /// offers on a permission screen. It cannot walk past the last one — that
    /// is where the walk ends, and its button closes the window.
    func advance() {
        guard index + 1 < steps.count else { return }
        index += 1
        asked = false
    }

    /// Parked on one step, for `--panel-sheet`. The statuses are left at their
    /// defaults, which is what a first launch actually shows.
    static func showing(
        _ step: PermissionStep, asked: Bool = false, context: PermissionsContext = .installing
    ) -> PermissionsModel {
        let model = PermissionsModel()
        model.context = context
        model.steps = walk
        model.index = walk.firstIndex(of: .permission(step)) ?? 0
        model.asked = asked
        return model
    }

    /// Parked on the models screen, for `--panel-sheet`.
    static func showingModels(_ downloads: ModelDownloads) -> PermissionsModel {
        let model = PermissionsModel(downloads: downloads)
        model.micStatus = .granted
        model.axStatus = .granted
        model.steps = walk
        model.index = walk.firstIndex(of: .models) ?? 0
        return model
    }

    /// Parked on the languages screen, for `--panel-sheet` and `--panels languages`.
    static func showingLanguages(_ languages: [String] = ["en"]) -> PermissionsModel {
        let model = PermissionsModel(downloads: ModelDownloads())
        model.languages = languages
        model.steps = walk
        return model
    }

    /// Every screen of a first run, which is what the sheet draws against.
    private static var walk: [SetupStep] {
        [.languages] + PermissionStep.allCases.map(SetupStep.permission) + [.models, .espeak, .tour, .setup]
    }

    /// Parked on the tour, `at` seconds into it, for `--tutorial-sheet walk`.
    static func showingTour(
        _ downloads: ModelDownloads, at: TimeInterval
    ) -> PermissionsModel {
        let model = PermissionsModel(downloads: downloads)
        model.micStatus = .granted
        model.axStatus = .granted
        model.steps = walk
        model.index = walk.firstIndex(of: .tour) ?? 0
        model.tourStartedAt = Date()
        model.tourFrozenAt = at
        return model
    }

    /// Parked on the setup screen, for `--panel-sheet` and `--panels setup`.
    static func showingSetup(
        _ downloads: ModelDownloads, context: PermissionsContext = .installing,
        axStatus: Permissions.Status = .granted, hotkeyDisplay: String = "Right ⌥",
        hotkeyRegistered: Bool = true, espeak: EspeakPresence = .missing
    ) -> PermissionsModel {
        let model = PermissionsModel(downloads: downloads)
        model.context = context
        model.micStatus = .granted
        model.axStatus = axStatus
        model.steps = walk
        model.index = walk.count - 1
        model.hotkeyDisplay = hotkeyDisplay
        model.hotkeyRegistered = hotkeyRegistered
        model.espeak = espeak
        return model
    }

    /// Move past anything that has been granted since the last look. Called on
    /// the poll, so the screen advances itself the moment the box is ticked
    /// rather than waiting to be dismissed.
    func advancePastGranted() {
        while case .permission(let step) = current, status(of: step) == .granted,
              index + 1 < steps.count {
            index += 1
            asked = false
        }
    }
}

/// A single plain window that walks one permission at a time.
///
/// It used to show both at once, each with its own Request button, and fire the
/// microphone prompt on first launch the instant it appeared — a system dialog
/// on top of a window explaining the system dialog, before anyone had read
/// either. One screen, one permission, one button: the explanation is finished
/// being read before anything is asked.
///
/// Everything else the app can be told lives in config.yaml, which the Settings
/// menu item opens.
final class PermissionsWindowController {
    let model = PermissionsModel()
    /// Re-runs the fetches, for the button a blocking failure puts in the foot.
    /// Set by `AppDelegate`; the window neither owns nor starts a download.
    var onRetryDownloads: (() -> Void)?
    /// The languages ticked on the first screen, in order. False when they
    /// could not be saved, which keeps the screen up.
    var onLanguages: (([String]) -> Bool)?

    /// The setup window has closed on the end of an install. Nothing is left
    /// on screen at that point and there is no dock icon, so this is where the
    /// app says where it went. See `MenuBarCallout`.
    var onInstalled: (() -> Void)?
    private var window: NSWindow?

    /// Whether the walk is on screen. The launch panel asks, so it does not
    /// list the same downloads a second time underneath the screen whose job
    /// that is.
    var isShowing: Bool { window?.isVisible == true }
    private var timer: Timer?
    private var sizeWatch: AnyCancellable?
    /// Set once the window has been centred, so a later resize can keep the
    /// title bar where it is instead of jumping back to the middle.
    private var centred = false
    /// When Terminal was opened on the espeak install, so the row can stop
    /// saying so.
    private var openedTerminalAt: Date?
    private var accessibilityObserver: NSObjectProtocol?
    /// The step a fronting attempt is under way for, and how many ticks it
    /// gets to actually land. A step is only worth fighting for the moment it
    /// first appears — activation is asynchronous and the first attempt does
    /// not always take (see poll below), so this allows a few retries rather
    /// than marking it "done" the instant one attempt is fired and never
    /// checking whether it actually worked.
    private var fronting: (index: Int, attemptsLeft: Int)?
    /// The step that has already been in front at least once. Checked before
    /// `fronting` is ever armed, and for good — granting Accessibility means
    /// clicking into System Settings, not this window, and the first
    /// successful appearance is the only one this window is owed. Without
    /// this, clicking into Settings to tick the box put the window out of
    /// key focus again, `fronting`'s budget hadn't run out yet, and the next
    /// tick re-fronted it on top of the very checkbox someone was reaching
    /// for.
    private var succeededIndex: Int?

    init() {
        accessibilityObserver = Permissions.observeAccessibilityChanges { [weak self] in
            self?.poll()
        }
    }

    deinit {
        if let accessibilityObserver {
            DistributedNotificationCenter.default().removeObserver(accessibilityObserver)
        }
    }

    func show(_ context: PermissionsContext = .revisiting, languages: [String] = ["en"]) {
        model.begin(context: context, languages: languages)

        if window == nil { build() }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        stepSettled()
        window?.center()
        centred = true
        fronting = nil
        succeededIndex = model.index
        installed = false

        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.poll()
        }
    }

    private func poll() {
        model.refresh()
        pollEspeak()
        model.advancePastGranted()
        leaveEspeakIfFound()
        leaveTourIfDone()
        guard model.current != nil else { fronting = nil; return }

        // Once this step has been in front at all, it is done — regardless
        // of what has focus now, or whether `fronting`'s own budget has any
        // attempts left. See `succeededIndex`'s doc comment.
        if window?.isKeyWindow == true { succeededIndex = model.index }
        guard succeededIndex != model.index else { return }

        // A new step gets a few ticks' worth of attempts to land its one
        // successful appearance — activation is asynchronous and does not
        // always take on the first try.
        if fronting?.index != model.index {
            fronting = (model.index, attemptsLeft: 3)
        }
        guard var attempt = fronting, attempt.attemptsLeft > 0 else { return }
        attempt.attemptsLeft -= 1
        fronting = attempt
        let target = attempt.index

        NSApp.activate(ignoringOtherApps: true)
        // NSApp.activate only lands on the next turn of the run loop — see
        // the same trap in CorrectionPanel.present(). Calling
        // makeKeyAndOrderFront synchronously right after it here did nothing,
        // because activation had not actually happened yet.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.fronting?.index == target else { return }
            self.window?.makeKeyAndOrderFront(nil)
        }
    }

    /// The eSpeak NG screen asks for one thing. Once it is here there is
    /// nothing left on it to read, so the walk goes straight on to the tour
    /// rather than leaving a title and a button nobody needs to press.
    private func leaveEspeakIfFound() {
        guard model.current == .espeak, model.espeak == .found else { return }
        advanceItself()
    }

    /// Hold the final example until downloads finish. A paused tour stays put;
    /// an unrecoverable download failure goes to the existing retry screen.
    private func leaveTourIfDone() {
        guard model.current == .tour else { return }
        if OnboardingTour.shouldFinishSetupTour(
            elapsed: model.tourElapsed(), paused: model.tourPausedAt != nil,
            downloadsReady: model.downloads.rows.isEmpty || model.downloads.everythingIsIn,
            blockingFailure: model.downloads.blockingFailure != nil
        ) { advanceItself() }
    }

    /// The walk moving on by itself, which is not a step to bring the window
    /// forward for: nobody pressed anything, and it happens a minute or two
    /// after they last looked at it. See `succeededIndex`.
    private func advanceItself() {
        model.advance()
        succeededIndex = model.index
    }

    /// No "check again" button. The binary is looked for on the same tick that
    /// looks for a ticked checkbox, so an install in Terminal lands on its own.
    private func pollEspeak() {
        if Phonemes.locate() != nil {
            if model.espeak != .found { model.espeak = .found }
            openedTerminalAt = nil
            return
        }
        if model.espeak == .found { model.espeak = .missing }
        // An install can be cancelled or fail in Terminal, and nothing tells
        // this window. Without a way back, the one row with a button loses it.
        if model.espeak == .opening, let opened = openedTerminalAt,
           Date().timeIntervalSince(opened) > Self.terminalGiveUpSeconds {
            model.espeak = .missing
            openedTerminalAt = nil
        }
    }

    /// Long enough for `brew install espeak-ng` on a slow connection, and for
    /// the Homebrew installer in front of it.
    private static let terminalGiveUpSeconds: TimeInterval = 300

    private func build() {
        let view = PermissionsView(
            onLanguages: { [weak self] in
                guard let self else { return }
                if self.onLanguages?(self.model.languages) ?? true { self.model.advance() }
            },
            onAsk: { [weak self] step in self?.ask(step) },
            onDecline: { [weak self] in self?.decline() },
            onDismiss: { [weak self] in self?.window?.close() },
            onClose: { [weak self] in self?.finish() },
            onRetry: { [weak self] in self?.onRetryDownloads?() },
            onInstallEspeak: { [weak self] in self?.installEspeak() },
            onTourHeight: { [weak self] in self?.resizeToContent() }
        )
        .environmentObject(model)
        .environmentObject(model.downloads)

        let hosting = NSHostingController(rootView: view)
        let window = SetupWindow(
            contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false
        )
        window.contentViewController = hosting
        window.title = "\(AppVariant.displayName) Setup"
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        self.window = window
        resizeToContent()

        // Two screens of different shapes, and the setup screen's own height
        // moves as rows settle, a failure appears, or eSpeak NG turns up. Both
        // publishers fire before the change lands, so the size is read on the
        // next turn of the run loop.
        //
        // Debounced rather than hopped to the next turn: the poll writes to the
        // model once a second and a download reports every percent, and each
        // one of those would otherwise cost a layout pass to find out the
        // height has not changed.
        sizeWatch = Publishers.Merge(model.objectWillChange, model.downloads.objectWillChange)
            .debounce(for: .milliseconds(100), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.stepSettled() }

        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.timer?.invalidate()
            self.timer = nil
            // Only the end of an install. A window opened from the menu bar
            // was opened by somebody who knows where the menu bar is, and a
            // cancelled one is closing on its way to quitting.
            if self.installed { self.onInstalled?() }
            self.installed = false
        }
    }

    private func installEspeak() {
        let started = EspeakInstall.runInTerminal { [weak self] opened in
            guard let self, !opened, self.model.espeak == .opening else { return }
            self.model.espeak = .missing
            self.openedTerminalAt = nil
        }
        guard started else { return }
        model.espeak = .opening
        openedTerminalAt = Date()
    }

    /// Done. It stops once, and only once: leaving without eSpeak NG should be
    /// a decision rather than something nobody read.
    ///
    /// Not on the failed-download screen — that button says Try again and does
    /// something else — and not after the question has been answered, this
    /// launch or an earlier one.
    private func finish() {
        guard let window else { return }
        guard model.espeak == .missing, !model.espeakDeclined else {
            closeOnTheEnd(window)
            return
        }
        askAboutEspeak(on: window)
    }

    /// The walk is over, so the window goes.
    ///
    /// Flagged, because `willClose` cannot tell this from the other way out.
    /// *Cancel installation* closes the same window in the same context and
    /// then quits the app, and the callout under the menu bar icon would have
    /// appeared over an app on its way out — and spent its once-only default
    /// doing it.
    private func closeOnTheEnd(_ window: NSWindow) {
        installed = model.context == .installing
        window.close()
    }

    /// Set by `closeOnTheEnd` and read by `willClose`. See `onInstalled`.
    private var installed = false

    private func askAboutEspeak(on window: NSWindow) {
        let alert = NSAlert()
        alert.messageText = "Install eSpeak NG?"
        alert.informativeText = "Without it, ParrotFlow misses some of the names in your"
            + " vocabulary. It is a separate program, so it installs in Terminal and takes"
            + " about a minute. Terminal will ask you to confirm."
        // The real app icon, the same file System Settings reads. `NSAlert`
        // finds it by itself in the app; running the bare binary it does not.
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: url) {
            alert.icon = icon
        }
        alert.addButton(withTitle: "Install it")
        alert.addButton(withTitle: "Not now")
        alert.beginSheetModal(for: window) { [weak self] answer in
            guard let self else { return }
            guard answer == .alertFirstButtonReturn else {
                self.model.espeakDeclined = true
                EspeakInstall.declined = true
                self.closeOnTheEnd(window)
                return
            }
            // The window stays open, so the line can show Terminal opening and
            // then the binary landing.
            self.installEspeak()
        }
    }

    /// Leaving. During setup that means the app — a button reading "cancel
    /// installation" that quietly moved to the next screen would be the kind of
    /// wording nobody trusts twice. Revisiting, it is a skip, and the walk ends
    /// on the screen that says what is still missing.
    /// The window takes the height its content asks for.
    ///
    /// Only when it actually changed: setting the size on every published
    /// change would fight a window somebody is looking at. The top edge is put
    /// back afterwards, because `setContentSize` keeps the bottom-left corner
    /// and a window that grows upward moves its own title bar out from under
    /// the pointer.
    /// The window carries the onboarding's dark Context surface throughout the
    /// walk. Keeping the chrome stable makes the changing setup states read as
    /// one uninterrupted flow rather than a series of unrelated dialogs.
    private func stepSettled() {
        // Only on a change. This runs on every download report, and every
        // assignment makes the whole tree work out its appearance again.
        let wanted: NSAppearance.Name = .darkAqua
        if window?.appearance?.name != wanted {
            window?.appearance = NSAppearance(named: wanted)
        }
        window?.backgroundColor = .clear
        resizeToContent()
    }

    private func resizeToContent() {
        guard let window, let content = window.contentViewController?.view else { return }
        let fitting = content.fittingSize
        guard fitting.height > 0 else { return }
        let wanted = NSSize(
            width: PermissionMetrics.width(for: model.current), height: fitting.height
        )
        guard abs(window.contentLayoutRect.height - wanted.height) > 0.5
            || abs(window.contentLayoutRect.width - wanted.width) > 0.5 else { return }

        let top = window.frame.maxY
        let centerX = window.frame.midX
        window.setContentSize(wanted)
        guard centred else { return }
        var frame = window.frame
        frame.origin.x = centerX - frame.width / 2
        frame.origin.y = top - frame.height
        if let bounds = window.screen?.visibleFrame {
            frame.origin.x = max(bounds.minX, min(frame.origin.x, bounds.maxX - frame.width))
            frame.origin.y = max(bounds.minY, min(frame.origin.y, bounds.maxY - frame.height))
        }
        window.setFrame(frame, display: true)
    }

    private func decline() {
        guard model.context == .installing else {
            model.advance()
            return
        }
        window?.close()
        NSApp.terminate(nil)
    }

    private func ask(_ step: PermissionStep) {
        model.markAsked()
        switch step {
        case .microphone:
            Permissions.requestMicrophone { [weak self] _ in self?.poll() }
        case .accessibility:
            // AXIsProcessTrustedWithOptions with the prompt option is what
            // registers this binary with TCC — skip it and the app may not
            // be in the list to tick, which reads as the instructions being
            // wrong. It also puts up its own system alert with an "Open
            // System Settings" button, so a second, explicit open() here
            // used to land on top of that alert as a doubled prompt. The
            // alert's own button is the one way through now.
            Permissions.requestAccessibility()
        }
    }
}

// MARK: - View

enum PermissionMetrics {
    static let width: CGFloat = 460

    /// The setup screen is drawn a quarter larger than the permission screens
    /// — every size on it, including this one. See `SetupMetrics.scale`.
    static var setupWidth: CGFloat { SetupMetrics.at(width) }

    static func width(for step: SetupStep) -> CGFloat {
        switch step {
        case .languages, .permission: return width
        // The native tour has its own stable, side-by-side window width.
        case .tour: return NativeOnboardingView.width
        case .models, .espeak, .setup: return setupWidth
        }
    }

    /// The margin around the pane, on the same scale as what it holds. The tour
    /// carries its own, because it is played on its own as well.
    static func padding(for step: SetupStep) -> CGFloat {
        switch step {
        case .languages, .permission: return 28
        case .tour: return 0
        case .models, .espeak, .setup: return SetupMetrics.at(28)
        }
    }
    static let height: CGFloat = 328

    /// The permission screens are one instrument and one paragraph, and that
    /// is a fixed shape. The setup screen is four lists whose length depends on
    /// what is installed, what failed and whether eSpeak NG is here, so it is
    /// measured rather than declared — see `resizeToContent`. This is the size
    /// the sheet draws it at when it has no window to ask.
    static let setupHeight: CGFloat = 770

    static func height(for step: SetupStep) -> CGFloat? {
        switch step {
        case .languages, .permission: return height
        case .tour: return NativeOnboardingView.height
        case .models, .espeak, .setup: return nil
        }
    }
}

/// Borderless chrome must still accept keyboard focus and default actions.
final class SetupWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

struct PermissionsView: View {
    @EnvironmentObject private var model: PermissionsModel
    @Environment(\.contextPrimaryColor) private var primary

    private var theme: ContextTheme { .init(scheme: .dark, primaryHex: primary) }

    var onLanguages: () -> Void = {}
    var onAsk: (PermissionStep) -> Void = { _ in }
    var onDecline: () -> Void = {}
    var onDismiss: () -> Void = {}
    var onClose: () -> Void = {}
    var onRetry: () -> Void = {}
    var onInstallEspeak: () -> Void = {}
    /// The tour wants another height. See `SetupTourPane.onHeightChange`.
    var onTourHeight: () -> Void = {}

    /// The header belongs to whichever screen is under it, so it is drawn on
    /// that screen's scale.
    private func header(_ points: CGFloat) -> CGFloat {
        switch model.current {
        case .languages, .permission: return points
        case .models, .espeak, .tour, .setup: return SetupMetrics.at(points)
        }
    }

    var body: some View {
        // The tour draws its own header, its own margin and its own width — it
        // is played on its own as well, by `--panels tutorial` — so it is not
        // put inside this screen's chrome.
        if model.current == .tour {
            SetupTourPane(onHeightChange: onTourHeight)
        } else {
            walk
        }
    }

    private var walk: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: header(8)) {
                ContextVoiceMark(color: theme.accent)
                    .frame(width: header(16), height: header(16))
                Text(AppVariant.displayName)
                    .foregroundStyle(theme.foreground)
                Spacer()
                if model.steps.count > 1,
                   let position = model.steps.firstIndex(of: model.current) {
                    Text("\(position + 1) / \(model.steps.count)")
                        .foregroundStyle(theme.muted)
                }
                if model.context == .revisiting {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.muted)
                    .accessibilityLabel("Close setup")
                    .keyboardShortcut("w", modifiers: .command)
                }
            }
            .font(.system(size: header(11), weight: .medium))

            switch model.current {
            case .languages:
                LanguagesPane(onNext: onLanguages)
            case .permission(let step):
                StepPane(
                    step: step,
                    status: model.status(of: step),
                    asked: model.asked,
                    context: model.context,
                    blocker: step == .accessibility ? model.axBlocker : nil,
                    onAsk: { onAsk(step) },
                    onDecline: onDecline
                )
            case .models:
                ModelsPane(onNext: { model.advance() })
            case .tour:
                // Drawn above, outside this chrome.
                EmptyView()
            case .espeak:
                SetupPane(
                    micStatus: model.micStatus, axStatus: model.axStatus,
                    hotkeyDisplay: model.hotkeyDisplay,
                    hotkeyRegistered: model.hotkeyRegistered,
                    context: model.context, espeak: model.espeak,
                    onClose: { model.advance() }, onRetry: onRetry,
                    onInstallEspeak: onInstallEspeak,
                    asking: true
                )
            case .setup:
                SetupPane(
                    micStatus: model.micStatus, axStatus: model.axStatus,
                    hotkeyDisplay: model.hotkeyDisplay,
                    hotkeyRegistered: model.hotkeyRegistered,
                    context: model.context, espeak: model.espeak,
                    onClose: onClose, onRetry: onRetry,
                    onInstallEspeak: onInstallEspeak
                )
            }
        }
        .padding(PermissionMetrics.padding(for: model.current))
        .frame(width: PermissionMetrics.width(for: model.current) - ContextIdentity.windowGutter)
        .frame(height: PermissionMetrics.height(for: model.current).map { $0 - ContextIdentity.windowGutter })
        .foregroundStyle(theme.foreground)
        .contextSurface(.window, theme: theme)
        // The shadows must fit inside the hosting view's bounds; without this
        // gutter, AppKit clips them at the right and bottom edges.
        .padding(.trailing, ContextIdentity.windowGutter)
        .padding(.bottom, ContextIdentity.windowGutter)
        // The setup flow has an intentional appearance, including its static
        // panels. The native window supplies the same appearance at runtime.
        .environment(\.colorScheme, .dark)
    }
}

/// Which languages to listen for, and so which models to fetch.
private struct LanguagesPane: View {
    let onNext: () -> Void

    @EnvironmentObject private var model: PermissionsModel
    @Environment(\.contextPrimaryColor) private var primary

    private var theme: ContextTheme { .init(scheme: .dark, primaryHex: primary) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Languages")
                .font(.system(size: 19, weight: .semibold, design: .rounded))
                .padding(.top, 20)
                .padding(.bottom, 7)

            Text("Tick the languages you dictate in. You can change them later in Settings.")
                .font(.system(size: 14))
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2)
                .padding(.bottom, 18)

            VStack(spacing: 8) {
                ForEach(DictationLanguage.supported, id: \.self, content: row)
            }

            Spacer(minLength: 16)

            HStack {
                Spacer()
                Button("Continue", action: onNext)
                    .buttonStyle(ContextButtonStyle(role: .primary))
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func row(_ code: String) -> some View {
        let ticked = model.languages.contains(code)
        return Button { model.toggle(language: code) } label: {
            HStack(spacing: 10) {
                Image(systemName: ticked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(ticked ? theme.accent : theme.muted)
                Text(TranscriptionPage.name(code))
                    .font(.system(size: 14, weight: .medium))
                Spacer()
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background {
                RoundedRectangle(cornerRadius: ContextRadius.control, style: .continuous)
                    .fill(theme.controlFill)
            }
            .overlay {
                RoundedRectangle(cornerRadius: ContextRadius.control, style: .continuous)
                    .strokeBorder(ticked ? theme.accent : theme.controlEdge)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(ticked ? .isSelected : [])
    }
}

/// The piece of the app this permission switches on, drawn with the app's own
/// parts rather than illustrated.
///
/// A microphone glyph says "microphone", which the heading already says. The
/// recording pill says what is about to appear under your words every time you
/// hold the key — so the screen that asks for the microphone is also the only
/// place anyone is told what the pill is before it turns up over their work.
/// That is the whole argument for it: the illustration is the feature, at the
/// size it will really be.
private struct Instrument: View {
    let step: PermissionStep
    @Environment(\.contextPrimaryColor) private var primary

    private var theme: ContextTheme { .init(scheme: .dark, primaryHex: primary) }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: ContextRadius.panel, style: .continuous)
                .fill(theme.controlFill)
                .overlay {
                    RoundedRectangle(cornerRadius: ContextRadius.panel, style: .continuous)
                        .strokeBorder(theme.controlEdge)
                }

            switch step {
            case .microphone:
                // The real view, at its real size — what it will look like
                // over your document. Sized explicitly: the pill fills whatever
                // it is given, and the panel that owns it is what decides its
                // size in the app.
                PillView().environmentObject(Instrument.hearing)
                    .frame(width: Instrument.hearingBox.width,
                           height: Instrument.hearingBox.height)
            case .accessibility:
                SettingsRowMock()
            }
        }
        .frame(height: 88)
    }

    /// Mid-sentence, so the mark has something to show.
    private static let hearing: PillModel = {
        let model = PillModel()
        model.state = .recording(nil)
        model.level = 0.62
        return model
    }()

    /// The window the app would give it, bleed included. `hearing` hangs off
    /// nothing, so this is the free tab's size.
    private static let hearingBox: NSSize = PillMetrics.panelSize(
        for: .recording(nil), hasIcon: false, dock: .free
    )
}

/// What Accessibility actually asks for is a row in System Settings, not
/// anything this app draws — so the picture is that row, not a metaphor for
/// it. The switch animates on a loop rather than sitting lit: someone reading
/// this has not ticked it yet, and a switch already on would show the answer
/// instead of the question. `allowsHitTesting(false)` on the mock switch is
/// not a precaution — nothing here is wired to anything, ever.
private struct SettingsRowMock: View {
    @State private var isOn = false

    var body: some View {
        HStack(spacing: 10) {
            appIcon
            Text(AppVariant.displayName)
                .font(.system(size: 13))
                .foregroundStyle(.primary)
            Spacer(minLength: 12)
            MockToggle(isOn: isOn)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: 260)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true).delay(0.5)) {
                isOn = true
            }
        }
    }

    /// The real app icon, the same file System Settings itself reads. Loaded
    /// by path rather than `NSImage(named:)`: a loose `AppIcon.icns` with no
    /// asset-catalog entry doesn't reliably resolve by name, and silently
    /// drawing the wrong mark is worse than a fallback that says so by being
    /// visibly different. `ContextVoiceMark` falls back only if that ever fails —
    /// running the bare binary outside any bundle, mainly.
    @ViewBuilder
    private var appIcon: some View {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: url) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 24, height: 24)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else {
            ContextVoiceMark(color: ContextTheme(
                scheme: .dark, primaryHex: ContextIdentity.defaultPrimary
            ).accent)
                .frame(width: 24, height: 24)
        }
    }
}

/// Shaped and sized after the real macOS toggle in Privacy & Security, not
/// approximated from memory — capsule track, round knob inset by 2pt, knob
/// on the side the value is on. Never a real `Toggle`: a control that can be
/// clicked invites clicking it, and clicking this one would do nothing.
private struct MockToggle: View {
    let isOn: Bool
    @Environment(\.contextPrimaryColor) private var primary

    private var theme: ContextTheme { .init(scheme: .dark, primaryHex: primary) }

    var body: some View {
        Capsule()
            .fill(isOn ? theme.accent : theme.foreground.opacity(0.18))
            .frame(width: 34, height: 20)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Circle()
                    .fill(.white)
                    .frame(width: 16, height: 16)
                    .padding(2)
                    .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
            }
            .allowsHitTesting(false)
    }
}

private struct StepPane: View {
    let step: PermissionStep
    let status: Permissions.Status
    let asked: Bool
    let context: PermissionsContext
    let blocker: String?
    let onAsk: () -> Void
    let onDecline: () -> Void
    @Environment(\.contextPrimaryColor) private var primary

    private var theme: ContextTheme { .init(scheme: .dark, primaryHex: primary) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Instrument(step: step)
                .padding(.top, 20)
                .padding(.bottom, 18)

            // Says what kind of screen this is before the heading says which
            // one. "Microphone" on its own is a subject, not a request — and
            // someone who has just installed a dictation app and been handed a
            // window with a picture on it is owed the word "permission" before
            // they are asked to press anything.
            //
            Text(eyebrow)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(status == .denied ? theme.failure : theme.accent)
                .padding(.bottom, 6)

            Text(step.title)
                .font(.system(size: 19, weight: .semibold, design: .rounded))
                .padding(.bottom, 7)

            Text(step.reason)
                .font(.system(size: 14))
                .foregroundStyle(theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2)

            // Only after the ask. Before it, the screen has one thing to say
            // and one button to press, and a line about what happens next is a
            // second thing to read first.
            if asked {
                Text(status == .denied ? deniedNote : step.waiting)
                    .font(.system(size: 11))
                    .foregroundStyle(
                        status == .denied
                            ? AnyShapeStyle(theme.caution) : AnyShapeStyle(theme.muted)
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
            }

            if asked, let blocker {
                Text(blocker)
                    .font(.system(size: 10))
                    .foregroundStyle(theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }

            Spacer(minLength: 16)

            HStack(spacing: 10) {
                // Not offered during setup: both permissions are required, and a
                // way out here would be a way to finish installing without
                // either — the exact state that fails later, silently, at the
                // moment someone holds the key and nothing is written.
                // Revisiting still gets it, and the window's own close button
                // besides — this screen only ever asks to skip, never to quit.
                if context != .installing {
                    Button(step.declineTitle(in: context), action: onDecline)
                        .buttonStyle(.plain)
                        .foregroundStyle(theme.muted)
                        .font(.system(size: 12))
                }

                Spacer()

                Button(actionTitle, action: onAsk)
                    .buttonStyle(ContextButtonStyle(role: .primary))
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    /// Named for where pressing it lands, which a refusal changes.
    ///
    /// macOS prompts once. After that `requestMicrophone` opens the pane
    /// instead, so a button still offering to ask is a button that does
    /// something else than it says — and it would say it directly under the
    /// line explaining that Settings is now the only way back.
    private var actionTitle: String {
        if status == .denied { return "Open System Settings" }
        return asked ? "Ask again" : step.actionTitle
    }

    /// Three states, three words for them, in the order they happen.
    private var eyebrow: String {
        if status == .denied { return "PERMISSION REFUSED" }
        return asked ? "WAITING FOR YOU" : "PERMISSION NEEDED"
    }

    /// macOS prompts once. After a refusal the only way back is the pane.
    private var deniedNote: String {
        step == .microphone
            ? "macOS only asks once. Turn it on for ParrotFlow in System Settings, under Privacy & Security."
            : "Tick ParrotFlow under Privacy & Security → Accessibility."
    }
}

// MARK: - The setup screen

/// Every size on the setup screen, on one scale.
///
/// The screen was drawn at the width of the permission screens and reads a
/// quarter larger than it did there — a list of eleven lines is not a paragraph
/// and a paragraph's type size is too small for it. One factor rather than a
/// second set of numbers, so the whole screen stays in proportion and there is
/// one thing to change.
enum SetupMetrics {
    static let scale: CGFloat = 1.25

    static func at(_ points: CGFloat) -> CGFloat { points * scale }

    /// Where the glyph column ends and the text column begins, so a note under
    /// a line and the bar under it both start where the name does.
    static var glyph: CGFloat { at(14) }
    static var gap: CGFloat { at(9) }
    static var indent: CGFloat { glyph + gap }
    /// The corner the card and the code field are cut with.
    static var radius: CGFloat { ContextRadius.panel }
    static var fieldRadius: CGFloat { ContextRadius.control }
}

/// Screen one: every model this launch is about to fetch, and what it costs.
///
/// A list and nothing else. Nothing on it has started yet, so nothing on it has
/// a state to draw — the spinner, the bar and the failures belong to the screen
/// after it, where there is something to report.
private struct ModelsPane: View {
    let onNext: () -> Void

    @EnvironmentObject private var downloads: ModelDownloads
    @Environment(\.contextPrimaryColor) private var primary

    private var theme: ContextTheme { .init(scheme: .dark, primaryHex: primary) }

    private func at(_ points: CGFloat) -> CGFloat { SetupMetrics.at(points) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Models")
                .font(.system(size: at(19), weight: .semibold, design: .rounded))
                .padding(.top, at(20))
                .padding(.bottom, at(7))

            Text("ParrotFlow will download these models in the background while you"
                + " finish setup.")
                .font(.system(size: at(13)))
                .fixedSize(horizontal: false, vertical: true)

            group(
                "Speech and sound",
                "These audio models process your voice, transform it into text and provide"
                    + " additional cues to correct transcription artifacts.",
                in: .sound
            )

            group(
                "Language",
                "These language models help ParrotFlow apply your vocabulary and correct"
                    + " transcription artifacts by understanding what you mean.",
                in: .language
            )

            Spacer(minLength: at(20))

            SetupFoot(title: "Download", action: onNext)
        }
    }

    /// A model a setting switched off is never fetched, so it is not on a list
    /// of what is about to be.
    @ViewBuilder
    private func group(
        _ name: String, _ blurb: String, in group: ModelDownload.Group
    ) -> some View {
        let rows = downloads.rows(in: group).filter {
            if case .off = $0.state { return false } else { return true }
        }
        if !rows.isEmpty {
            SetupGroup(name: name, blurb: blurb) {
                ForEach(rows) { row in
                    HStack(spacing: at(8)) {
                        Text(row.name).font(.system(size: at(12)))
                        Spacer(minLength: at(8))
                        Text(row.sizeLabel)
                            .font(.system(size: at(11)))
                            .monospacedDigit()
                            .foregroundStyle(theme.muted)
                    }
                    .padding(.vertical, at(6))
                }
            }
        }
    }
}

/// The screen the walk ends on: the one thing the app cannot install for you,
/// and then the state of everything it can.
///
/// While eSpeak NG is still a decision the title is its name. Once nothing is
/// left to install the title becomes the state, and the last line is the key to
/// hold. A permission that was switched off, a setting that turned dictation
/// off and a fetch that failed all take the title back — they are the three
/// things waiting cannot fix.
///
/// Nothing here starts a download. They start at launch in `warmModels` and
/// carry on with the window closed, which is why Done only waits for the models
/// a dictation needs.
private struct SetupPane: View {
    let micStatus: Permissions.Status
    let axStatus: Permissions.Status
    let hotkeyDisplay: String
    let hotkeyRegistered: Bool
    let context: PermissionsContext
    let espeak: PermissionsModel.EspeakPresence
    let onClose: () -> Void
    let onRetry: () -> Void
    let onInstallEspeak: () -> Void
    /// The screen before the tour rather than the one after it: it is about
    /// eSpeak NG and nothing else, and its button moves the walk on instead of
    /// closing the window.
    var asking = false

    @EnvironmentObject private var downloads: ModelDownloads
    @Environment(\.contextPrimaryColor) private var primary

    private var theme: ContextTheme { .init(scheme: .dark, primaryHex: primary) }

    private func at(_ points: CGFloat) -> CGFloat { SetupMetrics.at(points) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: at(19), weight: .semibold, design: .rounded))
                .padding(.top, at(20))
                .padding(.bottom, moment == .ready ? at(9) : at(7))

            invitation

            section

            Spacer(minLength: at(20))

            if showsBar { DownloadBar(fraction: downloads.shown) }

            SetupFoot(
                title: primaryTitle,
                prominent: moment != .espeak || espeak != .missing,
                disabled: waiting,
                action: primaryAction
            )
        }
    }

    // MARK: What the screen is saying

    private enum Moment {
        case permissionLost
        case dictationOff
        case somethingDidNotArrive
        /// The models are still coming and eSpeak NG is missing or landing.
        /// The card only ever shows in the time the downloads leave for it.
        case espeak
        case almostReady
        case ready
    }

    /// A permission first: it is the only one of these that cannot be fixed by
    /// waiting, and it is fixed somewhere else.
    ///
    /// An empty registry means `transcription.enabled` is false. `warmModels`
    /// declares every row before this window opens and returns before declaring
    /// any only on that one setting, so there is nothing else it can mean.
    private var moment: Moment {
        if lostPermission != nil { return .permissionLost }
        if downloads.rows.isEmpty { return .dictationOff }
        if downloads.blockingFailure != nil { return .somethingDidNotArrive }
        // The screen before the tour is about eSpeak NG whatever else is true.
        if asking { return .espeak }
        // Opened from the menu bar, eSpeak NG is the reason: the item only
        // appears while something is unfinished, and this is where the command
        // to install it lives. Ready would hide the one thing being asked for.
        if context == .revisiting, espeak != .found { return .espeak }
        // Setting up, Ready wins. eSpeak NG had its own screen before the
        // tour, and Done asks once more in its own alert.
        if downloads.speechIsIn { return .ready }
        return espeak == .found ? .almostReady : .espeak
    }

    private var lostPermission: PermissionStep? {
        if micStatus != .granted { return .microphone }
        if axStatus != .granted { return .accessibility }
        return nil
    }

    private var title: String {
        switch moment {
        // A setting that is off is a setting that was switched off, whether
        // the switch is in System Settings or in config.yaml.
        case .permissionLost, .dictationOff: return "Something was switched off"
        case .somethingDidNotArrive: return "Something did not arrive"
        case .espeak: return "eSpeak NG"
        case .almostReady: return "Almost ready"
        case .ready: return hotkeyRegistered ? "Ready" : "Almost ready"
        }
    }

    /// The models are still coming and nothing has gone wrong. Both the bar and
    /// the greyed button are that one condition.
    /// Greyed while a dictation would still fail. That is about Done, which
    /// closes the window: an app closed over a half-finished fetch is one that
    /// does not work yet.
    ///
    /// Never about Continue. That moves the walk on to the tour, which is what
    /// the wait is spent watching, so gating it on the download left nothing to
    /// press on a screen that had already been dealt with.
    private var waiting: Bool {
        guard !asking else { return false }
        return (moment == .espeak || moment == .almostReady) && !downloads.speechIsIn
    }

    /// The bar waits for eSpeak NG to be settled. While the card is up the
    /// screen is asking for one thing, and a bar under it is a second thing
    /// moving in the corner of the eye.
    private var showsBar: Bool { moment == .almostReady }

    /// The sentence under the title, and the key it ends on.
    ///
    /// The key is a bordered field rather than a word, so it cannot be read
    /// past — which means the sentence cannot be one `Text` that wraps around
    /// it. It breaks where the key starts instead.
    @ViewBuilder
    private var invitation: some View {
        VStack(alignment: .leading, spacing: at(6)) {
            if let lead {
                Text(lead)
                    .font(.system(size: at(12)))
                    .foregroundStyle(leadColour)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let (before, after) = keySentence, hotkeyRegistered {
                HStack(spacing: at(5)) {
                    Text(before)
                    ContextKeycap(text: hotkeyDisplay, size: SetupMetrics.at(12))
                    Text(after)
                }
                .font(.system(size: at(12)))
                .foregroundStyle(theme.muted)
            }
        }
        .padding(.bottom, at(4))
    }

    /// A caption under a title is dimmed. These are not captions: each one is
    /// the reason the screen is up, and the eSpeak one is a licence and what
    /// the library is for, which is the whole of what there is to decide.
    private var leadColour: Color {
        switch moment {
        case .espeak, .permissionLost, .somethingDidNotArrive: return theme.foreground
        case .dictationOff, .almostReady, .ready: return theme.muted
        }
    }

    private var lead: String? {
        switch moment {
        case .permissionLost:
            guard let step = lostPermission else { return nil }
            return "\(step.title) is switched off. Turn it back on in System Settings,"
                + " and this window updates itself."
        case .dictationOff:
            return "Dictation is switched off. Set transcription: enabled: true in"
                + " config.yaml, then reopen this window."
        case .somethingDidNotArrive:
            // The row that failed, not the first one a dictation waits on: a
            // voice detector that did not arrive must not be reported as a
            // speech model that did not arrive.
            guard let row = downloads.blockingFailure else { return nil }
            let opening = "\(row.name) could not be downloaded, and \(row.costOfFailure)."
            // The key line finishes this sentence. Without a hotkey there is no
            // key line, and it would end on "or".
            return hotkeyRegistered ? "\(opening) Try again, or" : "\(opening) Try again"
        case .espeak:
            return "A separate GPL-3 library. eSpeak helps ParrotFlow understand your"
                + " own terms, such as your work jargon and your teammates' names."
        case .almostReady:
            // Nothing under the title. The bar below says the same thing
            // without a sentence.
            return hotkeyRegistered ? nil : unregisteredHotkey
        case .ready:
            return hotkeyRegistered ? nil : unregisteredHotkey
        }
    }

    /// Both permissions are granted and the model is in, but the configured key
    /// never bound — another app already holds it, most likely. Naming the key
    /// it wanted would tell someone to press a key that does nothing.
    private var unregisteredHotkey: String {
        "ParrotFlow's hotkey isn't registered. Check hotkey.key in config.yaml, "
            + "then reopen this window from the menu bar."
    }

    private var keySentence: (String, String)? {
        switch moment {
        case .permissionLost, .dictationOff, .espeak, .almostReady: return nil
        case .somethingDidNotArrive: return ("hold", "later and it tries again on its own.")
        case .ready: return ("Hold", "and start dictating.")
        }
    }

    /// A failure nobody is waiting on stays off this screen. Only a model a
    /// dictation waits for reaches the foot.
    private var primaryTitle: String {
        if asking { return "Continue" }
        guard moment == .somethingDidNotArrive else { return "Done" }
        return downloads.blockingFailure?.state.failure?.retryTitle ?? "Done"
    }

    private func primaryAction() {
        if moment == .somethingDidNotArrive,
           downloads.blockingFailure?.state.failure?.retryTitle != nil {
            onRetry()
        } else {
            onClose()
        }
    }

    @ViewBuilder
    private var section: some View {
        if moment == .espeak {
            switch espeak {
            case .missing:
                EspeakCard(onInstall: onInstallEspeak).padding(.top, at(16))
            case .opening:
                EspeakWaitingCard().padding(.top, at(16))
            case .found:
                EmptyView()
            }
        }
        // Under whatever else is here, and on every moment: a model that did
        // not arrive is worth saying whether or not there is a screen about it.
        if !downloads.quietFailures.isEmpty {
            QuietFailureNote(rows: downloads.quietFailures).padding(.top, at(16))
        }
    }
}

/// A heading, the sentence that says what the group is for, and its lines.
private struct SetupGroup<Content: View>: View {
    let name: String
    var blurb: String?
    @ViewBuilder var lines: Content
    @Environment(\.contextPrimaryColor) private var primary

    private var theme: ContextTheme { .init(scheme: .dark, primaryHex: primary) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name)
                .font(.system(size: SetupMetrics.at(10), weight: .medium, design: .monospaced))
                .foregroundStyle(theme.accent)
                .padding(.bottom, SetupMetrics.at(4))
            // The group carries the explanation, so the lines are bare: a name
            // and a size.
            if let blurb {
                Text(blurb)
                    .font(.system(size: SetupMetrics.at(11)))
                    .foregroundStyle(theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, SetupMetrics.at(5))
            }
            lines
        }
        .padding(.top, SetupMetrics.at(14))
    }
}

/// The one button every screen in the walk ends on.
///
/// There is no second one. The walk has no cancel in it: a first run is not
/// something to back out of half way, and the only way out is quitting the app,
/// which macOS already offers.
private struct SetupFoot: View {
    let title: String
    /// Plain while a card on the same screen is asking for something. Two blue
    /// buttons is two things to press first.
    var prominent = true
    /// Greyed while a dictation is still waiting on a download. A button that
    /// closes the window over a half-finished fetch leaves an app that does not
    /// work yet.
    var disabled = false
    let action: () -> Void

    var body: some View {
        HStack {
            Spacer()
            Group {
                if prominent, !disabled {
                    Button(title, action: action)
                        .buttonStyle(ContextButtonStyle(role: .primary))
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button(title, action: action)
                        .buttonStyle(ContextButtonStyle())
                }
            }
            .controlSize(.large)
            .disabled(disabled)
            // SwiftUI greys a disabled button by a hair. On the one screen whose
            // whole job is saying "not yet", the button has to look like it.
            .opacity(disabled ? 0.45 : 1)
        }
    }
}

/// Every fetch as one bar.
///
/// No number, and no bar per model: one bar answers "is this nearly done" in a
/// single look, and a percentage is a claim about the network that goes wrong
/// the moment the connection does.
private struct DownloadBar: View {
    let fraction: Double
    @Environment(\.contextPrimaryColor) private var primary

    private var theme: ContextTheme { .init(scheme: .dark, primaryHex: primary) }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(theme.foreground.opacity(0.12))
                Capsule()
                    .fill(theme.accent)
                    .frame(width: geometry.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: SetupMetrics.at(5))
        .padding(.bottom, SetupMetrics.at(14))
    }
}

/// The command that installs eSpeak NG, and the two ways to run it.
///
/// A card because it is the one thing in the walk that asks for a decision.
/// Amber because the decision is not urgent: an absent eSpeak NG costs some
/// names, not the feature — CharsiuG2P covers the base case.
private struct EspeakCard: View {
    let onInstall: () -> Void

    @State private var copied = false
    @Environment(\.contextPrimaryColor) private var primary

    private var theme: ContextTheme { .init(scheme: .dark, primaryHex: primary) }

    var body: some View {
        VStack(alignment: .leading, spacing: SetupMetrics.at(5)) {
            Text("Run the following command to install")
                .font(.system(size: SetupMetrics.at(12), weight: .semibold))
                .foregroundStyle(theme.accent)
                .fixedSize(horizontal: false, vertical: true)

            // With no Homebrew the chained one-liner is 140 characters. Inside
            // a sentence it is unreadable and unselectable, so it gets a field
            // of its own.
            Text(EspeakInstall.command)
                .font(.system(size: SetupMetrics.at(10), design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, SetupMetrics.at(8))
                .padding(.vertical, SetupMetrics.at(7))
                .background(
                    theme.controlFill,
                    in: RoundedRectangle(
                        cornerRadius: SetupMetrics.fieldRadius, style: .continuous
                    )
                )
                .padding(.vertical, SetupMetrics.at(2))

            HStack(spacing: SetupMetrics.at(10)) {
                Button("Install with Terminal", action: onInstall)
                    .buttonStyle(ContextButtonStyle(role: .primary))
                Button(copied ? "Copied" : "Copy the command") {
                    EspeakInstall.copyCommand()
                    copied = true
                }
                .buttonStyle(ContextButtonStyle())
            }
            .padding(.top, SetupMetrics.at(2))
        }
        .padding(.horizontal, SetupMetrics.at(11))
        .padding(.top, SetupMetrics.at(9))
        .padding(.bottom, SetupMetrics.at(10))
        .background(
            theme.caution.opacity(0.12),
            in: RoundedRectangle(cornerRadius: SetupMetrics.radius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: SetupMetrics.radius, style: .continuous)
                .strokeBorder(theme.caution.opacity(0.6), lineWidth: SetupMetrics.at(1))
        }
    }
}

/// The models that did not arrive and that nothing waits for.
///
/// No button. Each of these is fetched again on the dictation that first needs
/// it — the fetch clears its own handle when it fails, see
/// `Transcriber.warmSlotModel` — so the only thing to say is what is missing,
/// what it costs until then, and that nobody has to do anything.
///
/// A blocking failure never reaches here. That one owns the title, the sentence
/// and the retry, because without it nothing transcribes at all.
private struct QuietFailureNote: View {
    let rows: [ModelDownload]
    @Environment(\.contextPrimaryColor) private var primary

    private var theme: ContextTheme { .init(scheme: .dark, primaryHex: primary) }

    var body: some View {
        VStack(alignment: .leading, spacing: SetupMetrics.at(5)) {
            Text(rows.count == 1 ? "One model did not arrive" : "\(rows.count) models did not arrive")
                .font(.system(size: SetupMetrics.at(12), weight: .semibold))
            ForEach(rows) { row in
                Text("\(row.name) — \(row.costOfFailure).")
                    .font(.system(size: SetupMetrics.at(11)))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("ParrotFlow downloads each of them again the first time it needs"
                + " one. Nothing to do.")
                .font(.system(size: SetupMetrics.at(11)))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(theme.caution)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SetupMetrics.at(11))
        .padding(.vertical, SetupMetrics.at(10))
        .background(
            theme.caution.opacity(0.12),
            in: RoundedRectangle(cornerRadius: SetupMetrics.radius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: SetupMetrics.radius, style: .continuous)
                .strokeBorder(theme.caution.opacity(0.6), lineWidth: SetupMetrics.at(1))
        }
    }
}

/// While Terminal has it.
///
/// Nothing to press. The binary is looked for on the same tick that looks for a
/// ticked checkbox, so an install in Terminal lands on this screen by itself.
private struct EspeakWaitingCard: View {
    @State private var spinning = false
    @Environment(\.contextPrimaryColor) private var primary

    private var theme: ContextTheme { .init(scheme: .dark, primaryHex: primary) }

    var body: some View {
        HStack(alignment: .top, spacing: SetupMetrics.gap) {
            Circle()
                .trim(from: 0, to: 0.72)
                .stroke(
                    theme.accent,
                    style: StrokeStyle(lineWidth: SetupMetrics.at(1.6), lineCap: .round)
                )
                .frame(width: SetupMetrics.at(10), height: SetupMetrics.at(10))
                .rotationEffect(.degrees(spinning ? 360 : 0))
                .padding(.top, SetupMetrics.at(2))
                .onAppear {
                    withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) {
                        spinning = true
                    }
                }

            VStack(alignment: .leading, spacing: SetupMetrics.at(4)) {
                // Homebrew asks before it does anything, and a window that only
                // says "installing" reads as one nobody has to answer. So this
                // is the line that has to be read, and it is set first and
                // heavier than the one saying what is happening.
                Text("Terminal will ask you to confirm.")
                    .font(.system(size: SetupMetrics.at(12), weight: .semibold))
                Text("It is installing now. This screen notices on its own when"
                    + " it lands.")
                    .font(.system(size: SetupMetrics.at(11)))
            }
            .foregroundStyle(theme.caution)
            .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, SetupMetrics.at(11))
        .padding(.vertical, SetupMetrics.at(10))
        .background(
            theme.caution.opacity(0.12),
            in: RoundedRectangle(cornerRadius: SetupMetrics.radius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: SetupMetrics.radius, style: .continuous)
                .strokeBorder(theme.caution.opacity(0.6), lineWidth: SetupMetrics.at(1))
        }
    }
}
