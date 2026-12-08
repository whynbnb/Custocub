import SwiftUI

/// 「全部快照」页面：左侧快照列表，右侧当前快照的应用清单。
struct SnapshotsView: View {
    @EnvironmentObject private var store: CustocubStore
    @Binding var snapshotToDelete: AppSnapshot?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if !store.unreadableSnapshotFiles.isEmpty {
                Label(L.t("无法读取 %d 个快照文件", store.unreadableSnapshotFiles.count), systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(8)
                    .help(store.unreadableSnapshotFiles.joined(separator: "\n"))
            }

            GeometryReader { geometry in
                HSplitView {
                    snapshotList
                        .frame(minWidth: 200, idealWidth: 240, maxWidth: 320, maxHeight: .infinity)

                    Group {
                        if let snapshot = store.selectedSnapshot {
                            SnapshotAppsView(snapshot: snapshot)
                        } else if store.isLoadingSnapshots {
                            ProgressView("正在读取快照…")
                        } else if store.snapshots.isEmpty {
                            emptyState
                        } else {
                            selectSnapshotState
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
        }
        .navigationTitle("快照")
        .onAppear {
            normalizeSelection()
        }
        .onChange(of: store.snapshots.map(\.id)) { _, _ in
            normalizeSelection()
        }
        .onChange(of: store.browserSnapshotID) { _, _ in
            // 切换快照后不要继续显示上一个快照里的应用详情。
            store.selectedAppID = nil
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "camera")
                .foregroundStyle(.secondary)

            Text(L.t("%d 个快照", store.snapshots.count))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .fixedSize()

            Spacer(minLength: 0)

            SnapshotSaveStatusLabel(
                isSaving: store.isSavingSnapshot,
                savingText: L.t("正在准备快照…"),
                savedMessage: store.snapshotSavedMessage
            )

            if !store.isSavingSnapshot, store.snapshotSavedMessage == nil {
                Text(L.t("快照按时间从新到旧排列"))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 40)
        .background(.bar)
    }

    @ViewBuilder
    private var snapshotList: some View {
        if store.isLoadingSnapshots {
            ProgressView().controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.snapshots.isEmpty {
            Text(L.t("尚未保存快照"))
                .font(.caption)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(selection: $store.browserSnapshotID) {
                ForEach(store.snapshots) { snapshot in
                    SnapshotSidebarRow(snapshot: snapshot)
                        .tag(snapshot.id)
                        .contextMenu {
                            Button(L.t("导出快照…")) {
                                FileActions.export(snapshot: snapshot, store: store)
                            }
                            Divider()
                            Button(L.t("删除快照"), role: .destructive) {
                                snapshotToDelete = snapshot
                            }
                        }
                }
            }
            .listStyle(.sidebar)
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(L.t("还没有快照"), systemImage: "camera.badge.ellipsis")
        } description: {
            Text(L.t("保存一个快照后，可以在这里浏览历史记录。"))
        } actions: {
            Button(L.t("保存快照")) {
                Task { await store.saveSnapshot() }
            }
            .disabled(store.isScanning || store.isSavingSnapshot || store.isImportingSnapshots || !store.hasScanned || store.apps.isEmpty)
        }
    }

    /// 进入页面时不自动选中第一个快照，让高亮留在侧边栏。
    private var selectSnapshotState: some View {
        ContentUnavailableView {
            Label(L.t("选择一个快照"), systemImage: "camera")
        } description: {
            Text(L.t("从左侧列表选择一个快照，查看当时的应用清单。"))
        }
    }

    /// 只校验当前快照是否还存在，不自动选中第一个。
    private func normalizeSelection() {
        guard let id = store.browserSnapshotID else { return }
        if !store.snapshots.contains(where: { $0.id == id }) {
            store.browserSnapshotID = nil
            store.selectedAppID = nil
        }
    }
}

extension View {
    func confirmSnapshotDeletion<Snapshot>(
        _ selection: Binding<Snapshot?>,
        name: KeyPath<Snapshot, String>,
        delete: @escaping (Snapshot) -> Void
    ) -> some View {
        confirmationDialog(
            "删除这个快照？",
            isPresented: Binding(
                get: { selection.wrappedValue != nil },
                set: { if !$0 { selection.wrappedValue = nil } }
            ),
            titleVisibility: .visible,
            presenting: selection.wrappedValue
        ) { snapshot in
            Button(L.t("删除「%@」", snapshot[keyPath: name]), role: .destructive) {
                delete(snapshot)
            }
        } message: { _ in
            Text("此操作无法撤销。已导出的文件不会受到影响。")
        }
    }
}
