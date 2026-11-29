import SwiftUI

/// 「全部快照」页面：左侧快照列表，右侧当前快照的应用清单。
struct SnapshotsView: View {
    @EnvironmentObject private var store: CustocubStore

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            GeometryReader { geometry in
                HSplitView {
                    snapshotList
                        .frame(minWidth: 200, idealWidth: 240, maxWidth: 320, maxHeight: .infinity)

                    Group {
                        if let snapshot = store.selectedSnapshot {
                            SnapshotAppsView(snapshot: snapshot)
                        } else {
                            emptyState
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

            Text(L.t("快照按时间从新到旧排列"))
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .frame(height: 40)
        .background(.bar)
    }

    @ViewBuilder
    private var snapshotList: some View {
        if store.snapshots.isEmpty {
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
                                store.deleteSnapshot(id: snapshot.id)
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
            .disabled(store.isScanning || store.isSavingSnapshot || !store.hasScanned || store.apps.isEmpty)
        }
    }

    /// 保证左侧列表始终选中一个仍然存在的快照。
    private func normalizeSelection() {
        if let id = store.browserSnapshotID,
           store.snapshots.contains(where: { $0.id == id }) {
            return
        }
        store.browserSnapshotID = store.snapshots.first?.id
    }
}
