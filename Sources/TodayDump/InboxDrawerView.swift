import AppKit
import SwiftUI
import TodayDumpCore

struct InboxDrawerView: View {
    @Bindable var store: DumpStore
    @Bindable var uiState: DrawerUIState

    let drawerWidth: CGFloat
    let earWidth: CGFloat
    let onRequestExpand: () -> Void
    let onRequestCollapse: () -> Void
    let onOpenSettings: () -> Void

    @State private var captureText: String = ""
    /// Default capture mode is Todo; press Tab to toggle Todo <-> Note.
    @State private var isTodoMode: Bool = true
    @State private var activeFilter: InboxFilter = .all

    @State private var newBig3Text: String = ""
    @State private var isAddingBig3Inline: Bool = false
    @State private var editingBig3ID: UUID? = nil
    @State private var editingBig3Text: String = ""
    @State private var draggingBig3ID: UUID? = nil
    @State private var big3DragTranslationY: CGFloat = 0
    @State private var big3DragAccumulatedStepY: CGFloat = 0
    @State private var big3DidReorderDuringDrag: Bool = false

    @State private var editingInboxID: UUID? = nil
    @State private var editingInboxText: String = ""
    @State private var draggingInboxID: UUID? = nil
    @State private var inboxDragTranslationY: CGFloat = 0
    @State private var inboxDragAccumulatedStepY: CGFloat = 0
    @State private var inboxDidReorderDuringDrag: Bool = false

    @State private var hoveringInboxID: UUID? = nil
    @State private var hoveringBig3ID: UUID? = nil
    @State private var hoveringArchiveItemID: UUID? = nil
    @State private var hoveringArchiveDayKey: String? = nil
    @State private var syncedArchiveItemIDs: Set<UUID> = []

    enum PendingDeleteTarget: Equatable {
        case big3(UUID)
        case inbox(UUID)
    }
    @State private var pendingDelete: PendingDeleteTarget? = nil
    /// Completed todos stay hidden until the eye toggle is switched on.
    @State private var showCompletedInbox: Bool = false
    /// Just-checked todos that stay on screen briefly so the check is seen before they hide.
    @State private var lingeringDoneInboxIDs: Set<UUID> = []
    @State private var pendingDeleteResetTask: Task<Void, Never>? = nil
    @State private var lastAppendedInboxID: UUID? = nil

    enum ReminderEditTarget: Equatable {
        case big3(UUID)
        case inbox(UUID)
    }
    @State private var editingReminder: ReminderEditTarget? = nil
    @State private var reminderInputText: String = ""
    @State private var reminderInputInvalid: Bool = false

    enum MentionContext: Equatable {
        case capture
        case big3
        case editBig3(UUID)
        case editInbox(UUID)
    }
    @State private var pendingCaptureReminder: ReminderTime? = nil
    @State private var pendingBig3Reminder: ReminderTime? = nil
    @State private var manualCaptureMentionOpen: Bool = false
    @State private var manualBig3MentionOpen: Bool = false
    @State private var dismissedCaptureMentionText: String? = nil
    @State private var dismissedBig3MentionText: String? = nil
    @State private var dismissedEditMentionText: String? = nil
    @State private var mentionSelectedIndex: Int = 0
    @State private var mentionUserNavigated: Bool = false

    enum FocusTarget: Hashable {
        case capture
        case newBig3
        case editBig3(UUID)
        case editInbox(UUID)
        case reminderInput
    }
    @FocusState private var focusTarget: FocusTarget?

    private let accentGold = Color(red: 0.96, green: 0.76, blue: 0.42)
    private let doneGreen = Color(red: 0.20, green: 0.83, blue: 0.60)
    private let deleteRed = Color(red: 0.94, green: 0.32, blue: 0.30)
    private let alertRed = Color(red: 1.0, green: 0.34, blue: 0.34)
    private let obsidianBlack = Color(red: 0.02, green: 0.02, blue: 0.025)

    private var t: L10n { store.l10n }

    private var lockedCaptureKind: InboxKind? {
        switch activeFilter {
        case .all: return nil
        case .todo: return .todo
        case .note: return .note
        }
    }

    private var effectiveTodoMode: Bool {
        if let locked = lockedCaptureKind {
            return locked == .todo
        }
        if !isTodoMode && CaptureParser.detectsTodoPrefix(captureText) {
            return true
        }
        return isTodoMode
    }

    private var capturePlaceholderText: String {
        switch activeFilter {
        case .all:
            return effectiveTodoMode ? t.captureTodoPlaceholder : t.captureNotePlaceholder
        case .todo:
            return t.captureTodoLockedPlaceholder
        case .note:
            return t.captureNoteLockedPlaceholder
        }
    }

    private var activeCaptureMentionMatch: ReminderMentionMatch? {
        guard effectiveTodoMode, dismissedCaptureMentionText != captureText else { return nil }
        return ReminderTime.activeMention(in: captureText)
    }

    private var activeBig3MentionMatch: ReminderMentionMatch? {
        guard dismissedBig3MentionText != newBig3Text else { return nil }
        return ReminderTime.activeMention(in: newBig3Text)
    }

    /// `@` mention inside the inline edit field of an existing Big 3 item or Todo.
    private var activeEditMention: (context: MentionContext, match: ReminderMentionMatch)? {
        switch focusTarget {
        case let .editBig3(id) where editingBig3ID == id:
            guard dismissedEditMentionText != editingBig3Text,
                  let match = ReminderTime.activeMention(in: editingBig3Text) else { return nil }
            return (.editBig3(id), match)
        case let .editInbox(id) where editingInboxID == id:
            guard store.document.inbox.first(where: { $0.id == id })?.kind == .todo,
                  dismissedEditMentionText != editingInboxText,
                  let match = ReminderTime.activeMention(in: editingInboxText) else { return nil }
            return (.editInbox(id), match)
        default:
            return nil
        }
    }

    private var activeMentionContext: MentionContext? {
        if focusTarget == .capture, effectiveTodoMode, (activeCaptureMentionMatch != nil || manualCaptureMentionOpen) {
            return .capture
        }
        if focusTarget == .newBig3, (activeBig3MentionMatch != nil || manualBig3MentionOpen) {
            return .big3
        }
        return activeEditMention?.context
    }

    private var activeMentionMatch: ReminderMentionMatch? {
        switch activeMentionContext {
        case .capture: return activeCaptureMentionMatch
        case .big3: return activeBig3MentionMatch
        case .editBig3, .editInbox: return activeEditMention?.match
        case nil: return nil
        }
    }

    private var activeMentionSuggestions: [ReminderSuggestion] {
        guard activeMentionContext != nil else { return [] }
        return ReminderTime.suggestions(
            forQuery: activeMentionMatch?.query ?? "",
            now: store.currentNow(),
            timeZone: store.activeTimeZone,
            limit: 4
        )
    }

