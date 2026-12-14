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
    @State private var forceTodoMode: Bool = false
    @State private var activeFilter: InboxFilter = .all
    @State private var big3Drafts: [String] = ["", "", ""]
    @State private var editingBig3Slot: Int? = nil
    @State private var hoveringInboxID: UUID? = nil
    @State private var hoveringBig3Slot: Int? = nil

    enum FocusTarget: Hashable {
        case capture
        case big3(Int)
    }
    @FocusState private var focusTarget: FocusTarget?

    private let accentGold = Color(red: 0.96, green: 0.76, blue: 0.42)
    private let doneGreen = Color(red: 0.20, green: 0.83, blue: 0.60)
    private let obsidianBlack = Color(red: 0.02, green: 0.02, blue: 0.025)

    private var effectiveTodoMode: Bool {
        forceTodoMode || CaptureParser.detectsTodoPrefix(captureText)
    }

    var body: some View {
        VStack(spacing: 0) {
            shellView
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
            forceTodoMode.toggle()
            focusTarget = .capture
        }
        .onChange(of: uiState.focusBig3SlotTrigger.token) { _, _ in
            let slot = uiState.focusBig3SlotTrigger.slot
            if store.document.big3Slots[slot] == nil {
                focusTarget = .big3(slot)
            } else {
                let completed = store.toggleBig3Slot(slot)
                if completed { performCompletionFeedback() }
            }
        }
        .onChange(of: uiState.isExpanded) { _, expanded in
            if !expanded {
                focusTarget = nil
                editingBig3Slot = nil
            }
        }
    }

    // MARK: - Outer Obsidian Shell

    @ViewBuilder
    private var shellView: some View {
        let shape = DrawerSilhouetteShape(
            topCornerRadius: uiState.isExpanded ? earWidth : 10,
            bottomCornerRadius: uiState.isExpanded ? 22 : 12
        )

        ZStack(alignment: .top) {
            if uiState.isExpanded {
                expandedContent
                    .padding(.horizontal, earWidth)
                    .frame(width: drawerWidth + earWidth * 2)
                    .background(obsidianBlack)
                    .clipShape(shape)
                    .overlay(
                        shape
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(0.05),
                                        Color.white.opacity(0.10),
                                        Color.white.opacity(0.06)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.6
                            )
                    )
                    .shadow(color: Color.black.opacity(0.55), radius: 26, x: 0, y: 14)
            } else {
                collapsedTopStrip
                    .frame(width: uiState.compactWidth, height: uiState.compactHeight)
                    .background(obsidianBlack)
                    .clipShape(shape)
                    .overlay(
                        shape
                            .strokeBorder(
                                Color.white.opacity(uiState.isHoveringTrigger ? 0.14 : 0.04),
                                lineWidth: 0.5
                            )
                    )
                    .contentShape(Rectangle())
                    .onTapGesture {
                        onRequestExpand()
                    }
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.84), value: uiState.isExpanded)
    }

    // MARK: - Collapsed Ambient Top Strip

    private var collapsedTopStrip: some View {
        HStack(spacing: 0) {
            // Left ear
            HStack(spacing: 5) {
                if !uiState.hasCameraHousing {
                    Text("Today")
                        .font(.system(size: 10.5, weight: .medium, design: .default))
                        .foregroundStyle(Color.white.opacity(0.52))
                } else if uiState.isHoveringTrigger {
                    Circle()
                        .fill(accentGold.opacity(0.75))
                        .frame(width: 4.5, height: 4.5)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 18)

            // Center spacer matching top camera housing
            if uiState.hasCameraHousing {
                Spacer()
                    .frame(width: max(uiState.cameraHousingWidth - 16, 120))
            }

            // Right ear — 3 ambient dots for Big 3
            HStack(spacing: 5) {
                if store.settings.showAmbientDots {
                    ambientBig3Dots
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, 18)
        }
    }

    private var ambientBig3Dots: some View {
        HStack(spacing: 4.5) {
            ForEach(0..<3, id: \.self) { idx in
                let slot = store.document.big3Slots[idx]
                Circle()
                    .fill(dotColor(for: slot))
                    .frame(width: 5.5, height: 5.5)
                    .shadow(color: (slot?.isDone == true) ? doneGreen.opacity(0.6) : .clear, radius: 3)
            }
        }
    }

    private func dotColor(for slot: Big3Item?) -> Color {
        guard let slot else { return Color.white.opacity(0.16) }
        return slot.isDone ? doneGreen : accentGold.opacity(0.72)
    }

    // MARK: - Expanded Drawer Content

    private var expandedContent: some View {
        VStack(spacing: 0) {
            bezelHeader

            if uiState.showArchiveView {
                archiveView
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            } else {
                mainInboxView
                    .transition(.opacity.combined(with: .move(edge: .leading)))
            }

            footerBar
        }
        .overlay(alignment: .bottom) {
            if let message = store.transientMessage {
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
                    .padding(.bottom, 34)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.easeOut(duration: 0.18), value: store.transientMessage)
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: uiState.showArchiveView)
    }

    // MARK: - Top Bezel Header

    private var bezelHeader: some View {
        HStack(spacing: 8) {
            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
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
        .frame(height: max(uiState.compactHeight, 34))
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
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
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

    // MARK: - Section 1: Big 3 Crown

    private var big3Section: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("BIG 3")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(1.1)
                    .foregroundStyle(accentGold.opacity(0.88))

                Spacer()

                Text("\(store.completedBig3Count) / \(max(store.activeBig3Count, 3))")
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.32))
            }

            VStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    big3SlotRow(index: index)
                }
            }
        }
    }

    @ViewBuilder
    private func big3SlotRow(index: Int) -> some View {
        let slot = store.document.big3Slots[index]
        let isHovered = hoveringBig3Slot == index

        if let item = slot {
            HStack(spacing: 9) {
                Text("0\(index + 1)")
                    .font(.system(size: 10, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(accentGold.opacity(0.5))
                    .frame(width: 16)

                Button {
                    let completed = store.toggleBig3Slot(index)
                    if completed { performCompletionFeedback() }
                } label: {
                    ZStack {
                        Circle()
                            .strokeBorder(
                                item.isDone ? doneGreen : accentGold.opacity(0.6),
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

                if editingBig3Slot == index {
                    TextField("", text: $big3Drafts[index])
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.white.opacity(0.94))
                        .focused($focusTarget, equals: .big3(index))
                        .onSubmit {
                            store.setBig3Slot(index, text: big3Drafts[index])
                            editingBig3Slot = nil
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
                            big3Drafts[index] = item.text
                            editingBig3Slot = index
                            focusTarget = .big3(index)
                        }
                }

                if isHovered && editingBig3Slot != index {
                    HStack(spacing: 3) {
                        Button {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                                store.demoteBig3Slot(index)
                            }
                        } label: {
                            Text("↓ Inbox")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.58))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                        .help("退回到 Inbox")

                        Button {
                            withAnimation(.easeOut(duration: 0.16)) {
                                store.clearBig3Slot(index)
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
                            .strokeBorder(Color.white.opacity(isHovered ? 0.10 : 0.045), lineWidth: 0.5)
                    )
            )
            .onHover { hovering in
                hoveringBig3Slot = hovering ? index : (hoveringBig3Slot == index ? nil : hoveringBig3Slot)
            }
        } else {
            HStack(spacing: 9) {
                Text("0\(index + 1)")
                    .font(.system(size: 10, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(accentGold.opacity(0.34))
                    .frame(width: 16)

                TextField(
                    "",
                    text: $big3Drafts[index],
                    prompt: Text("今天最重要的第 \(index + 1) 件事…")
                        .foregroundStyle(Color.white.opacity(0.24))
                )
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(Color.white.opacity(0.92))
                .focused($focusTarget, equals: .big3(index))
                .onSubmit {
                    if store.setBig3Slot(index, text: big3Drafts[index]) {
                        big3Drafts[index] = ""
                        focusTarget = .capture
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        style: StrokeStyle(lineWidth: 0.6, dash: [4, 3])
                    )
                    .foregroundStyle(
                        focusTarget == .big3(index)
                            ? accentGold.opacity(0.45)
                            : Color.white.opacity(isHovered ? 0.18 : 0.10)
                    )
            )
            .onHover { hovering in
                hoveringBig3Slot = hovering ? index : (hoveringBig3Slot == index ? nil : hoveringBig3Slot)
            }
        }
    }

    // MARK: - Section 2: Unified Inbox

    private var inboxSection: some View {
        VStack(spacing: 9) {
            // Single zero-friction capture input
            HStack(spacing: 8) {
                Button {
                    forceTodoMode.toggle()
                    focusTarget = .capture
                } label: {
                    Text(effectiveTodoMode ? "Todo" : "Note")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(effectiveTodoMode ? Color(red: 0.58, green: 0.77, blue: 0.99) : Color.white.opacity(0.58))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(effectiveTodoMode ? Color.blue.opacity(0.22) : Color.white.opacity(0.08))
                        )
                }
                .buttonStyle(.plain)
                .help("切换闪念 / 待办 (⌘T)")

                TextField(
                    "",
                    text: $captureText,
                    prompt: Text("随时倾倒想法… 输入 [] 自动变待办")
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

            // Whisper-quiet filter row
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

            // Stream list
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
            Text(store.document.inbox.isEmpty ? "大脑已清空。想到什么，直接打字回车。" : "当前筛选下为空")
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
                    if item.kind == .todo {
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                _ = store.promoteInboxItemToBig3(item.id)
                            }
                        } label: {
                            Text("↑ Big 3")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(accentGold)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(RoundedRectangle(cornerRadius: 5).fill(accentGold.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                        .help("晋升为今日 Big 3")
                    } else {
                        Button {
                            store.convertNoteToTodo(item.id)
                        } label: {
                            Text("转 Todo")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.65))
                                .padding(.horizontal, 6)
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
                    Text("开启按日文件夹模式后，每天的 YYYY-MM-DD.md 会直接显示在这里，可直接与 Obsidian 双向同步。")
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
            obsidianFooterIndicator
            Spacer()
            Text("⌘T 切换 · ↵ 落袋 · Esc 收起")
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
    private var obsidianFooterIndicator: some View {
        switch store.syncStatus {
        case .ready(let fileName):
            Button {
                onOpenSettings()
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(doneGreen.opacity(0.85))
                        .frame(width: 5, height: 5)
                    Text(fileName)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.white.opacity(0.42))
                        .lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            .help("当前唯一 Markdown 数据源：\(store.activeMarkdownFileURL.path)")

        case .reloadedFromDisk:
            Button {
                onOpenSettings()
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(accentGold.opacity(0.9))
                        .frame(width: 5, height: 5)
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
        guard store.capture(captureText, forceTodo: forceTodoMode) != nil else { return }
        captureText = ""
        forceTodoMode = false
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
