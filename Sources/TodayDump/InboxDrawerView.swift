import AppKit
import SwiftUI
import TodayDumpCore
import UniformTypeIdentifiers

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

    @State private var hoveringInboxID: UUID? = nil
    @State private var hoveringBig3ID: UUID? = nil

    enum FocusTarget: Hashable {
        case capture
        case newBig3
        case editBig3(UUID)
    }
    @FocusState private var focusTarget: FocusTarget?

    private let accentGold = Color(red: 0.96, green: 0.76, blue: 0.42)
    private let doneGreen = Color(red: 0.20, green: 0.83, blue: 0.60)
    private let obsidianBlack = Color(red: 0.02, green: 0.02, blue: 0.025)

    private var effectiveTodoMode: Bool {
        if !isTodoMode && CaptureParser.detectsTodoPrefix(captureText) {
            return true
        }
        return isTodoMode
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
        .onChange(of: uiState.focusCaptureTrigger) { _, _ in
            focusTarget = .capture
        }
        .onChange(of: uiState.toggleCaptureModeTrigger) { _, _ in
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
        .onChange(of: uiState.isExpanded) { _, expanded in
            if !expanded {
                focusTarget = nil
                editingBig3ID = nil
                isAddingBig3Inline = false
                draggingBig3ID = nil
                uiState.isDraggingItem = false
            }
        }
    }

    // MARK: - Unified Fluid Morphing Obsidian Shell (Zero View-Swap Flash)

    private var morphingShell: some View {
        let topEarRadius: CGFloat = uiState.isExpanded ? earWidth : 10
        let shape = DrawerSilhouetteShape(
            topCornerRadius: topEarRadius,
            bottomCornerRadius: uiState.isExpanded ? 22 : 11
        )
        let targetWidth = uiState.isExpanded ? (drawerWidth + earWidth * 2) : uiState.compactWidth

        return VStack(spacing: 0) {
            // Top bar: strictly constrained to targetWidth so hidden expanded header NEVER stretches collapsed strip!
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

            // Smoothly unfolding drawer body (remains inside the same clipped silhouette)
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
                .transition(
                    .asymmetric(
                        insertion: .opacity.combined(with: .move(edge: .top)),
                        removal: .opacity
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
        .shadow(
            color: Color.black.opacity(uiState.isExpanded ? 0.56 : 0.22),
            radius: uiState.isExpanded ? 26 : 6,
            x: 0,
            y: uiState.isExpanded ? 14 : 2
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
                    .padding(.bottom, 36)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if !uiState.isExpanded {
                onRequestExpand()
            }
        }
        .animation(.easeOut(duration: 0.18), value: store.transientMessage)
        .animation(.spring(response: 0.26, dampingFraction: 0.88), value: uiState.showArchiveView)
    }

    // MARK: - Collapsed Ambient Top Strip

    private func collapsedTopStrip(earInset: CGFloat) -> some View {
        let safeHorizontalPadding = earInset + 12

        return HStack(spacing: 0) {
            if uiState.hasCameraHousing {
                // Built-in MacBook display: left ear stays quiet, physical camera sits in center, 3 dots sit in right ear
                HStack(spacing: 5) {
                    if uiState.isHoveringTrigger {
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
                // External display without camera housing: crisp compact island with label on left & dots on right
                Text("Today")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.62))
                    .lineLimit(1)

                Spacer(minLength: 8)

                ambientBig3Dots
            }
        }
        .padding(.horizontal, safeHorizontalPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Lights up dot-by-dot as Big 3 items are completed.
    private var ambientBig3Dots: some View {
        let items = store.document.big3Items
        let dotCount = items.isEmpty ? 3 : items.count

        return HStack(spacing: 4.5) {
            ForEach(0..<dotCount, id: \.self) { idx in
                let isDone = idx < items.count ? items[idx].isDone : false
                let isActive = idx < items.count

                Circle()
                    .fill(
                        isDone
                            ? doneGreen
                            : (isActive ? Color.white.opacity(0.28) : Color.white.opacity(0.14))
                    )
                    .frame(width: 5.5, height: 5.5)
                    .shadow(color: isDone ? doneGreen.opacity(0.75) : .clear, radius: 3.5)
                    .scaleEffect(isDone ? 1.08 : 1.0)
                    .animation(.spring(response: 0.28, dampingFraction: 0.72), value: isDone)
            }
        }
    }

    // MARK: - Top Bezel Header

    private var bezelHeader: some View {
        HStack(spacing: 8) {
            Button {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
                    uiState.showArchiveView.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: uiState.showArchiveView ? "chevron.left" : "calendar")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(uiState.showArchiveView ? accentGold : Color.white.opacity(0.45))
                    Text(uiState.showArchiveView ? "返回今日" : DateKeyFormatter.shortHeaderDate(for: Date()))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.68))
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.white.opacity(uiState.showArchiveView ? 0.08 : 0.0))
                )
            }
            .buttonStyle(.plain)
            .help(uiState.showArchiveView ? "返回今日 Inbox" : "查看每日归档")

            Spacer()

            HStack(spacing: 10) {
                ambientBig3Dots

                Button {
                    uiState.isPinned.toggle()
                } label: {
                    Image(systemName: uiState.isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(uiState.isPinned ? accentGold : Color.white.opacity(0.36))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(uiState.isPinned ? "取消固定（移出自动收起）" : "固定展开")

                Button {
                    onOpenSettings()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.36))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("偏好设置 (⌘,)")

                Button {
                    onRequestCollapse()
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.36))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("收起 (Esc)")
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
                .padding(.bottom, 10)
        }
    }

    // MARK: - Morning Whisper

    private func morningWhisperBanner(_ carryover: MorningCarryover) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "sun.horizon")
                .font(.system(size: 11.5))
                .foregroundStyle(accentGold.opacity(0.85))

            Text("昨天留有 \(carryover.totalCount) 项未完成")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.76))

            Spacer()

            Button("结转今日") {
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

            Button("清空") {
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

    // MARK: - Section 1: Big 3 Crown (1...3 Dynamic, Draggable, No Empty Slots)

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
                            Text("沿用昨天 (\(store.previousDayBig3Candidates.count))")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .foregroundStyle(accentGold.opacity(0.92))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(accentGold.opacity(0.13)))
                    }
                    .buttonStyle(.plain)
                    .help("用上一天的 Big 3 填充今天")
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
                    .help("新增一项 Big 3（最多 3 项，也可直接从下方 Pin 上来）")
                }
            }

            if store.document.big3Items.isEmpty {
                // Single calm starter input — never 3 empty boxes begging to be filled
                big3QuickAddRow(placeholder: "定下今天最重要的事…（也可从下方 Pin 任意待办或闪念）")
            } else {
                VStack(spacing: 5) {
                    ForEach(Array(store.document.big3Items.enumerated()), id: \.element.id) { index, item in
                        big3ItemRow(item: item, index: index)
                            .onDrag {
                                draggingBig3ID = item.id
                                uiState.isDraggingItem = true
                                return NSItemProvider(object: item.id.uuidString as NSString)
                            }
                            .onDrop(
                                of: [UTType.text],
                                delegate: Big3ReorderDropDelegate(
                                    targetID: item.id,
                                    draggingID: $draggingBig3ID,
                                    isDraggingFlag: Binding(
                                        get: { uiState.isDraggingItem },
                                        set: { uiState.isDraggingItem = $0 }
                                    ),
                                    onMove: { fromID, toID in
                                        withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                                            store.moveBig3(fromID: fromID, toID: toID)
                                        }
                                    }
                                )
                            )
                    }

                    if isAddingBig3Inline && store.canAddBig3 {
                        big3QuickAddRow(placeholder: "再加一项今日重点…（回车添加，最多 3 项）")
                            .transition(.opacity.combined(with: .move(edge: .top)))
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

        return HStack(spacing: 8) {
            // Subtle drag handle + priority index
            ZStack {
                if isHovered && store.activeBig3Count > 1 {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.38))
                } else {
                    Text("0\(index + 1)")
                        .font(.system(size: 10, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(accentGold.opacity(0.52))
                }
            }
            .frame(width: 16)

            Button {
                let completed = store.toggleBig3(id: item.id)
                if completed { performCompletionFeedback() }
            } label: {
                ZStack {
                    Circle()
                        .strokeBorder(
                            item.isDone ? doneGreen : accentGold.opacity(0.62),
                            lineWidth: 1.5
                        )
                        .background(Circle().fill(item.isDone ? doneGreen : Color.clear))
                        .frame(width: 16, height: 16)

                    if item.isDone {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Color.black)
                    }
                }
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
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(item.isDone ? Color.white.opacity(0.32) : Color.white.opacity(0.93))
                    .strikethrough(item.isDone, color: Color.white.opacity(0.28))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        editingBig3Text = item.text
                        editingBig3ID = item.id
                        focusTarget = .editBig3(item.id)
                    }
            }

            if isHovered && editingBig3ID != item.id {
                HStack(spacing: 3) {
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
                    .help("取消置顶，退回 Inbox")

                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            store.removeBig3(id: item.id)
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.42))
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .help("移除")
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(isHovered ? 0.075 : 0.045))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            isBeingDragged ? accentGold.opacity(0.45) : Color.white.opacity(isHovered ? 0.10 : 0.045),
                            lineWidth: isBeingDragged ? 1.0 : 0.5
                        )
                )
        )
        .opacity(isBeingDragged ? 0.72 : 1.0)
        .onHover { hovering in
            hoveringBig3ID = hovering ? item.id : (hoveringBig3ID == item.id ? nil : hoveringBig3ID)
        }
    }

    // MARK: - Section 2: Unified Inbox (Default Todo, Tab to Toggle)

    private var inboxSection: some View {
        VStack(spacing: 9) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        isTodoMode.toggle()
                    }
                    focusTarget = .capture
                } label: {
                    Text(effectiveTodoMode ? "Todo" : "Note")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(effectiveTodoMode ? Color(red: 0.58, green: 0.77, blue: 0.99) : Color.white.opacity(0.62))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(effectiveTodoMode ? Color.blue.opacity(0.22) : Color.white.opacity(0.09))
                        )
                }
                .buttonStyle(.plain)
                .help("按 Tab 切换 Todo / Note")

                TextField(
                    "",
                    text: $captureText,
                    prompt: Text(effectiveTodoMode ? "记一条待办… 按 Tab 切闪念，回车落袋" : "记一条闪念… 按 Tab 切待办，回车落袋")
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

            if !store.document.inbox.isEmpty {
                HStack(spacing: 4) {
                    ForEach(InboxFilter.allCases, id: \.self) { filter in
                        Button {
                            activeFilter = filter
                        } label: {
                            Text(filter.label)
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
                        Button("清理已完成") {
                            withAnimation(.easeOut(duration: 0.2)) {
                                _ = store.clearCompletedInboxTodos()
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.36))
                    } else {
                        let count = store.filteredInbox(activeFilter).count
                        Text("\(count) 项")
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                            .foregroundStyle(Color.white.opacity(0.28))
                    }
                }
            }

            let items = store.filteredInbox(activeFilter)
            if items.isEmpty {
                emptyStreamPlaceholder
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 2) {
                        ForEach(items) { item in
                            inboxRow(item)
                        }
                    }
                    .padding(.vertical, 1)
                }
                .frame(maxHeight: 205)
            }
        }
    }

    private var emptyStreamPlaceholder: some View {
        HStack(spacing: 6) {
            Text(store.document.inbox.isEmpty ? "大脑已清空。直接打字回车落袋，按 Tab 切换 Todo / Note。" : "当前筛选下为空")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.white.opacity(0.26))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
    }

    private func inboxRow(_ item: InboxItem) -> some View {
        let isHovered = hoveringInboxID == item.id

        return HStack(alignment: .top, spacing: 9) {
            if item.kind == .todo {
                Button {
                    store.toggleInboxTodo(item.id)
                } label: {
                    ZStack {
                        Circle()
                            .strokeBorder(
                                item.isDone ? doneGreen : Color.white.opacity(0.34),
                                lineWidth: 1.4
                            )
                            .background(Circle().fill(item.isDone ? doneGreen : Color.clear))
                            .frame(width: 15, height: 15)

                        if item.isDone {
                            Image(systemName: "checkmark")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(Color.black)
                        }
                    }
                    .padding(.top, 2)
                }
                .buttonStyle(.plain)
            } else {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.white.opacity(0.22))
                    .frame(width: 2.5, height: 13)
                    .padding(.horizontal, 6)
                    .padding(.top, 3)
            }

            Text(item.text)
                .font(.system(size: 13))
                .foregroundStyle(item.isDone ? Color.white.opacity(0.32) : Color.white.opacity(0.88))
                .strikethrough(item.isDone, color: Color.white.opacity(0.26))
                .lineSpacing(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)

            if isHovered {
                HStack(spacing: 3) {
                    // Both Todo and Note can be pinned straight into Big 3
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
                    .help("Pin 到今日 Big 3")

                    if item.kind == .note {
                        Button {
                            store.convertNoteToTodo(item.id)
                        } label: {
                            Text("转 Todo")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.62))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(item.text, forType: .string)
                        store.showMessage("已复制")
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 9.5))
                            .foregroundStyle(Color.white.opacity(0.45))
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.plain)
                    .help("复制")

                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            store.deleteInboxItem(item.id)
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.42))
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.plain)
                    .help("删除")
                }
            } else {
                Text(DateKeyFormatter.timeString(for: item.createdAt))
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.26))
                    .padding(.top, 2)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6.5)
        .background {
            let bgOpacity: Double = isHovered ? 0.05 : 0.0
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(white: 1.0, opacity: bgOpacity))
        }
        .onHover { hovering in
            hoveringInboxID = hovering ? item.id : (hoveringInboxID == item.id ? nil : hoveringInboxID)
        }
    }

    // MARK: - Inline Archive View

    private var archiveView: some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.document.archives.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "tray")
                        .font(.system(size: 20))
                        .foregroundStyle(Color.white.opacity(0.24))
                    Text("尚无历史归档")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.48))
                    Text("按日文件夹模式下，每天的 YYYY-MM-DD.md 会直接显示在这里。")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.28))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 44)
                .padding(.horizontal, 24)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 10) {
                        ForEach(store.document.archives) { archive in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(archive.dateKey)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(accentGold.opacity(0.85))
                                    Spacer()
                                    Text("Big 3 · \(archive.completedBig3Count)/\(archive.big3.count)")
                                        .font(.system(size: 10.5))
                                        .monospacedDigit()
                                        .foregroundStyle(Color.white.opacity(0.36))
                                }

                                ForEach(archive.big3) { item in
                                    HStack(spacing: 6) {
                                        Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(item.isDone ? doneGreen : Color.white.opacity(0.32))
                                        Text(item.text)
                                            .font(.system(size: 12))
                                            .foregroundStyle(Color.white.opacity(item.isDone ? 0.52 : 0.85))
                                            .lineLimit(2)
                                    }
                                }

                                ForEach(archive.inbox) { item in
                                    HStack(alignment: .top, spacing: 6) {
                                        Text(item.kind == .todo ? (item.isDone ? "☑" : "☐") : "·")
                                            .font(.system(size: 11))
                                            .foregroundStyle(Color.white.opacity(0.36))
                                        Text(item.text)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(Color.white.opacity(0.64))
                                            .lineLimit(3)
                                    }
                                }
                            }
                            .padding(11)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.white.opacity(0.04))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5)
                                    )
                            )
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
                .frame(maxHeight: 330)
            }
        }
    }

    // MARK: - Footer Bar

    private var footerBar: some View {
        HStack(spacing: 8) {
            storageFooterIndicator
            Spacer()
            Text("Tab 切 Todo/Note · ↵ 落袋 · Esc 收起")
                .font(.system(size: 10.5))
                .foregroundStyle(Color.white.opacity(0.26))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.white.opacity(0.05))
                .frame(height: 0.5)
        }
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
                            .help("已自动识别 Vault：\(vault.vaultName)")
                    } else {
                        Circle()
                            .fill(doneGreen.opacity(0.8))
                            .frame(width: 5, height: 5)
                    }
                    Text(fileName)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.white.opacity(0.42))
                        .lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            .help("当前 Markdown 文件：\(store.activeMarkdownFileURL.path)")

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
                    Text("已同步外部改动")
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
                    Text("读写失败")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.orange.opacity(0.85))
                }
            }
            .buttonStyle(.plain)
            .help(reason)
        }
    }

    // MARK: - Actions & Tactile Feedback

    private func submitCapture() {
        guard store.capture(captureText, forceTodo: isTodoMode) != nil else { return }
        captureText = ""
        uiState.hasActiveDraftText = false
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

private struct Big3ReorderDropDelegate: DropDelegate {
    let targetID: UUID
    @Binding var draggingID: UUID?
    @Binding var isDraggingFlag: Bool
    let onMove: (UUID, UUID) -> Void

    func dropEntered(info: DropInfo) {
        guard let sourceID = draggingID, sourceID != targetID else { return }
        onMove(sourceID, targetID)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingID = nil
        isDraggingFlag = false
        return true
    }

    func dropExited(info: DropInfo) {}
}
