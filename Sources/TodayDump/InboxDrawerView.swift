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
    @State private var big3DragOffsetY: CGFloat = 0
    @State private var big3GrabOffsetY: CGFloat? = nil
    @State private var big3LastPointerY: CGFloat? = nil
    @State private var big3RowFrames: [UUID: CGRect] = [:]
    @State private var big3DidReorderDuringDrag: Bool = false

    @State private var editingInboxID: UUID? = nil
    @State private var editingInboxText: String = ""
    @State private var draggingInboxID: UUID? = nil
    @State private var inboxDragOffsetY: CGFloat = 0
    @State private var inboxGrabOffsetY: CGFloat? = nil
    @State private var inboxLastPointerY: CGFloat? = nil
    @State private var inboxRowFrames: [UUID: CGRect] = [:]
    @State private var inboxDidReorderDuringDrag: Bool = false

    @State private var hoveringInboxID: UUID? = nil
    @State private var hoveringBig3ID: UUID? = nil
    @State private var hoveringArchiveItemID: UUID? = nil
    @State private var hoveringArchiveDayKey: String? = nil
    @State private var syncedArchiveItemIDs: Set<UUID> = []

    enum PendingDeleteTarget: Equatable {
        case big3(UUID)
        case inbox(UUID)
        case clearCompleted
    }
    @State private var pendingDelete: PendingDeleteTarget? = nil
    @State private var pendingDeleteResetTask: Task<Void, Never>? = nil
    @State private var lastAppendedInboxID: UUID? = nil

    enum FocusTarget: Hashable {
        case capture
        case newBig3
        case editBig3(UUID)
        case editInbox(UUID)
    }
    @FocusState private var focusTarget: FocusTarget?

    private let accentGold = Color(red: 0.96, green: 0.76, blue: 0.42)
    private let doneGreen = Color(red: 0.20, green: 0.83, blue: 0.60)
    private let deleteRed = Color(red: 0.94, green: 0.32, blue: 0.30)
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

    var body: some View {
        VStack(spacing: 0) {
            morphingShell
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: captureText) { _, newValue in
            uiState.hasActiveDraftText = !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        .onChange(of: isAddingBig3Inline) { _, _ in
            uiState.isEditingInline = isAddingBig3Inline || editingBig3ID != nil || editingInboxID != nil
        }
        .onChange(of: editingBig3ID) { _, _ in
            uiState.isEditingInline = isAddingBig3Inline || editingBig3ID != nil || editingInboxID != nil
        }
        .onChange(of: editingInboxID) { _, _ in
            uiState.isEditingInline = isAddingBig3Inline || editingBig3ID != nil || editingInboxID != nil
        }
        .onChange(of: uiState.dragEndTrigger) { _, _ in
            resetAllDragStates()
        }
        .onChange(of: uiState.cancelInlineEditTrigger) { _, _ in
            withAnimation(.easeOut(duration: 0.14)) {
                isAddingBig3Inline = false
                editingBig3ID = nil
                editingInboxID = nil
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
        let topEarRadius: CGFloat = uiState.isExpanded ? earWidth : 10
        let shape = DrawerSilhouetteShape(
            topCornerRadius: topEarRadius,
            bottomCornerRadius: uiState.isExpanded ? 22 : 11
        )
        let targetWidth = uiState.isExpanded ? (drawerWidth + earWidth * 2) : uiState.compactWidth

        return VStack(spacing: 0) {
            Group {
                if uiState.isExpanded {
                    bezelHeader
                        .padding(.horizontal, earWidth)
                        .transition(.opacity)
                } else {
                    collapsedTopStrip(earInset: topEarRadius)
                        .transition(.opacity)
                }
            }
            .frame(width: targetWidth, height: max(uiState.compactHeight, uiState.isExpanded ? 34 : uiState.compactHeight))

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
                .padding(.horizontal, earWidth)
                .compositingGroup()
                .transition(.opacity)
            }
        }
        .frame(width: targetWidth, alignment: .top)
        .background(obsidianBlack)
        .clipShape(shape)
        .overlay(
            shape
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(uiState.isExpanded ? 0.05 : (uiState.isHoveringTrigger ? 0.14 : 0.04)),
                            Color.white.opacity(uiState.isExpanded ? 0.10 : 0.04),
                            Color.white.opacity(uiState.isExpanded ? 0.06 : 0.04)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.6
                )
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

    // MARK: - Collapsed Ambient Top Strip (Shows focused task snippet when focusing, else "Today")

    private func collapsedTopStrip(earInset: CGFloat) -> some View {
        let safeHorizontalPadding = earInset + 12
        let focusLabel = store.collapsedFocusLabel

        return HStack(spacing: 0) {
            if uiState.hasCameraHousing {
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
                .onPreferenceChange(Big3RowFramePreferenceKey.self) { frames in
                    if frames != big3RowFrames {
                        big3RowFrames = frames
                    }
                    if let draggedID = draggingBig3ID,
                       let pointerY = big3LastPointerY,
                       let frame = frames[draggedID] {
                        let desiredMidY = pointerY - (big3GrabOffsetY ?? 0)
                        big3DragOffsetY = desiredMidY - frame.midY
                    }
                }
            }
        }
    }

    private func big3QuickAddRow(placeholder: String) -> some View {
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
                if store.addBig3(text: newBig3Text) {
                    newBig3Text = ""
                    isAddingBig3Inline = false
                    focusTarget = .capture
                }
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
    }

    private func big3ItemRow(item: Big3Item, index: Int) -> some View {
        let isHovered = hoveringBig3ID == item.id
        let isBeingDragged = draggingBig3ID == item.id
        let isConfirmingDelete = pendingDelete == .big3(item.id)

        return HStack(spacing: 6) {
            Text("0\(index + 1)")
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(accentGold.opacity(0.52))
                .frame(width: 16, height: 22)

            // Solid 24x24 hit target isolated from drag gestures so clicks always fire immediately
            Button {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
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
                                    item.isDone ? doneGreen : accentGold.opacity(0.70),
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
                    .font(.system(size: 13, weight: item.isFocused && !item.isDone ? .medium : .regular))
                    .foregroundStyle(
                        item.isDone
                            ? Color.white.opacity(0.32)
                            : (item.isFocused ? accentGold : Color.white.opacity(0.93))
                    )
                    .strikethrough(item.isDone, color: Color.white.opacity(0.28))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        disarmDelete()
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
                            Button {
                                withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
                                    _ = store.toggleBig3Focus(id: item.id)
                                }
                            } label: {
                                Image(systemName: item.isFocused ? "sun.max.fill" : "scope")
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
                            : (item.isFocused && !item.isDone
                                ? accentGold.opacity(isHovered ? 0.11 : 0.08)
                                : Color.white.opacity(isHovered ? 0.075 : 0.045)))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            isBeingDragged
                                ? accentGold.opacity(0.55)
                                : (isConfirmingDelete
                                    ? deleteRed.opacity(0.42)
                                    : (item.isFocused && !item.isDone ? accentGold.opacity(0.38) : Color.white.opacity(isHovered ? 0.10 : 0.045))),
                            lineWidth: (isBeingDragged || isConfirmingDelete || (item.isFocused && !item.isDone)) ? 0.9 : 0.5
                        )
                )
        )
        .background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: Big3RowFramePreferenceKey.self,
                    value: [item.id: proxy.frame(in: .named("big3List"))]
                )
            }
        )
        .scaleEffect(isBeingDragged ? 1.015 : 1.0)
        .offset(y: isBeingDragged ? big3DragOffsetY : 0)
        .zIndex(isBeingDragged ? 100 : 0)
        .onHover { hovering in
            hoveringBig3ID = hovering ? item.id : (hoveringBig3ID == item.id ? nil : hoveringBig3ID)
        }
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

                if store.completedInboxTodoCount > 0 {
                    if pendingDelete == .clearCompleted {
                        inlineDeleteConfirmation(
                            confirmLabel: t.confirmClearCompleted(store.completedInboxTodoCount),
                            onConfirm: {
                                disarmDelete()
                                withAnimation(.easeOut(duration: 0.2)) {
                                    _ = store.clearCompletedInboxTodos()
                                }
                            },
                            onCancel: {
                                disarmDelete()
                            }
                        )
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .trailing)))
                    } else {
                        Button(t.clearCompleted) {
                            armDelete(.clearCompleted)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.38))
                    }
                } else if !store.document.inbox.isEmpty {
                    Text(t.itemCount(store.filteredInbox(activeFilter).count))
                        .font(.system(size: 10.5))
                        .monospacedDigit()
                        .foregroundStyle(Color.white.opacity(0.28))
                }
            }

            let items = store.filteredInbox(activeFilter)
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
                        .onPreferenceChange(InboxRowFramePreferenceKey.self) { frames in
                            if frames != inboxRowFrames {
                                inboxRowFrames = frames
                            }
                            if let draggedID = draggingInboxID,
                               let pointerY = inboxLastPointerY,
                               let frame = frames[draggedID] {
                                let desiredMidY = pointerY - (inboxGrabOffsetY ?? 0)
                                inboxDragOffsetY = desiredMidY - frame.midY
                            }
                        }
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

            // Capture input dock anchored cleanly at the bottom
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
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(focusTarget == .capture ? 0.075 : 0.048))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                Color.white.opacity(focusTarget == .capture ? 0.22 : 0.085),
                                lineWidth: 0.6
                            )
                    )
            )
            .padding(.top, 2)
        }
    }

    private var emptyStreamPlaceholder: some View {
        Text(store.document.inbox.isEmpty ? t.emptyInboxHint : t.emptyFilterHint)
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

        return HStack(alignment: .top, spacing: 9) {
            if item.kind == .todo {
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
                        store.toggleInboxTodo(item.id)
                    }
                } label: {
                    ZStack {
                        Color.white.opacity(0.001)
                        Circle()
                            .fill(item.isDone ? doneGreen : Color.white.opacity(0.001))
                            .overlay(
                                Circle()
                                    .strokeBorder(
                                        item.isDone ? doneGreen : Color.white.opacity(0.42),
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
                    .font(.system(size: 13))
                    .foregroundStyle(item.isDone ? Color.white.opacity(0.32) : Color.white.opacity(0.88))
                    .strikethrough(item.isDone, color: Color.white.opacity(0.26))
                    .lineSpacing(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        disarmDelete()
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
                    Button {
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
                Text(DateKeyFormatter.timeString(for: item.createdAt, timeZone: store.activeTimeZone))
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.26))
                    .padding(.top, 2)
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
                        : (isConfirmingDelete ? deleteRed.opacity(0.08) : Color(white: 1.0, opacity: bgOpacity))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            isBeingDragged
                                ? Color.white.opacity(0.26)
                                : (isConfirmingDelete ? deleteRed.opacity(0.40) : (isEditing ? Color.white.opacity(0.18) : Color.clear)),
                            lineWidth: (isBeingDragged || isConfirmingDelete) ? 0.8 : 0.6
                        )
                )
        }
        .background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: InboxRowFramePreferenceKey.self,
                    value: [item.id: proxy.frame(in: .named("inboxList"))]
                )
            }
        )
        .scaleEffect(isBeingDragged ? 1.015 : 1.0)
        .offset(y: isBeingDragged ? inboxDragOffsetY : 0)
        .zIndex(isBeingDragged ? 100 : 0)
        .onHover { hovering in
            hoveringInboxID = hovering ? item.id : (hoveringInboxID == item.id ? nil : hoveringInboxID)
        }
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

    // MARK: - 120Hz Direct Drag-to-Reorder Engine (Zero NSDraggingSession Latency)

    private func handleBig3DragChanged(itemID: UUID, value: DragGesture.Value) {
        if draggingBig3ID != itemID {
            disarmDelete()
            draggingBig3ID = itemID
            big3DidReorderDuringDrag = false
            uiState.isDraggingItem = true
            if let frame = big3RowFrames[itemID] {
                big3GrabOffsetY = value.startLocation.y - frame.midY
            } else {
                big3GrabOffsetY = 0
            }
        }

        big3LastPointerY = value.location.y
        let desiredMidY = value.location.y - (big3GrabOffsetY ?? 0)
        if let currentFrame = big3RowFrames[itemID] {
            big3DragOffsetY = desiredMidY - currentFrame.midY
        } else {
            big3DragOffsetY = value.translation.height
        }

        let items = store.document.big3Items
        guard let currentIndex = items.firstIndex(where: { $0.id == itemID }) else { return }

        if currentIndex + 1 < items.count {
            let nextID = items[currentIndex + 1].id
            if let nextFrame = big3RowFrames[nextID], desiredMidY > nextFrame.midY {
                withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                    store.moveBig3(fromID: itemID, toID: nextID, persist: false)
                }
                big3DidReorderDuringDrag = true
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                return
            }
        }

        if currentIndex - 1 >= 0 {
            let prevID = items[currentIndex - 1].id
            if let prevFrame = big3RowFrames[prevID], desiredMidY < prevFrame.midY {
                withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                    store.moveBig3(fromID: itemID, toID: prevID, persist: false)
                }
                big3DidReorderDuringDrag = true
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
        }
    }

    private func handleBig3DragEnded() {
        let shouldPersist = big3DidReorderDuringDrag
        withAnimation(.spring(response: 0.18, dampingFraction: 0.88)) {
            draggingBig3ID = nil
            big3DragOffsetY = 0
        }
        big3GrabOffsetY = nil
        big3LastPointerY = nil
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
            inboxDidReorderDuringDrag = false
            uiState.isDraggingItem = true
            if let frame = inboxRowFrames[itemID] {
                inboxGrabOffsetY = value.startLocation.y - frame.midY
            } else {
                inboxGrabOffsetY = 0
            }
        }

        inboxLastPointerY = value.location.y
        let desiredMidY = value.location.y - (inboxGrabOffsetY ?? 0)
        if let currentFrame = inboxRowFrames[itemID] {
            inboxDragOffsetY = desiredMidY - currentFrame.midY
        } else {
            inboxDragOffsetY = value.translation.height
        }

        let visibleItems = store.filteredInbox(activeFilter)
        guard let currentIndex = visibleItems.firstIndex(where: { $0.id == itemID }) else { return }

        if currentIndex + 1 < visibleItems.count {
            let nextID = visibleItems[currentIndex + 1].id
            if let nextFrame = inboxRowFrames[nextID], desiredMidY > nextFrame.midY {
                withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                    store.moveInboxItem(fromID: itemID, toID: nextID, persist: false)
                }
                inboxDidReorderDuringDrag = true
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                return
            }
        }

        if currentIndex - 1 >= 0 {
            let prevID = visibleItems[currentIndex - 1].id
            if let prevFrame = inboxRowFrames[prevID], desiredMidY < prevFrame.midY {
                withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                    store.moveInboxItem(fromID: itemID, toID: prevID, persist: false)
                }
                inboxDidReorderDuringDrag = true
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
        }
    }

    private func handleInboxDragEnded() {
        let shouldPersist = inboxDidReorderDuringDrag
        withAnimation(.spring(response: 0.18, dampingFraction: 0.88)) {
            draggingInboxID = nil
            inboxDragOffsetY = 0
        }
        inboxGrabOffsetY = nil
        inboxLastPointerY = nil
        inboxDidReorderDuringDrag = false
        uiState.isDraggingItem = false
        if shouldPersist {
            store.commitInboxReorder()
        }
    }

    private func resetAllDragStates() {
        draggingBig3ID = nil
        big3DragOffsetY = 0
        big3GrabOffsetY = nil
        big3LastPointerY = nil
        big3DidReorderDuringDrag = false
        draggingInboxID = nil
        inboxDragOffsetY = 0
        inboxGrabOffsetY = nil
        inboxLastPointerY = nil
        inboxDidReorderDuringDrag = false
    }

    private func submitCapture() {
        guard let item = store.capture(captureText, forceTodo: isTodoMode, lockedKind: lockedCaptureKind) else { return }
        captureText = ""
        uiState.hasActiveDraftText = false
        lastAppendedInboxID = item.id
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

private struct Big3RowFramePreferenceKey: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]

    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

private struct InboxRowFramePreferenceKey: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]

    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}