    private var isMentionPopupVisible: Bool {
        activeMentionContext != nil && !activeMentionSuggestions.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            morphingShell
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: captureText) { _, newValue in
            uiState.hasActiveDraftText = !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || pendingCaptureReminder != nil
            if dismissedCaptureMentionText != nil && dismissedCaptureMentionText != newValue {
                dismissedCaptureMentionText = nil
            }
            if manualCaptureMentionOpen && ReminderTime.activeMention(in: newValue) != nil {
                manualCaptureMentionOpen = false
            }
            mentionSelectedIndex = 0
            mentionUserNavigated = false
            syncMentionUIState()
        }
        .onChange(of: newBig3Text) { _, newValue in
            if dismissedBig3MentionText != nil && dismissedBig3MentionText != newValue {
                dismissedBig3MentionText = nil
            }
            if manualBig3MentionOpen && ReminderTime.activeMention(in: newValue) != nil {
                manualBig3MentionOpen = false
            }
            mentionSelectedIndex = 0
            mentionUserNavigated = false
            syncMentionUIState()
        }
        .onChange(of: editingBig3Text) { _, newValue in
            handleEditMentionTextChange(newValue)
        }
        .onChange(of: editingInboxText) { _, newValue in
            handleEditMentionTextChange(newValue)
        }
        .onChange(of: manualCaptureMentionOpen) { _, _ in
            mentionSelectedIndex = 0
            mentionUserNavigated = false
            syncMentionUIState()
        }
        .onChange(of: manualBig3MentionOpen) { _, _ in
            mentionSelectedIndex = 0
            mentionUserNavigated = false
            syncMentionUIState()
        }
        .onChange(of: isTodoMode) { _, _ in
            if !effectiveTodoMode {
                manualCaptureMentionOpen = false
                pendingCaptureReminder = nil
            }
            syncMentionUIState()
        }
        .onChange(of: uiState.reminderMentionMoveTrigger.token) { _, _ in
            let suggestions = activeMentionSuggestions
            guard !suggestions.isEmpty else { return }
            let count = suggestions.count
            let current = min(max(0, mentionSelectedIndex), count - 1)
            let cols = min(2, count)
            let step: Int = switch uiState.reminderMentionMoveTrigger.direction {
            case .left: -1
            case .right: 1
            case .up: -cols
            case .down: cols
            }
            mentionSelectedIndex = (current + step + count) % count
            mentionUserNavigated = true
            syncMentionUIState()
        }
        .onChange(of: uiState.reminderMentionConfirmTrigger) { _, _ in
            guard let ctx = activeMentionContext else { return }
            let suggestions = activeMentionSuggestions
            guard !suggestions.isEmpty else { return }
            let clamped = min(max(0, mentionSelectedIndex), suggestions.count - 1)
            applyMentionSuggestion(suggestions[clamped], context: ctx)
        }
        .onChange(of: uiState.reminderMentionDismissTrigger) { _, _ in
            dismissActiveMention()
        }
        .onChange(of: isAddingBig3Inline) { _, _ in
            uiState.isEditingInline = isAddingBig3Inline || editingBig3ID != nil || editingInboxID != nil || editingReminder != nil
        }
        .onChange(of: editingBig3ID) { _, _ in
            uiState.isEditingInline = isAddingBig3Inline || editingBig3ID != nil || editingInboxID != nil || editingReminder != nil
        }
        .onChange(of: editingInboxID) { _, _ in
            uiState.isEditingInline = isAddingBig3Inline || editingBig3ID != nil || editingInboxID != nil || editingReminder != nil
        }
        .onChange(of: editingReminder) { _, _ in
            uiState.isEditingInline = isAddingBig3Inline || editingBig3ID != nil || editingInboxID != nil || editingReminder != nil
        }
        .onChange(of: uiState.dragEndTrigger) { _, _ in
            resetAllDragStates()
        }
        .onChange(of: uiState.cancelInlineEditTrigger) { _, _ in
            withAnimation(.easeOut(duration: 0.14)) {
                isAddingBig3Inline = false
                editingBig3ID = nil
                editingInboxID = nil
                editingReminder = nil
                reminderInputText = ""
                reminderInputInvalid = false
                newBig3Text = ""
            }
            focusTarget = .capture
        }
        .onChange(of: pendingDelete) { _, newValue in
            uiState.hasPendingDeleteConfirmation = newValue != nil
        }
        .onChange(of: uiState.cancelDeleteConfirmationTrigger) { _, _ in
            disarmDelete()
        }
        .onChange(of: activeFilter) { _, _ in
            disarmDelete()
            if !effectiveTodoMode {
                manualCaptureMentionOpen = false
                pendingCaptureReminder = nil
            }
            syncMentionUIState()
        }
        .onChange(of: uiState.showArchiveView) { _, _ in
            disarmDelete()
        }
        .onChange(of: uiState.focusCaptureTrigger) { _, _ in
            focusTarget = .capture
        }
        .onChange(of: uiState.toggleCaptureModeTrigger) { _, _ in
            guard lockedCaptureKind == nil else {
                focusTarget = .capture
                return
            }
            withAnimation(.easeOut(duration: 0.14)) {
                isTodoMode.toggle()
            }
            focusTarget = .capture
        }
        .onChange(of: uiState.focusBig3IndexTrigger.token) { _, _ in
            let idx = uiState.focusBig3IndexTrigger.index
            if store.document.big3Items.indices.contains(idx) {
                let completed = store.toggleBig3(at: idx)
                if completed { performCompletionFeedback() }
            } else if store.canAddBig3 {
                isAddingBig3Inline = true
                focusTarget = .newBig3
            }
        }
        .onChange(of: focusTarget) { oldValue, newValue in
            // Auto-save inline edits when clicking elsewhere / losing focus (Esc clears editingID first to cancel)
            if case let .editInbox(id) = oldValue, newValue != .editInbox(id), editingInboxID == id {
                store.updateInboxText(id, text: editingInboxText)
                editingInboxID = nil
            }
            if case let .editBig3(id) = oldValue, newValue != .editBig3(id), editingBig3ID == id {
                store.updateBig3(id: id, text: editingBig3Text)
                editingBig3ID = nil
            }
            if newValue != .capture {
                manualCaptureMentionOpen = false
            }
            if newValue != .newBig3 {
                manualBig3MentionOpen = false
            }
            syncMentionUIState()
        }
        .onChange(of: uiState.scrollToReminderTrigger.token) { _, _ in
            if let inboxID = uiState.scrollToReminderTrigger.id {
                if activeFilter == .note {
                    activeFilter = .all
                }
                lastAppendedInboxID = inboxID
            }
        }
        .onChange(of: uiState.isExpanded) { _, expanded in
            if !expanded {
                // Save any active inline edit when dismissing drawer by clicking outside
                if let id = editingInboxID {
                    store.updateInboxText(id, text: editingInboxText)
                }
                if let id = editingBig3ID {
                    store.updateBig3(id: id, text: editingBig3Text)
                }
                focusTarget = nil
                editingBig3ID = nil
                editingInboxID = nil
                editingReminder = nil
                reminderInputText = ""
                reminderInputInvalid = false
                manualCaptureMentionOpen = false
                manualBig3MentionOpen = false
                dismissedCaptureMentionText = nil
                dismissedBig3MentionText = nil
                mentionUserNavigated = false
                uiState.isReminderMentionOpen = false
                uiState.shouldInterceptReturnForMention = false
                isAddingBig3Inline = false
                resetAllDragStates()
                syncedArchiveItemIDs.removeAll()
                disarmDelete()
                uiState.isDraggingItem = false
                uiState.isEditingInline = false
            }
        }
    }

    // MARK: - Unified Fluid Morphing Obsidian Shell

    private var morphingShell: some View {
        let hasActiveReminder = store.primaryActiveReminder != nil
        let isPopped = !uiState.isExpanded && uiState.isReminderPopped && hasActiveReminder
        let topEarRadius: CGFloat = uiState.isExpanded ? earWidth : 10
        let bottomRadius: CGFloat = uiState.isExpanded ? 22 : (isPopped ? 15 : 11)
        let isDetached = uiState.isDetached
        let shape = DrawerSilhouetteShape(
            topCornerRadius: topEarRadius,
            bottomCornerRadius: bottomRadius,
            isDetached: isDetached
        )
        let collapsedDisplayWidth = uiState.compactWidth + (isPopped ? uiState.reminderPopExtraWidth : 0)
        let collapsedDisplayHeight = uiState.compactHeight + (isPopped ? uiState.reminderPopExtraHeight : 0)
        let targetWidth = uiState.isExpanded ? (drawerWidth + earWidth * 2) : collapsedDisplayWidth
        let headerHeight = uiState.isExpanded
            ? (isDetached ? 36 : max(uiState.compactHeight, 34))
            : collapsedDisplayHeight

        return VStack(spacing: 0) {
            ZStack {
                collapsedTopStrip(earInset: 10, isPopped: isPopped)
                    .frame(width: collapsedDisplayWidth, height: collapsedDisplayHeight)
                    .opacity(uiState.isExpanded || isDetached ? 0 : 1)
                    .animation(
                        uiState.isExpanded
                            ? .easeOut(duration: 0.14)
                            : .easeOut(duration: 0.22).delay(0.10),
                        value: uiState.isExpanded
                    )
                    .allowsHitTesting(!uiState.isExpanded)

                bezelHeader
                    .frame(width: drawerWidth)
                    .padding(.horizontal, earWidth)
                    .opacity(uiState.isExpanded ? 1 : 0)
                    .animation(
                        uiState.isExpanded
                            ? .easeOut(duration: 0.26).delay(0.08)
                            : .easeIn(duration: 0.12),
                        value: uiState.isExpanded
                    )
                    .allowsHitTesting(uiState.isExpanded)
            }
            .frame(width: targetWidth, height: headerHeight)
            .clipped()

            if uiState.isExpanded {
                VStack(spacing: 0) {
                    if uiState.showArchiveView {
                        archiveView
                            .transition(.opacity)
                    } else {
                        mainInboxView
                            .transition(.opacity)
                    }

                    footerBar
                }
                .frame(width: drawerWidth)
                .padding(.horizontal, earWidth)
                .compositingGroup()
                .transition(
                    .asymmetric(
                        insertion: .opacity
                            .combined(with: .scale(scale: 0.975, anchor: .top))
                            .combined(with: .offset(y: -8))
                            .animation(.easeOut(duration: 0.28).delay(0.07)),
                        removal: .opacity
                            .animation(.easeIn(duration: 0.14))
                    )
                )
            }
        }
        .frame(width: targetWidth, alignment: .top)
        .background(obsidianBlack)
        .clipShape(shape)
        .overlay(
            shape
                .strokeBorder(
                    LinearGradient(
                        colors: (!uiState.isExpanded && hasActiveReminder)
                            ? [
                                alertRed.opacity(isPopped ? 0.56 : 0.24),
                                alertRed.opacity(isPopped ? 0.42 : 0.20),
                                alertRed.opacity(isPopped ? 0.34 : 0.14)
                            ]
                            : [
                                Color.white.opacity(uiState.isExpanded ? 0.05 : (uiState.isHoveringTrigger ? 0.14 : 0.04)),
                                Color.white.opacity(uiState.isExpanded ? 0.10 : 0.04),
                                Color.white.opacity(uiState.isExpanded ? 0.06 : 0.04)
                            ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: (!uiState.isExpanded && hasActiveReminder) ? (isPopped ? 1.0 : 0.7) : 0.6
                )
        )
        .shadow(
            color: isPopped ? alertRed.opacity(0.28) : (isDetached ? Color.black.opacity(0.32) : .clear),
            radius: isPopped ? 10 : (isDetached ? 12 : 0),
            x: 0,
            y: isPopped ? 3 : (isDetached ? 5 : 0)
        )
        .overlay(alignment: .bottom) {
            if uiState.isExpanded, let message = store.transientMessage {
                Text(message)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(
                        Capsule()
                            .fill(Color(red: 0.12, green: 0.13, blue: 0.16))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
                    )
                    .padding(.bottom, 30)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.easeOut(duration: 0.18), value: store.transientMessage)
        .animation(.spring(response: 0.26, dampingFraction: 0.88), value: uiState.showArchiveView)
    }

    // MARK: - Collapsed Ambient Top Strip (Active Reminder overrides Focus / Dots in vivid red)

    private func collapsedTopStrip(earInset: CGFloat, isPopped: Bool) -> some View {
        let safeHorizontalPadding = earInset + 12
        let activeReminder = store.primaryActiveReminder
        let focusLabel = store.collapsedFocusLabel

        return HStack(spacing: 0) {
            if let activeReminder {
                let reminderLabel = store.collapsedReminderLabel ?? activeReminder.text
                let timeLabel = activeReminder.reminderTime.formatted

                if uiState.hasCameraHousing {
                    HStack(spacing: 4.5) {
                        Circle()
                            .fill(alertRed)
                            .frame(width: isPopped ? 5.5 : 4.5, height: isPopped ? 5.5 : 4.5)
                            .shadow(color: alertRed.opacity(0.9), radius: isPopped ? 4.5 : 2.5)
                        Text(reminderLabel)
                            .font(.system(size: isPopped ? 11.5 : 11, weight: .semibold))
                            .foregroundStyle(alertRed)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Spacer()
                        .frame(width: max(uiState.cameraHousingWidth, 140))

                    HStack(spacing: 4) {
                        Text(timeLabel)
                            .font(.system(size: isPopped ? 11.5 : 11, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(alertRed)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                } else {
                    HStack(spacing: 4.5) {
                        Circle()
                            .fill(alertRed)
                            .frame(width: isPopped ? 5.5 : 4.5, height: isPopped ? 5.5 : 4.5)
                            .shadow(color: alertRed.opacity(0.9), radius: isPopped ? 4.5 : 2.5)
                        Text(reminderLabel)
                            .font(.system(size: isPopped ? 11.5 : 11, weight: .semibold))
                            .foregroundStyle(alertRed)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    Spacer(minLength: 10)

                    Text(timeLabel)
                        .font(.system(size: isPopped ? 11.5 : 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(alertRed)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            } else if uiState.hasCameraHousing {
                HStack(spacing: 5) {
                    if let focusLabel {
                        Text(focusLabel)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(accentGold)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    } else if uiState.isHoveringTrigger {
                        Circle()
                            .fill(accentGold.opacity(0.8))
                            .frame(width: 4.5, height: 4.5)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Spacer()
                    .frame(width: max(uiState.cameraHousingWidth, 140))

                HStack(spacing: 5) {
                    ambientBig3Dots
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                if let focusLabel {
                    Text(focusLabel)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(accentGold)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                } else {
                    Text("Today")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.62))
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                ambientBig3Dots
            }
        }
        .padding(.horizontal, safeHorizontalPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture {
            onRequestExpand()
        }
    }

    private var ambientBig3Dots: some View {
        let items = store.document.big3Items
        let dotCount = items.isEmpty ? 3 : items.count

        return HStack(spacing: 4.5) {
            ForEach(0..<dotCount, id: \.self) { idx in
                let item = idx < items.count ? items[idx] : nil
                let isDone = item?.isDone == true
                let isFocused = (item?.isFocused == true) && !isDone
                let isActive = item != nil

                Circle()
                    .fill(
                        isDone
                            ? doneGreen
                            : (isFocused ? accentGold : (isActive ? Color.white.opacity(0.28) : Color.white.opacity(0.14)))
                    )
                    .frame(width: 5.5, height: 5.5)
                    .shadow(
                        color: isDone
                            ? doneGreen.opacity(0.75)
                            : (isFocused ? accentGold.opacity(0.8) : .clear),
                        radius: 3.5
                    )
                    .scaleEffect((isDone || isFocused) ? 1.1 : 1.0)
                    .animation(.spring(response: 0.28, dampingFraction: 0.72), value: isDone)
                    .animation(.spring(response: 0.28, dampingFraction: 0.72), value: isFocused)
            }
        }
    }

    // MARK: - Top Bezel Header (Camera-Safe: Left Date + Right Pin & Settings only)

    private var bezelHeader: some View {
        let inDetail = uiState.showArchiveView && uiState.selectedArchiveDateKey != nil

        return HStack(spacing: 8) {
            Button {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
                    if inDetail {
                        uiState.selectedArchiveDateKey = nil
                    } else {
                        uiState.showArchiveView.toggle()
                        if !uiState.showArchiveView {
                            uiState.selectedArchiveDateKey = nil
                            syncedArchiveItemIDs.removeAll()
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: uiState.showArchiveView ? "chevron.left" : "calendar")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(uiState.showArchiveView ? accentGold : Color.white.opacity(0.45))
                    Text(
                        inDetail
                            ? t.archiveListTitle
                            : (uiState.showArchiveView ? t.backToToday : t.headerDate(for: Date(), timeZone: store.activeTimeZone))
                    )
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.68))
                    .lineLimit(1)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.white.opacity(uiState.showArchiveView ? 0.08 : 0.0))
                )
            }
            .buttonStyle(.plain)
            .help(inDetail ? t.archiveListTitle : (uiState.showArchiveView ? t.backToToday : t.openArchiveHelp))

            Spacer()

            HStack(spacing: 6) {
                Button {
                    uiState.isPinned.toggle()
                } label: {
                    Image(systemName: uiState.isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(uiState.isPinned ? accentGold : Color.white.opacity(0.38))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(uiState.isPinned ? t.unpinHelp : t.pinHelp)

                Button {
                    onOpenSettings()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.38))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(t.settingsHelp)
            }
        }
        .padding(.horizontal, 16)
    }

    // MARK: - Main Inbox Body

    private var mainInboxView: some View {
        VStack(spacing: 0) {
            if let carryover = store.document.pendingCarryover {
                morningWhisperBanner(carryover)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 8)
            }

            big3Section
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 12)

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 0.5)
                .padding(.horizontal, 16)

            inboxSection
                .padding(.horizontal, 16)
                .padding(.top, 11)
                .padding(.bottom, 6)
        }
    }

    // MARK: - Morning Whisper

    private func morningWhisperBanner(_ carryover: MorningCarryover) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "sun.horizon")
                .font(.system(size: 11.5))
                .foregroundStyle(accentGold.opacity(0.85))

            Text(t.morningUnfinished(carryover.totalCount))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.76))

            Spacer()

            Button(t.carryOver) {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                    store.acceptMorningCarryover()
                }
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(accentGold)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(accentGold.opacity(0.14)))

            Button(t.clearWhisper) {
                withAnimation(.easeOut(duration: 0.2)) {
                    store.dismissMorningCarryover()
                }
            }
            .buttonStyle(.plain)
            .font(.system(size: 11))
            .foregroundStyle(Color.white.opacity(0.42))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(accentGold.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(accentGold.opacity(0.18), lineWidth: 0.5)
                )
        )
    }

    // MARK: - Section 1: Big 3 Crown

    private var big3Section: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("BIG 3")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(1.1)
                    .foregroundStyle(accentGold.opacity(0.88))

                if !store.document.big3Items.isEmpty {
                    Text("\(store.completedBig3Count) / \(store.activeBig3Count)")
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Color.white.opacity(0.32))
                }

                Spacer()

                if store.document.big3Items.isEmpty, !store.previousDayBig3Candidates.isEmpty {
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                            _ = store.fillBig3FromPreviousDay()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 9, weight: .semibold))
                            Text(t.useYesterdayBig3(store.previousDayBig3Candidates.count))
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .foregroundStyle(accentGold.opacity(0.92))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(accentGold.opacity(0.13)))
                    }
                    .buttonStyle(.plain)
                    .help(t.useYesterdayHelp)
                }

                if !store.document.big3Items.isEmpty && store.canAddBig3 {
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            isAddingBig3Inline.toggle()
                        }
                        if isAddingBig3Inline {
                            focusTarget = .newBig3
                        }
                    } label: {
                        Image(systemName: isAddingBig3Inline ? "minus" : "plus")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.45))
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(Color.white.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                    .help(t.addBig3Help)
                }
            }

            if store.document.big3Items.isEmpty {
                big3QuickAddRow(placeholder: t.big3StarterPlaceholder)
            } else {
                VStack(spacing: 5) {
                    ForEach(Array(store.document.big3Items.enumerated()), id: \.element.id) { index, item in
                        big3ItemRow(item: item, index: index)
                    }

                    if isAddingBig3Inline && store.canAddBig3 {
                        big3QuickAddRow(placeholder: t.big3AddPlaceholder)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .coordinateSpace(name: "big3List")
            }
        }
    }

    private func big3QuickAddRow(placeholder: String) -> some View {
        let inlinePreview = CaptureParser.detectReminderPreview(newBig3Text, isTodo: true)
        let displayedReminder = inlinePreview ?? pendingBig3Reminder
        let showBig3Mention = activeMentionContext == .big3 && !activeMentionSuggestions.isEmpty

        return VStack(spacing: 6) {
            HStack(spacing: 9) {
                Image(systemName: "sparkle")
                    .font(.system(size: 10))
                    .foregroundStyle(accentGold.opacity(0.55))
                    .frame(width: 14)

                TextField(
                    "",
                    text: $newBig3Text,
                    prompt: Text(placeholder).foregroundStyle(Color.white.opacity(0.28))
                )
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(Color.white.opacity(0.92))
                .focused($focusTarget, equals: .newBig3)
                .onSubmit {
                    if store.addBig3(text: newBig3Text, reminderTime: pendingBig3Reminder) {
                        newBig3Text = ""
                        pendingBig3Reminder = nil
                        manualBig3MentionOpen = false
                        dismissedBig3MentionText = nil
                        isAddingBig3Inline = false
                        focusTarget = .capture
                    }
                }

                if let displayedReminder {
                    if inlinePreview == nil {
                        pendingReminderChip(displayedReminder) {
                            withAnimation(.easeOut(duration: 0.14)) {
                                pendingBig3Reminder = nil
                            }
                        }
                    } else {
                        reminderSyntaxPreviewPill(displayedReminder)
                    }
                } else {
                    Button {
                        focusTarget = .newBig3
                        withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                            manualBig3MentionOpen.toggle()
                        }
                    } label: {
                        Image(systemName: "alarm")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(manualBig3MentionOpen ? alertRed : Color.white.opacity(0.32))
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(t.setReminderHelp)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.035))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                focusTarget == .newBig3 ? accentGold.opacity(0.42) : Color.white.opacity(0.08),
                                lineWidth: 0.6
                            )
                    )
            )

            if showBig3Mention {
                reminderMentionPopup(
                    suggestions: activeMentionSuggestions,
                    selectedIndex: mentionSelectedIndex,
                    onPick: { suggestion in
                        applyMentionSuggestion(suggestion, context: .big3)
                    },
                    onDismiss: {
                        dismissActiveMention()
                    }
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func big3ItemRow(item: Big3Item, index: Int) -> some View {
        let isHovered = hoveringBig3ID == item.id
        let isBeingDragged = draggingBig3ID == item.id
        let isConfirmingDelete = pendingDelete == .big3(item.id)
        let isEditingReminder = editingReminder == .big3(item.id)
        let isDue = store.isReminderDue(big3ID: item.id)
        let isReminderDismissed = store.isReminderDismissed(big3: item)

        return VStack(spacing: 4) {
            HStack(spacing: 6) {
                Text("0\(index + 1)")
                    .font(.system(size: 10, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(isDue ? alertRed.opacity(0.88) : accentGold.opacity(0.52))
                    .frame(width: 16, height: 22)

                // Solid 24x24 hit target isolated from drag gestures so clicks always fire immediately
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
                        if isEditingReminder { closeReminderEditor() }
                        let completed = store.toggleBig3(id: item.id)
                        if completed { performCompletionFeedback() }
                    }
                } label: {
                    ZStack {
                        Color.white.opacity(0.001)
                        Circle()
                            .fill(item.isDone ? doneGreen : Color.white.opacity(0.001))
                            .overlay(
                                Circle()
                                    .strokeBorder(
                                        item.isDone ? doneGreen : (isDue ? alertRed.opacity(0.88) : accentGold.opacity(0.70)),
                                        lineWidth: 1.5
                                    )
                            )
                            .frame(width: 16, height: 16)

                        if item.isDone {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Color.black)
                        }
                    }
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if editingBig3ID == item.id {
                    TextField("", text: $editingBig3Text)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.white.opacity(0.94))
                        .focused($focusTarget, equals: .editBig3(item.id))
                        .onSubmit {
                            store.updateBig3(id: item.id, text: editingBig3Text)
                            editingBig3ID = nil
                            focusTarget = .capture
                        }
                } else {
                    Text(item.text)
                        .font(.system(size: 13, weight: (isDue || (item.isFocused && !item.isDone)) ? .medium : .regular))
                        .foregroundStyle(
                            item.isDone
                                ? Color.white.opacity(0.32)
                                : (isDue ? Color.white.opacity(0.97) : (item.isFocused ? accentGold : Color.white.opacity(0.93)))
                        )
                        .strikethrough(item.isDone, color: Color.white.opacity(0.28))
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            disarmDelete()
                            closeReminderEditor()
                            editingBig3Text = item.text
                            editingBig3ID = item.id
                            focusTarget = .editBig3(item.id)
                        }
                        .gesture(
                            DragGesture(minimumDistance: 5, coordinateSpace: .named("big3List"))
                                .onChanged { value in
                                    handleBig3DragChanged(itemID: item.id, value: value)
                                }
                                .onEnded { _ in
                                    handleBig3DragEnded()
                                }
                        )
                }

                if editingBig3ID != item.id {
                    if isConfirmingDelete {
                        inlineDeleteConfirmation(
                            confirmLabel: t.confirmDeleteButton,
                            onConfirm: {
                                disarmDelete()
                                if isEditingReminder { closeReminderEditor() }
                                withAnimation(.easeOut(duration: 0.16)) {
                                    store.removeBig3(id: item.id)
                                }
                            },
                            onCancel: {
                                disarmDelete()
                            }
                        )
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .trailing)))
                    } else if isHovered && draggingBig3ID == nil {
                        HStack(spacing: 3) {
                            if !item.isDone {
                                if isDue {
                                    Button {
                                        withAnimation(.easeOut(duration: 0.18)) {
                                            store.dismissReminder(big3ID: item.id)
                                        }
                                    } label: {
                                        HStack(spacing: 3) {
                                            Image(systemName: "bell.slash.fill")
                                                .font(.system(size: 9, weight: .semibold))
                                            Text(t.dismissReminderButton)
                                                .font(.system(size: 10, weight: .semibold))
                                        }
                                        .foregroundStyle(alertRed)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2.5)
                                        .background(RoundedRectangle(cornerRadius: 5).fill(alertRed.opacity(0.18)))
                                    }
                                    .buttonStyle(.plain)
                                    .help(t.dismissReminderHelp)
                                }

                                Button {
                                    toggleReminderEditor(for: .big3(item.id), currentTime: item.reminderTime)
                                } label: {
                                    Image(systemName: item.reminderTime != nil ? "alarm.fill" : "clock")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(
                                            isDue
                                                ? alertRed
                                                : (item.reminderTime != nil ? alertRed.opacity(0.82) : Color.white.opacity(0.58))
                                        )
                                        .frame(width: 22, height: 20)
                                        .background(
                                            RoundedRectangle(cornerRadius: 5)
                                                .fill(
                                                    (isEditingReminder || item.reminderTime != nil)
                                                        ? alertRed.opacity(0.16)
                                                        : Color.white.opacity(0.08)
                                                )
                                        )
                                }
                                .buttonStyle(.plain)
                                .help(item.reminderTime != nil ? t.editReminderHelp : t.setReminderHelp)

                                Button {
                                    withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
                                        _ = store.toggleBig3Focus(id: item.id)
                                    }
                                } label: {
                                    Image(systemName: "scope")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(item.isFocused ? accentGold : Color.white.opacity(0.58))
                                        .frame(width: 22, height: 20)
                                        .background(
                                            RoundedRectangle(cornerRadius: 5)
                                                .fill(item.isFocused ? accentGold.opacity(0.18) : Color.white.opacity(0.08))
                                        )
                                }
                                .buttonStyle(.plain)
                                .help(item.isFocused ? t.cancelFocusHelp : t.focusOnItemHelp)
                            }

                            Button {
                                if isEditingReminder { closeReminderEditor() }
                                withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                                    store.unpinBig3ToInbox(id: item.id)
                                }
                            } label: {
                                Image(systemName: "pin.slash")
                                    .font(.system(size: 10))
                                    .foregroundStyle(Color.white.opacity(0.55))
                                    .frame(width: 22, height: 20)
                                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.08)))
                            }
                            .buttonStyle(.plain)
                            .help(t.unpinToInboxHelp)

                            Button {
                                armDelete(.big3(item.id))
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(Color.white.opacity(0.42))
                                    .frame(width: 20, height: 20)
                            }
                            .buttonStyle(.plain)
                            .help(t.removeHelp)
                        }
                        .transition(.opacity)
                    } else if !item.isDone && isDue, let reminder = item.reminderTime {
                        dueReminderBadge(
                            time: reminder,
                            onEdit: { toggleReminderEditor(for: .big3(item.id), currentTime: reminder) },
                            onDismiss: {
                                withAnimation(.easeOut(duration: 0.18)) {
                                    store.dismissReminder(big3ID: item.id)
                                }
                            }
                        )
                        .transition(.opacity)
                    } else if !item.isDone, let reminder = item.reminderTime {
                        HStack(spacing: 5) {
                            if item.isFocused {
                                Circle()
                                    .fill(accentGold)
                                    .frame(width: 5.5, height: 5.5)
                                    .shadow(color: accentGold.opacity(0.85), radius: 3.5)
                            }
                            scheduledReminderPill(
                                time: reminder,
                                isDismissed: isReminderDismissed,
                                onTap: { toggleReminderEditor(for: .big3(item.id), currentTime: reminder) }
                            )
                        }
                        .transition(.opacity)
                    } else if item.isFocused && !item.isDone {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(accentGold)
                                .frame(width: 5.5, height: 5.5)
                                .shadow(color: accentGold.opacity(0.85), radius: 3.5)
                            Text(t.inFocusBadge)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(accentGold.opacity(0.92))
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(accentGold.opacity(0.12)))
                        .transition(.opacity)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        isBeingDragged
                            ? Color(red: 0.11, green: 0.12, blue: 0.145)
                            : (isConfirmingDelete
                                ? deleteRed.opacity(0.09)
                                : (isDue
                                    ? alertRed.opacity(isHovered ? 0.14 : 0.10)
                                    : (item.isFocused && !item.isDone
                                        ? accentGold.opacity(isHovered ? 0.11 : 0.08)
                                        : Color.white.opacity(isHovered ? 0.075 : 0.045))))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                isBeingDragged
                                    ? accentGold.opacity(0.55)
                                    : (isConfirmingDelete
                                        ? deleteRed.opacity(0.42)
                                        : (isDue
                                            ? alertRed.opacity(0.50)
                                            : (item.isFocused && !item.isDone ? accentGold.opacity(0.38) : Color.white.opacity(isHovered ? 0.10 : 0.045)))),
                                lineWidth: (isBeingDragged || isConfirmingDelete || isDue || (item.isFocused && !item.isDone)) ? 0.9 : 0.5
                            )
                    )
            )
            .onHover { hovering in
                hoveringBig3ID = hovering ? item.id : (hoveringBig3ID == item.id ? nil : hoveringBig3ID)
            }

            if activeMentionContext == .editBig3(item.id) {
                editMentionPopup(context: .editBig3(item.id))
            }

            if isEditingReminder {
                inlineReminderEditor(
                    currentTime: item.reminderTime,
                    onSave: { newTime in
                        store.setBig3Reminder(id: item.id, time: newTime)
                        closeReminderEditor()
                    },
                    onClear: {
                        store.setBig3Reminder(id: item.id, time: nil)
                        closeReminderEditor()
                    },
                    onCancel: {
                        closeReminderEditor()
                    }
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .scaleEffect(isBeingDragged ? 1.015 : 1.0)
        .offset(y: isBeingDragged ? (big3DragTranslationY - big3DragAccumulatedStepY) : 0)
        .zIndex(isBeingDragged ? 100 : 0)
    }

    // MARK: - Section 2: Unified Inbox (Stream above, Capture Dock anchored at bottom)

    private var inboxSection: some View {
        VStack(spacing: 8) {
            // Stable filter bar always visible above the stream — zero layout pop-in or surprise
            HStack(spacing: 4) {
                ForEach(InboxFilter.allCases, id: \.self) { filter in
                    Button {
                        activeFilter = filter
                    } label: {
                        Text(t.filterLabel(filter))
                            .font(.system(size: 11, weight: activeFilter == filter ? .medium : .regular))
                            .foregroundStyle(activeFilter == filter ? Color.white.opacity(0.92) : Color.white.opacity(0.36))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2.5)
                            .background(
                                Capsule()
                                    .fill(activeFilter == filter ? Color.white.opacity(0.10) : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                if !store.document.inbox.isEmpty {
                    Text(t.itemCount(visibleInboxItems.count))
                        .font(.system(size: 10.5))
                        .monospacedDigit()
                        .foregroundStyle(Color.white.opacity(0.28))
                }

                let completedCount = store.completedInboxTodoCount
                if completedCount > 0 {
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) {
                            showCompletedInbox.toggle()
                        }
                    } label: {
                        Image(systemName: showCompletedInbox ? "eye" : "eye.slash")
                            .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(showCompletedInbox ? doneGreen.opacity(0.85) : Color.white.opacity(0.36))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule()
                                .fill(showCompletedInbox ? doneGreen.opacity(0.12) : Color.clear)
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(showCompletedInbox ? t.hideCompletedHelp : t.showCompletedHelp(completedCount))
                    .transition(.opacity)
                }
            }

            let items = visibleInboxItems
            if items.isEmpty {
                emptyStreamPlaceholder
            } else {
                ScrollViewReader { scrollProxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 2) {
                            ForEach(items) { item in
                                inboxRow(item)
                                    .id(item.id)
                            }
                        }
                        .padding(.vertical, 1)
                        .coordinateSpace(name: "inboxList")
                    }
                    .frame(maxHeight: 210)
                    .onChange(of: lastAppendedInboxID) { _, newID in
                        guard let newID else { return }
                        withAnimation(.easeOut(duration: 0.2)) {
                            scrollProxy.scrollTo(newID, anchor: .bottom)
                        }
                    }
                }
            }

            // @ reminder mention popup right above the capture input dock
            if activeMentionContext == .capture && !activeMentionSuggestions.isEmpty {
                reminderMentionPopup(
                    suggestions: activeMentionSuggestions,
                    selectedIndex: mentionSelectedIndex,
                    onPick: { suggestion in
                        applyMentionSuggestion(suggestion, context: .capture)
                    },
                    onDismiss: {
                        dismissActiveMention()
                    }
                )
                // Same 6pt gap to the input as the Big 3 / edit popups (stack spacing 8 + dock top inset 2 - 4)
                .padding(.bottom, -4)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            // Capture input dock anchored cleanly at the bottom
            let inlineCapturePreview = CaptureParser.detectReminderPreview(captureText, isTodo: effectiveTodoMode)
            let displayedCaptureReminder = effectiveTodoMode ? (inlineCapturePreview ?? pendingCaptureReminder) : nil

            HStack(spacing: 8) {
                let modeBadge = Text(effectiveTodoMode ? t.modeTodo : t.modeNote)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(effectiveTodoMode ? Color(red: 0.58, green: 0.77, blue: 0.99) : Color.white.opacity(0.62))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(effectiveTodoMode ? Color.blue.opacity(0.22) : Color.white.opacity(0.09))
                    )

                if let locked = lockedCaptureKind {
                    modeBadge
                        .help(locked == .todo ? t.lockedTodoHelp : t.lockedNoteHelp)
                } else {
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) {
                            isTodoMode.toggle()
                        }
                        focusTarget = .capture
                    } label: {
                        modeBadge
                    }
                    .buttonStyle(.plain)
                    .help(t.toggleModeHelp)
                }

                TextField(
                    "",
                    text: $captureText,
                    prompt: Text(capturePlaceholderText)
                        .foregroundStyle(Color.white.opacity(0.28)),
                    axis: .vertical
                )
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(Color.white.opacity(0.94))
                .lineLimit(1...4)
                .focused($focusTarget, equals: .capture)
                .onSubmit {
                    submitCapture()
                }

                if let displayedCaptureReminder {
                    if inlineCapturePreview == nil {
                        pendingReminderChip(displayedCaptureReminder) {
                            withAnimation(.easeOut(duration: 0.14)) {
                                pendingCaptureReminder = nil
                                uiState.hasActiveDraftText = !captureText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            }
                        }
                    } else {
                        reminderSyntaxPreviewPill(displayedCaptureReminder)
                    }
                } else if effectiveTodoMode {
                    Button {
                        focusTarget = .capture
                        withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                            manualCaptureMentionOpen.toggle()
                        }
                    } label: {
                        Image(systemName: "alarm")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(manualCaptureMentionOpen ? alertRed : Color.white.opacity(0.30))
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(t.setReminderHelp)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(focusTarget == .capture ? 0.075 : 0.048))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                (activeMentionContext == .capture && !activeMentionSuggestions.isEmpty)
                                    ? alertRed.opacity(0.36)
                                    : Color.white.opacity(focusTarget == .capture ? 0.22 : 0.085),
                                lineWidth: 0.6
                            )
                    )
            )
            .padding(.top, 2)
        }
    }

    /// Inbox rows actually shown: the active filter, minus completed todos unless the eye is on.
    private var visibleInboxItems: [InboxItem] {
        store.filteredInbox(activeFilter, hidingCompleted: !showCompletedInbox, keeping: lingeringDoneInboxIDs)
    }

    private var emptyStreamPlaceholder: some View {
        let onlyCompletedHidden = !showCompletedInbox && !store.filteredInbox(activeFilter).isEmpty
        return Text(
            store.document.inbox.isEmpty
                ? t.emptyInboxHint
                : (onlyCompletedHidden ? t.allDoneHiddenHint : t.emptyFilterHint)
        )
            .font(.system(size: 11.5))
            .foregroundStyle(Color.white.opacity(0.26))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
    }

    private func inboxRow(_ item: InboxItem) -> some View {
        let isHovered = hoveringInboxID == item.id
        let isEditing = editingInboxID == item.id
        let isBeingDragged = draggingInboxID == item.id
        let isConfirmingDelete = pendingDelete == .inbox(item.id)
        let isEditingReminder = editingReminder == .inbox(item.id)
        let isDue = item.kind == .todo && store.isReminderDue(inboxID: item.id)
        let isReminderDismissed = item.kind == .todo && store.isReminderDismissed(inbox: item)

        return VStack(spacing: 4) {
            HStack(alignment: .top, spacing: 9) {
                if item.kind == .todo {
                    Button {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
                            if isEditingReminder { closeReminderEditor() }
                            store.toggleInboxTodo(item.id)
                        }
                        if !showCompletedInbox, store.document.inbox.first(where: { $0.id == item.id })?.isDone == true {
                            lingerThenHideCompleted(item.id)
                        }
                    } label: {
                        ZStack {
                            Color.white.opacity(0.001)
                            Circle()
                                .fill(item.isDone ? doneGreen : Color.white.opacity(0.001))
                                .overlay(
                                    Circle()
                                        .strokeBorder(
                                            item.isDone ? doneGreen : (isDue ? alertRed.opacity(0.88) : Color.white.opacity(0.42)),
                                            lineWidth: 1.4
                                        )
                                )
                                .frame(width: 15, height: 15)

                            if item.isDone {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(Color.black)
                            }
                        }
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, -1)
                } else {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color.white.opacity(0.22))
                        .frame(width: 2.5, height: 13)
                        .frame(width: 22, height: 20)
                }

                if isEditing {
                    TextField("", text: $editingInboxText, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.white.opacity(0.95))
                        .lineLimit(1...5)
                        .focused($focusTarget, equals: .editInbox(item.id))
                        .onSubmit {
                            store.updateInboxText(item.id, text: editingInboxText)
                            editingInboxID = nil
                            focusTarget = .capture
                        }
                } else {
                    Text(item.text)
                        .font(.system(size: 13, weight: isDue ? .medium : .regular))
                        .foregroundStyle(
                            item.isDone
                                ? Color.white.opacity(0.32)
                                : (isDue ? Color.white.opacity(0.97) : Color.white.opacity(0.88))
                        )
                        .strikethrough(item.isDone, color: Color.white.opacity(0.26))
                        .lineSpacing(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            disarmDelete()
                            closeReminderEditor()
                            editingInboxText = item.text
                            editingInboxID = item.id
                            focusTarget = .editInbox(item.id)
                        }
                        .gesture(
                            DragGesture(minimumDistance: 5, coordinateSpace: .named("inboxList"))
                                .onChanged { value in
                                    handleInboxDragChanged(itemID: item.id, value: value)
                                }
                                .onEnded { _ in
                                    handleInboxDragEnded()
                                }
                        )
                }

                if !isEditing && isConfirmingDelete {
                    inlineDeleteConfirmation(
                        confirmLabel: t.confirmDeleteButton,
                        onConfirm: {
                            disarmDelete()
                            if isEditingReminder { closeReminderEditor() }
                            withAnimation(.easeOut(duration: 0.16)) {
                                store.deleteInboxItem(item.id)
                            }
                        },
                        onCancel: {
                            disarmDelete()
                        }
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .trailing)))
                } else if isHovered && !isEditing && draggingInboxID == nil {
                    HStack(spacing: 3) {
                        if item.kind == .todo && !item.isDone {
                            if isDue {
                                Button {
                                    withAnimation(.easeOut(duration: 0.18)) {
                                        store.dismissReminder(inboxID: item.id)
                                    }
                                } label: {
                                    HStack(spacing: 3) {
                                        Image(systemName: "bell.slash.fill")
                                            .font(.system(size: 8.5, weight: .semibold))
                                        Text(t.dismissReminderButton)
                                            .font(.system(size: 10, weight: .semibold))
                                    }
                                    .foregroundStyle(alertRed)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(RoundedRectangle(cornerRadius: 5).fill(alertRed.opacity(0.18)))
                                }
                                .buttonStyle(.plain)
                                .help(t.dismissReminderHelp)
                            }

                            Button {
                                toggleReminderEditor(for: .inbox(item.id), currentTime: item.reminderTime)
                            } label: {
                                Image(systemName: item.reminderTime != nil ? "alarm.fill" : "clock")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(
                                        isDue
                                            ? alertRed
                                            : (item.reminderTime != nil ? alertRed.opacity(0.82) : Color.white.opacity(0.55))
                                    )
                                    .frame(width: 20, height: 18)
                                    .background(
                                        RoundedRectangle(cornerRadius: 5)
                                            .fill(
                                                (isEditingReminder || item.reminderTime != nil)
                                                    ? alertRed.opacity(0.16)
                                                    : Color.white.opacity(0.08)
                                            )
                                    )
                            }
                            .buttonStyle(.plain)
                            .help(item.reminderTime != nil ? t.editReminderHelp : t.setReminderHelp)
                        }

                        Button {
                            if isEditingReminder { closeReminderEditor() }
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                _ = store.pinInboxItemToBig3(item.id)
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 8.5))
                                Text("Big 3")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(accentGold)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 5).fill(accentGold.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                        .help(t.pinToBig3Help)

                        if item.kind == .note {
                            Button {
                                store.convertNoteToTodo(item.id)
                            } label: {
                                Text(t.toTodoAction)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.62))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.08)))
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            disarmDelete()
                            closeReminderEditor()
                            editingInboxText = item.text
                            editingInboxID = item.id
                            focusTarget = .editInbox(item.id)
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 9.5))
                                .foregroundStyle(Color.white.opacity(0.45))
                                .frame(width: 18, height: 18)
                        }
                        .buttonStyle(.plain)
                        .help(t.editHelp)

                        Button {
                            armDelete(.inbox(item.id))
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.42))
                                .frame(width: 18, height: 18)
                        }
                        .buttonStyle(.plain)
                        .help(t.deleteHelp)
                    }
                } else if !isEditing {
                    if item.kind == .todo, !item.isDone, isDue, let reminder = item.reminderTime {
                        dueReminderBadge(
                            time: reminder,
                            onEdit: { toggleReminderEditor(for: .inbox(item.id), currentTime: reminder) },
                            onDismiss: {
                                withAnimation(.easeOut(duration: 0.18)) {
                                    store.dismissReminder(inboxID: item.id)
                                }
                            }
                        )
                    } else if item.kind == .todo, !item.isDone, let reminder = item.reminderTime {
                        scheduledReminderPill(
                            time: reminder,
                            isDismissed: isReminderDismissed,
                            onTap: { toggleReminderEditor(for: .inbox(item.id), currentTime: reminder) }
                        )
                    } else {
                        Text(DateKeyFormatter.timeString(for: item.createdAt, timeZone: store.activeTimeZone))
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                            .foregroundStyle(Color.white.opacity(0.26))
                            .padding(.top, 2)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6.5)
            .background {
                let bgOpacity: Double = isHovered || isEditing ? 0.055 : 0.0
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isBeingDragged
                            ? Color(red: 0.11, green: 0.12, blue: 0.145)
                            : (isConfirmingDelete
                                ? deleteRed.opacity(0.08)
                                : (isDue
                                    ? alertRed.opacity(isHovered ? 0.14 : 0.10)
                                    : Color(white: 1.0, opacity: bgOpacity)))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                isBeingDragged
                                    ? Color.white.opacity(0.26)
                                    : (isConfirmingDelete
                                        ? deleteRed.opacity(0.40)
                                        : (isDue
                                            ? alertRed.opacity(0.48)
                                            : (isEditing ? Color.white.opacity(0.18) : Color.clear))),
                                lineWidth: (isBeingDragged || isConfirmingDelete || isDue) ? 0.85 : 0.6
                            )
                    )
            }
            .onHover { hovering in
                hoveringInboxID = hovering ? item.id : (hoveringInboxID == item.id ? nil : hoveringInboxID)
            }

            if activeMentionContext == .editInbox(item.id) {
                editMentionPopup(context: .editInbox(item.id))
            }

            if isEditingReminder && item.kind == .todo {
                inlineReminderEditor(
                    currentTime: item.reminderTime,
                    onSave: { newTime in
                        store.setInboxReminder(id: item.id, time: newTime)
                        closeReminderEditor()
                    },
                    onClear: {
                        store.setInboxReminder(id: item.id, time: nil)
                        closeReminderEditor()
                    },
                    onCancel: {
                        closeReminderEditor()
                    }
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .scaleEffect(isBeingDragged ? 1.015 : 1.0)
        .offset(y: isBeingDragged ? (inboxDragTranslationY - inboxDragAccumulatedStepY) : 0)
        .zIndex(isBeingDragged ? 100 : 0)
    }

    // MARK: - Inline 2-Level Archive View (Past Days List -> Day Detail + Cherry-Pick Sync to Today)

    @ViewBuilder
    private var archiveView: some View {
        if let selectedKey = uiState.selectedArchiveDateKey,
           let archive = store.document.archives.first(where: { $0.dateKey == selectedKey }) {
            archiveDetailView(archive)
                .transition(.opacity.combined(with: .move(edge: .trailing)))
        } else {
            archiveListView
                .transition(.opacity.combined(with: .move(edge: .leading)))
        }
    }

    private var archiveListView: some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.document.archives.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "tray")
                        .font(.system(size: 20))
                        .foregroundStyle(Color.white.opacity(0.24))
                    Text(t.noArchiveTitle)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.48))
                    Text(t.noArchiveDetail)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.28))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 44)
                .padding(.horizontal, 24)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 6) {
                        ForEach(store.document.archives) { archive in
                            let isHovered = hoveringArchiveDayKey == archive.dateKey
                            let totalItems = archive.big3.count + archive.inbox.count

                            Button {
                                withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
                                    uiState.selectedArchiveDateKey = archive.dateKey
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(spacing: 8) {
                                        Text(archive.dateKey)
                                            .font(.system(size: 12, weight: .semibold))
                                            .monospacedDigit()
                                            .foregroundStyle(accentGold.opacity(0.92))

                                        if !archive.big3.isEmpty {
                                            Text("BIG 3 · \(archive.completedBig3Count)/\(archive.big3.count)")
                                                .font(.system(size: 10, weight: .medium))
                                                .monospacedDigit()
                                                .foregroundStyle(Color.white.opacity(0.42))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1.5)
                                                .background(Capsule().fill(Color.white.opacity(0.06)))
                                        }

                                        Spacer()

                                        Text(t.itemCount(totalItems))
                                            .font(.system(size: 10.5))
                                            .monospacedDigit()
                                            .foregroundStyle(Color.white.opacity(0.32))

                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(Color.white.opacity(isHovered ? 0.65 : 0.28))
                                    }

                                    if let preview = archive.big3.first?.text ?? archive.inbox.first?.text {
                                        Text(preview)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(Color.white.opacity(0.54))
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(Color.white.opacity(isHovered ? 0.08 : 0.04))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .strokeBorder(Color.white.opacity(isHovered ? 0.12 : 0.06), lineWidth: 0.5)
                                        )
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .onHover { hovering in
                                hoveringArchiveDayKey = hovering ? archive.dateKey : (hoveringArchiveDayKey == archive.dateKey ? nil : hoveringArchiveDayKey)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
                .frame(maxHeight: 340)
            }
        }
    }

    private func archiveDetailView(_ archive: DayArchive) -> some View {
        let tasks = archive.inbox.filter { $0.kind == .todo }
        let notes = archive.inbox.filter { $0.kind == .note }

        return VStack(alignment: .leading, spacing: 0) {
            // Day header
            HStack(spacing: 8) {
                Text(archive.dateKey)
                    .font(.system(size: 12.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(accentGold)

                if !archive.big3.isEmpty {
                    Text("BIG 3 · \(archive.completedBig3Count)/\(archive.big3.count)")
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Color.white.opacity(0.38))
                }

                Spacer()

                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([archive.fileURL])
                } label: {
                    Image(systemName: "arrow.up.forward.square")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.42))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(t.revealInFinderHelp)
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 8)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    if !archive.big3.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("BIG 3")
                                .font(.system(size: 9.5, weight: .semibold))
                                .tracking(1.0)
                                .foregroundStyle(accentGold.opacity(0.8))

                            ForEach(archive.big3) { item in
                                archiveBig3Row(item)
                            }
                        }
                    }

                    if !tasks.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(t.sectionTasks)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.42))

                            ForEach(tasks) { item in
                                archiveInboxRow(item)
                            }
                        }
                    }

                    if !notes.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(t.sectionNotes)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.42))

                            ForEach(notes) { item in
                                archiveInboxRow(item)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            .frame(maxHeight: 310)
        }
    }

    private func archiveBig3Row(_ item: Big3Item) -> some View {
        let isHovered = hoveringArchiveItemID == item.id
        let isSynced = syncedArchiveItemIDs.contains(item.id)

        return HStack(spacing: 8) {
            Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 12))
                .foregroundStyle(item.isDone ? doneGreen : accentGold.opacity(0.6))

            Text(item.text)
                .font(.system(size: 12.5))
                .foregroundStyle(Color.white.opacity(item.isDone ? 0.5 : 0.9))
                .strikethrough(item.isDone, color: Color.white.opacity(0.3))
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)

            if isSynced {
                Text(t.syncedBadge)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(doneGreen)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(doneGreen.opacity(0.14)))
            } else if isHovered {
                HStack(spacing: 4) {
                    if store.canAddBig3 {
                        Button(t.syncToBig3) {
                            if store.syncArchivedBig3ToToday(item, preferBig3: true) {
                                syncedArchiveItemIDs.insert(item.id)
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(accentGold)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(RoundedRectangle(cornerRadius: 5).fill(accentGold.opacity(0.14)))
                    }

                    Button(t.syncToToday) {
                        if store.syncArchivedBig3ToToday(item, preferBig3: false) {
                            syncedArchiveItemIDs.insert(item.id)
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.8))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.10)))
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(isHovered ? 0.075 : 0.04))
        )
        .onHover { hovering in
            hoveringArchiveItemID = hovering ? item.id : (hoveringArchiveItemID == item.id ? nil : hoveringArchiveItemID)
        }
    }

    private func archiveInboxRow(_ item: InboxItem) -> some View {
        let isHovered = hoveringArchiveItemID == item.id
        let isSynced = syncedArchiveItemIDs.contains(item.id)

        return HStack(alignment: .top, spacing: 8) {
            if item.kind == .todo {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11.5))
                    .foregroundStyle(item.isDone ? doneGreen : Color.white.opacity(0.38))
                    .padding(.top, 2)
            } else {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.white.opacity(0.24))
                    .frame(width: 2.5, height: 12)
                    .padding(.horizontal, 4)
                    .padding(.top, 3)
            }

            Text(item.text)
                .font(.system(size: 12.5))
                .foregroundStyle(Color.white.opacity(item.isDone ? 0.45 : 0.84))
                .strikethrough(item.isDone, color: Color.white.opacity(0.26))
                .lineSpacing(2)
                .frame(maxWidth: .infinity, alignment: .leading)

            if isSynced {
                Text(t.syncedBadge)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(doneGreen)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(doneGreen.opacity(0.14)))
            } else if isHovered {
                HStack(spacing: 4) {
                    Button(t.syncToToday) {
                        if store.syncArchivedInboxItemToToday(item, toBig3: false) {
                            syncedArchiveItemIDs.insert(item.id)
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.88))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.11)))

                    if store.canAddBig3 {
                        Button(t.syncToBig3) {
                            if store.syncArchivedInboxItemToToday(item, toBig3: true) {
                                syncedArchiveItemIDs.insert(item.id)
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(accentGold)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(RoundedRectangle(cornerRadius: 5).fill(accentGold.opacity(0.14)))
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(isHovered ? 0.065 : 0.0))
        )
        .onHover { hovering in
            hoveringArchiveItemID = hovering ? item.id : (hoveringArchiveItemID == item.id ? nil : hoveringArchiveItemID)
        }
    }

    // MARK: - Quiet Minimal Footer (Zero Redundant Shortcut Clutter)

    private var footerBar: some View {
        HStack(spacing: 8) {
            storageFooterIndicator
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private var storageFooterIndicator: some View {
        switch store.syncStatus {
        case .ready(let fileName):
            Button {
                onOpenSettings()
            } label: {
                HStack(spacing: 5) {
                    if let vault = store.detectedObsidianVault {
                        ObsidianGemIcon(size: 11)
                            .help(t.detectedVaultHelp(vault.vaultName))
                    } else {
                        Circle()
                            .fill(doneGreen.opacity(0.75))
                            .frame(width: 5, height: 5)
                    }
                    Text(fileName)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.white.opacity(0.34))
                        .lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            .help(t.activeFileHelp(store.activeMarkdownFileURL.path))

        case .reloadedFromDisk:
            Button {
                onOpenSettings()
            } label: {
                HStack(spacing: 5) {
                    if store.detectedObsidianVault != nil {
                        ObsidianGemIcon(size: 11)
                    } else {
                        Circle()
                            .fill(accentGold.opacity(0.9))
                            .frame(width: 5, height: 5)
                    }
                    Text(t.externalSynced)
                        .font(.system(size: 10.5))
                        .foregroundStyle(accentGold.opacity(0.85))
                }
            }
            .buttonStyle(.plain)

        case .failed(let reason):
            Button {
                onOpenSettings()
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(Color.orange.opacity(0.9))
                        .frame(width: 5, height: 5)
                    Text(t.syncFailed)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.orange.opacity(0.85))
                }
            }
            .buttonStyle(.plain)
            .help(reason)
        }
    }

    // MARK: - Actions & Tactile Feedback

    private func reminderSyntaxPreviewPill(_ time: ReminderTime) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "alarm.fill")
                .font(.system(size: 8.5, weight: .semibold))
            Text(time.formatted)
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
        }
        .foregroundStyle(alertRed.opacity(0.92))
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(Capsule().fill(alertRed.opacity(0.15)))
        .fixedSize()
        .transition(.opacity.combined(with: .scale(scale: 0.92)))
    }

    private func scheduledReminderPill(
        time: ReminderTime,
        isDismissed: Bool,
        onTap: @escaping () -> Void
    ) -> some View {
        Button(action: onTap) {
            HStack(spacing: 3) {
                Image(systemName: isDismissed ? "bell.slash" : "clock")
                    .font(.system(size: 8.5, weight: .medium))
                Text(time.formatted)
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
            }
            .foregroundStyle(isDismissed ? Color.white.opacity(0.30) : alertRed.opacity(0.82))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule()
                    .fill(isDismissed ? Color.white.opacity(0.05) : alertRed.opacity(0.11))
            )
        }
        .buttonStyle(.plain)
        .help(t.editReminderHelp)
    }

    private func dueReminderBadge(
        time: ReminderTime,
        onEdit: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 3) {
            Button(action: onEdit) {
                HStack(spacing: 3.5) {
                    Circle()
                        .fill(alertRed)
                        .frame(width: 5, height: 5)
                        .shadow(color: alertRed.opacity(0.9), radius: 3)
                    Text(time.formatted)
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(alertRed)
                }
                .padding(.horizontal, 6.5)
                .padding(.vertical, 2)
                .background(
                    Capsule()
                        .fill(alertRed.opacity(0.18))
                        .overlay(Capsule().strokeBorder(alertRed.opacity(0.35), lineWidth: 0.5))
                )
            }
            .buttonStyle(.plain)
            .help(t.editReminderHelp)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(alertRed.opacity(0.9))
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(alertRed.opacity(0.16)))
            }
            .buttonStyle(.plain)
            .help(t.dismissReminderHelp)
        }
    }

    private func inlineReminderEditor(
        currentTime: ReminderTime?,
        onSave: @escaping (ReminderTime) -> Void,
        onClear: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) -> some View {
        let parsedCandidate = ReminderTime.parseInput(reminderInputText)
        let presets: [(label: String, minutes: Int)] = [
            ("+15m", 15),
            ("+30m", 30),
            ("+1h", 60)
        ]

        return HStack(spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "alarm")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(alertRed.opacity(0.85))

                TextField(
                    "",
                    text: $reminderInputText,
                    prompt: Text(t.reminderInputPlaceholder).foregroundStyle(Color.white.opacity(0.28))
                )
                .textFieldStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Color.white.opacity(0.94))
                .frame(width: 82)
                .focused($focusTarget, equals: .reminderInput)
                .onChange(of: reminderInputText) { _, _ in
                    if reminderInputInvalid { reminderInputInvalid = false }
                }
                .onSubmit {
                    if let parsed = ReminderTime.parseInput(reminderInputText) {
                        onSave(parsed)
                    } else {
                        reminderInputInvalid = true
                        store.showMessage(t.reminderInvalidInput)
                    }
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.white.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(
                                reminderInputInvalid ? alertRed.opacity(0.8) : Color.white.opacity(0.14),
                                lineWidth: 0.7
                            )
                    )
            )

            HStack(spacing: 3) {
                ForEach(presets, id: \.minutes) { preset in
                    Button(preset.label) {
                        let target = ReminderTime.adding(
                            minutes: preset.minutes,
                            to: store.currentNow(),
                            timeZone: store.activeTimeZone
                        )
                        onSave(target)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.72))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3.5)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.white.opacity(0.07))
                    )
                }
            }

            Spacer(minLength: 2)

            Button(t.saveReminderButton) {
                if let parsed = parsedCandidate {
                    onSave(parsed)
                } else {
                    reminderInputInvalid = true
                    store.showMessage(t.reminderInvalidInput)
                }
            }
            .buttonStyle(.plain)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(parsedCandidate != nil ? Color.white : Color.white.opacity(0.36))
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(parsedCandidate != nil ? alertRed.opacity(0.82) : Color.white.opacity(0.07))
            )

            if currentTime != nil {
                Button(t.clearReminderButton) {
                    onClear()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.55))
                .padding(.horizontal, 5)
                .padding(.vertical, 3.5)
            }

            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.42))
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5.5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(red: 0.08, green: 0.085, blue: 0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(alertRed.opacity(0.24), lineWidth: 0.6)
                )
        )
    }

    private func toggleReminderEditor(for target: ReminderEditTarget, currentTime: ReminderTime?) {
        disarmDelete()
        if editingReminder == target {
            closeReminderEditor()
            return
        }
        editingBig3ID = nil
        editingInboxID = nil
        reminderInputInvalid = false
        reminderInputText = currentTime?.formatted
            ?? ReminderTime.adding(minutes: 15, to: store.currentNow(), timeZone: store.activeTimeZone).formatted
        withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
            editingReminder = target
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
            focusTarget = .reminderInput
        }
    }

    private func closeReminderEditor() {
        withAnimation(.easeOut(duration: 0.14)) {
            editingReminder = nil
            reminderInputText = ""
            reminderInputInvalid = false
        }
        focusTarget = .capture
    }

    /// Two-step inline delete confirmation positioned so Cancel occupies the original right-edge click target
    /// (preventing accidental double-click deletions) while Confirm sits distinctly to its left in crimson.
    private func inlineDeleteConfirmation(
        confirmLabel: String,
        onConfirm: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 4) {
            Button(action: onConfirm) {
                Text(confirmLabel)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.96))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(deleteRed.opacity(0.86))
                    )
            }
            .buttonStyle(.plain)

            Button(action: onCancel) {
                Text(t.cancelButton)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.62))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.white.opacity(0.09))
                    )
            }
            .buttonStyle(.plain)
        }
    }

    private func armDelete(_ target: PendingDeleteTarget) {
        pendingDeleteResetTask?.cancel()
        withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
            pendingDelete = target
        }
        pendingDeleteResetTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            if pendingDelete == target {
                withAnimation(.easeOut(duration: 0.16)) {
                    pendingDelete = nil
                }
            }
        }
    }

    private func disarmDelete() {
        pendingDeleteResetTask?.cancel()
        pendingDeleteResetTask = nil
        guard pendingDelete != nil else { return }
        withAnimation(.easeOut(duration: 0.14)) {
            pendingDelete = nil
        }
    }

    // MARK: - 120Hz Direct Drag-to-Reorder Engine (Zero PreferenceKey Loops, Zero OS Drag Lag)

    private func estimatedBig3RowStep(for item: Big3Item) -> CGFloat {
        let lines = max(1, min(2, Int(ceil(Double(item.text.count) / 24.0))))
        return (lines == 1 ? 40 : 56) + 5
    }

    private func estimatedInboxRowStep(for item: InboxItem) -> CGFloat {
        let explicitLines = item.text.split(separator: "\n", omittingEmptySubsequences: false).count
        let wrappedLines = Int(ceil(Double(max(1, item.text.count)) / 24.0))
        let lines = max(1, min(4, max(explicitLines, wrappedLines)))
        return CGFloat(35 + (lines - 1) * 18) + 2
    }

    private func handleBig3DragChanged(itemID: UUID, value: DragGesture.Value) {
        if draggingBig3ID != itemID {
            disarmDelete()
            draggingBig3ID = itemID
            big3DragAccumulatedStepY = 0
            big3DidReorderDuringDrag = false
            uiState.isDraggingItem = true
        }

        big3DragTranslationY = value.translation.height
        let effectiveOffset = big3DragTranslationY - big3DragAccumulatedStepY

        let items = store.document.big3Items
        guard let currentIndex = items.firstIndex(where: { $0.id == itemID }) else { return }

        if currentIndex + 1 < items.count {
            let nextItem = items[currentIndex + 1]
            let step = estimatedBig3RowStep(for: nextItem)
            if effectiveOffset > step * 0.55 {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                    store.moveBig3(fromID: itemID, toID: nextItem.id, persist: false)
                    big3DragAccumulatedStepY += step
                }
                big3DidReorderDuringDrag = true
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                return
            }
        }

        if currentIndex - 1 >= 0 {
            let prevItem = items[currentIndex - 1]
            let step = estimatedBig3RowStep(for: prevItem)
            if effectiveOffset < -step * 0.55 {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                    store.moveBig3(fromID: itemID, toID: prevItem.id, persist: false)
                    big3DragAccumulatedStepY -= step
                }
                big3DidReorderDuringDrag = true
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
        }
    }

    private func handleBig3DragEnded() {
        let shouldPersist = big3DidReorderDuringDrag
        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
            draggingBig3ID = nil
            big3DragTranslationY = 0
            big3DragAccumulatedStepY = 0
        }
        big3DidReorderDuringDrag = false
        uiState.isDraggingItem = false
        if shouldPersist {
            store.commitBig3Reorder()
        }
    }

    private func handleInboxDragChanged(itemID: UUID, value: DragGesture.Value) {
        if draggingInboxID != itemID {
            disarmDelete()
            draggingInboxID = itemID
            inboxDragAccumulatedStepY = 0
            inboxDidReorderDuringDrag = false
            uiState.isDraggingItem = true
        }

        inboxDragTranslationY = value.translation.height
        let effectiveOffset = inboxDragTranslationY - inboxDragAccumulatedStepY

        let visibleItems = visibleInboxItems
        guard let currentIndex = visibleItems.firstIndex(where: { $0.id == itemID }) else { return }

        if currentIndex + 1 < visibleItems.count {
            let nextItem = visibleItems[currentIndex + 1]
            let step = estimatedInboxRowStep(for: nextItem)
            if effectiveOffset > step * 0.55 {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                    store.moveInboxItem(fromID: itemID, toID: nextItem.id, persist: false)
                    inboxDragAccumulatedStepY += step
                }
                inboxDidReorderDuringDrag = true
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                return
            }
        }

        if currentIndex - 1 >= 0 {
            let prevItem = visibleItems[currentIndex - 1]
            let step = estimatedInboxRowStep(for: prevItem)
            if effectiveOffset < -step * 0.55 {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                    store.moveInboxItem(fromID: itemID, toID: prevItem.id, persist: false)
                    inboxDragAccumulatedStepY -= step
                }
                inboxDidReorderDuringDrag = true
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
        }
    }

    private func handleInboxDragEnded() {
        let shouldPersist = inboxDidReorderDuringDrag
        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
            draggingInboxID = nil
            inboxDragTranslationY = 0
            inboxDragAccumulatedStepY = 0
        }
        inboxDidReorderDuringDrag = false
        uiState.isDraggingItem = false
        if shouldPersist {
            store.commitInboxReorder()
        }
    }

    private func resetAllDragStates() {
        draggingBig3ID = nil
        big3DragTranslationY = 0
        big3DragAccumulatedStepY = 0
        big3DidReorderDuringDrag = false
        draggingInboxID = nil
        inboxDragTranslationY = 0
        inboxDragAccumulatedStepY = 0
        inboxDidReorderDuringDrag = false
    }

    private func pendingReminderChip(_ time: ReminderTime, onClear: @escaping () -> Void) -> some View {
        HStack(spacing: 3.5) {
            Image(systemName: "alarm.fill")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(alertRed)
            Text(time.formatted)
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(alertRed)
            Button(action: onClear) {
                Image(systemName: "xmark")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(alertRed.opacity(0.75))
                    .frame(width: 13, height: 13)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(t.clearReminderButton)
        }
        .padding(.leading, 6)
        .padding(.trailing, 4)
        .padding(.vertical, 2.5)
        .background(
            Capsule()
                .fill(alertRed.opacity(0.16))
                .overlay(Capsule().strokeBorder(alertRed.opacity(0.32), lineWidth: 0.5))
        )
        .fixedSize()
        .transition(.opacity.combined(with: .scale(scale: 0.92)))
    }

    /// Layout tokens shared by the `@` time popup and the input it attaches to,
    /// so both share the same outer edges, inner padding and corner radius.
    private enum MentionPopupMetrics {
        static let outerRadius: CGFloat = 10
        static let innerPadding: CGFloat = 10
        static let cellRadius: CGFloat = 7
        static let cellSpacing: CGFloat = 8
        static let cellHeight: CGFloat = 32
        static let sectionSpacing: CGFloat = 10
    }

    private func reminderMentionPopup(
        suggestions: [ReminderSuggestion],
        selectedIndex: Int,
        onPick: @escaping (ReminderSuggestion) -> Void,
        onDismiss: @escaping () -> Void
    ) -> some View {
        typealias M = MentionPopupMetrics
        let clampedSelected = min(max(0, selectedIndex), max(0, suggestions.count - 1))
        let columns = [
            GridItem(.flexible(), spacing: M.cellSpacing),
            GridItem(.flexible(), spacing: M.cellSpacing)
        ]

        return VStack(alignment: .leading, spacing: M.sectionSpacing) {
            HStack(spacing: 6) {
                Image(systemName: "alarm.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(alertRed.opacity(0.9))
                Text(t.reminderMentionHeader)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.80))
                Spacer(minLength: 12)
                Text(t.reminderMentionNavHint)
                    .font(.system(size: 10))
                    .foregroundStyle(Color.white.opacity(0.34))
                    .lineLimit(1)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.40))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(height: 18)

            LazyVGrid(columns: columns, alignment: .leading, spacing: M.cellSpacing) {
                ForEach(Array(suggestions.enumerated()), id: \.element.id) { idx, suggestion in
                    let isSelected = idx == clampedSelected
                    let tagText: String? = switch suggestion.kind {
                    case .relative: suggestion.subtitle
                    case .nextHour: t.reminderNextHourTag
                    case .exact: nil
                    }
                    Button {
                        onPick(suggestion)
                    } label: {
                        HStack(spacing: 8) {
                            Text(suggestion.time.formatted)
                                .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                                .monospacedDigit()
                                .foregroundStyle(isSelected ? alertRed : Color.white.opacity(0.90))
                            Spacer(minLength: 0)
                            if let tagText {
                                Text(tagText)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(isSelected ? alertRed.opacity(0.80) : Color.white.opacity(0.40))
                            }
                        }
                        .padding(.horizontal, M.innerPadding)
                        .frame(maxWidth: .infinity, minHeight: M.cellHeight, maxHeight: M.cellHeight)
                        .background(
                            RoundedRectangle(cornerRadius: M.cellRadius, style: .continuous)
                                .fill(isSelected ? alertRed.opacity(0.16) : Color.white.opacity(0.05))
                                .overlay(
                                    RoundedRectangle(cornerRadius: M.cellRadius, style: .continuous)
                                        .strokeBorder(
                                            isSelected ? alertRed.opacity(0.50) : Color.white.opacity(0.07),
                                            lineWidth: isSelected ? 0.8 : 0.5
                                        )
                                )
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(M.innerPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: M.outerRadius, style: .continuous)
                .fill(Color(red: 0.075, green: 0.08, blue: 0.095))
                .overlay(
                    RoundedRectangle(cornerRadius: M.outerRadius, style: .continuous)
                        .strokeBorder(alertRed.opacity(0.24), lineWidth: 0.7)
                )
        )
    }

    private func syncMentionUIState() {
        let visible = isMentionPopupVisible
        uiState.isReminderMentionOpen = visible
        uiState.shouldInterceptReturnForMention = visible && (mentionUserNavigated || activeMentionMatch?.isCompleteClockTime != true)
    }

    private func applyMentionSuggestion(_ suggestion: ReminderSuggestion, context: MentionContext) {
        switch context {
        case .capture:
            if let match = ReminderTime.activeMention(in: captureText) {
                var updated = captureText
                updated.removeSubrange(match.tokenRange)
                captureText = updated
                    .replacingOccurrences(of: "[ \\t]{2,}$", with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
            }
            withAnimation(.easeOut(duration: 0.14)) {
                pendingCaptureReminder = suggestion.time
                manualCaptureMentionOpen = false
                dismissedCaptureMentionText = nil
            }
            uiState.hasActiveDraftText = !captureText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || pendingCaptureReminder != nil
            focusTarget = .capture

        case .big3:
            if let match = ReminderTime.activeMention(in: newBig3Text) {
                var updated = newBig3Text
                updated.removeSubrange(match.tokenRange)
                newBig3Text = updated
                    .replacingOccurrences(of: "[ \\t]{2,}$", with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
            }
            withAnimation(.easeOut(duration: 0.14)) {
                pendingBig3Reminder = suggestion.time
                manualBig3MentionOpen = false
                dismissedBig3MentionText = nil
            }
            focusTarget = .newBig3

        case let .editBig3(id):
            editingBig3Text = Self.removingMentionToken(from: editingBig3Text)
            withAnimation(.easeOut(duration: 0.14)) {
                store.setBig3Reminder(id: id, time: suggestion.time)
            }
            dismissedEditMentionText = nil
            focusTarget = .editBig3(id)

        case let .editInbox(id):
            editingInboxText = Self.removingMentionToken(from: editingInboxText)
            withAnimation(.easeOut(duration: 0.14)) {
                store.setInboxReminder(id: id, time: suggestion.time)
            }
            dismissedEditMentionText = nil
            focusTarget = .editInbox(id)
        }
        mentionSelectedIndex = 0
        mentionUserNavigated = false
        syncMentionUIState()
    }

    private static func removingMentionToken(from text: String) -> String {
        guard let match = ReminderTime.activeMention(in: text) else { return text }
        var updated = text
        updated.removeSubrange(match.tokenRange)
        return updated
            .replacingOccurrences(of: "[ \\t]{2,}$", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private func handleEditMentionTextChange(_ newValue: String) {
        if dismissedEditMentionText != nil && dismissedEditMentionText != newValue {
            dismissedEditMentionText = nil
        }
        mentionSelectedIndex = 0
        mentionUserNavigated = false
        syncMentionUIState()
    }

    private func editMentionPopup(context: MentionContext) -> some View {
        reminderMentionPopup(
            suggestions: activeMentionSuggestions,
            selectedIndex: mentionSelectedIndex,
            onPick: { suggestion in
                applyMentionSuggestion(suggestion, context: context)
            },
            onDismiss: {
                dismissActiveMention()
            }
        )
        .padding(.top, 2) // row stack spacing 4 + 2 = the shared 6pt gap
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func dismissActiveMention() {
        switch activeMentionContext {
        case .capture:
            manualCaptureMentionOpen = false
            if ReminderTime.activeMention(in: captureText) != nil {
                dismissedCaptureMentionText = captureText
            }
        case .big3:
            manualBig3MentionOpen = false
            if ReminderTime.activeMention(in: newBig3Text) != nil {
                dismissedBig3MentionText = newBig3Text
            }
        case .editBig3:
            dismissedEditMentionText = editingBig3Text
        case .editInbox:
            dismissedEditMentionText = editingInboxText
        case nil:
            manualCaptureMentionOpen = false
            manualBig3MentionOpen = false
        }
        mentionUserNavigated = false
        syncMentionUIState()
    }

    private func submitCapture() {
        let reminder = effectiveTodoMode ? pendingCaptureReminder : nil
        guard let item = store.capture(
            captureText,
            forceTodo: isTodoMode,
            lockedKind: lockedCaptureKind,
            reminderTime: reminder
        ) else { return }
        captureText = ""
        pendingCaptureReminder = nil
        manualCaptureMentionOpen = false
        dismissedCaptureMentionText = nil
        uiState.hasActiveDraftText = false
        syncMentionUIState()
        lastAppendedInboxID = item.id
    }

    /// Keeps a just-checked todo visible for a beat, then lets it slide out of the hidden-completed list.
    private func lingerThenHideCompleted(_ id: UUID) {
        lingeringDoneInboxIDs.insert(id)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            withAnimation(.easeOut(duration: 0.25)) {
                _ = lingeringDoneInboxIDs.remove(id)
            }
        }
    }

    private func performCompletionFeedback() {
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        if store.settings.playSubtleSound {
            if let sound = NSSound(named: NSSound.Name("Pop")) {
                sound.volume = 0.25
                sound.play()
            }
        }
    }
}
