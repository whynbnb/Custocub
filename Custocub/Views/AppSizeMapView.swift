import SwiftUI

struct AppSizeMapView: View {
    @EnvironmentObject private var store: CustocubStore
    @State private var showsList = false
    @State private var search = ""

    private var orderedApps: [AppRecord] {
        store.apps.sorted { first, second in
            let firstSize = first.sizeSortValue
            let secondSize = second.sizeSortValue
            return firstSize == secondSize ? first.path < second.path : firstSize > secondSize
        }
    }

    var body: some View {
        let apps = orderedApps
        VStack(alignment: .leading, spacing: 12) {
            header(apps: apps)
            if apps.isEmpty {
                if store.isScanning {
                    ProgressView("正在扫描应用…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView(
                        store.hasScanned ? L.t("没有发现应用") : L.t("尚未扫描"),
                        systemImage: "square.dashed",
                        description: store.hasScanned ? nil : Text("尚未扫描。点击工具栏的「扫描应用」开始。")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if showsList {
                appList(apps)
            } else {
                let measurableApps = apps.prefix { $0.sizeSortValue > 0 }
                if measurableApps.isEmpty {
                    if store.isEnriching {
                        ProgressView("正在测量应用体积…")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ContentUnavailableView {
                            Label("没有可绘制的应用体积", systemImage: "rectangle.3.group.fill")
                        } description: {
                            Text("体积为零、未知或不适用的应用可在列表中查看。")
                        } actions: {
                            Button("查看应用列表") { showsList = true }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    AppSizeTreemap(apps: measurableApps, selectedID: $store.selectedAppID)
                }
            }
        }
        .padding(18)
        .navigationTitle(L.t("体积地图"))
    }

    private func header(apps: [AppRecord]) -> some View {
        let measuredCount = apps.count { $0.inventorySizeInBytes != nil }
        let measurableCount = measuredCount + apps.count(where: \.needsSizeMeasurement)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Text("应用体积地图")
                    .font(.title2.weight(.semibold))
                Spacer(minLength: 0)
                Picker("显示方式", selection: $showsList) {
                    Text("体积地图").tag(false)
                    Text("应用列表").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(apps.isEmpty)
            }
            Text("矩形面积按应用的实际占用分配，颜色表示安装来源。体积为零、未知或不适用的应用可在列表中查看。")
                .font(.callout)
                .foregroundStyle(.secondary)

            if store.hasScanned {
                HStack(spacing: 8) {
                    Text(L.t("已测量 %d / %d 个应用", measuredCount, measurableCount))
                    Text("·").accessibilityHidden(true)
                    Text(L.t("总占用：%@", AppRecord.totalSizeText(for: apps)))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

                if !store.unreadableScanPaths.isEmpty {
                    Label(L.t("扫描不完整：%d 个位置无法读取。", store.unreadableScanPaths.count), systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help(store.unreadableScanPaths.joined(separator: "\n"))
                }
            }
        }
    }

    private func appList(_ apps: [AppRecord]) -> some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let visibleApps = query.isEmpty ? apps : apps.filter {
            store.displayName(for: $0).localizedCaseInsensitiveContains(query)
                || $0.path.localizedCaseInsensitiveContains(query)
        }
        return VStack(alignment: .leading, spacing: 8) {
            TextField("搜索应用", text: $search)
                .textFieldStyle(.roundedBorder)
            Table(visibleApps, selection: $store.selectedAppID) {
                TableColumn("应用") { app in
                    Text(store.displayName(for: app))
                        .lineLimit(1)
                        .help(app.path)
                }
                TableColumn("来源") { app in
                    SourceBadge(app: app, compact: true)
                }
                .width(min: 80, ideal: 110, max: 140)
                TableColumn("大小") { app in
                    Text(app.displaySize)
                        .monospacedDigit()
                        .foregroundStyle(app.inventorySizeInBytes == nil ? .secondary : .primary)
                }
                .width(min: 80, ideal: 110, max: 140)
            }
            .animation(nil, value: visibleApps)
            .overlay {
                if visibleApps.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
    }
}

private struct AppSizeTreemap: View {
    @EnvironmentObject private var store: CustocubStore
    @Environment(\.displayScale) private var displayScale
    @Binding var selectedID: String?
    @State private var hoveredID: String?

    private struct SourceGroup: Identifiable {
        let id: AppSource
        let apps: [AppRecord]
        let weights: [Double]
        let total: Double

        init(source: AppSource, apps: [AppRecord]) {
            id = source
            self.apps = apps
            weights = apps.compactMap { $0.inventorySizeInBytes.map(Double.init) }
            total = weights.reduce(0, +)
        }
    }

    private let groups: [SourceGroup]

    init(apps: ArraySlice<AppRecord>, selectedID: Binding<String?>) {
        _selectedID = selectedID
        groups = Dictionary(grouping: apps, by: \.source)
            .map { SourceGroup(source: $0.key, apps: $0.value) }
            .sorted { $0.total == $1.total ? $0.id.rawValue < $1.id.rawValue : $0.total > $1.total }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geometry in
                diagram(in: CGRect(origin: .zero, size: geometry.size))
            }
            .background(.quaternary.opacity(0.4))
            .clipped()

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), alignment: .leading)], alignment: .leading, spacing: 5) {
                ForEach(groups) { group in
                    Label {
                        Text(group.id.shortTitle)
                    } icon: {
                        Circle()
                            .fill(group.id.color)
                            .frame(width: 8, height: 8)
                    }
                    .font(.caption)
                    .help(group.id.title)
                }
            }

            let activeID = hoveredID ?? selectedID
            if let app = store.apps.first(where: { $0.id == activeID }) {
                HStack(spacing: 8) {
                    Text(store.displayName(for: app))
                        .fontWeight(.semibold)
                        .lineLimit(1)
                        .help(app.path)
                    Text(app.displaySize).monospacedDigit()
                    SourceBadge(app: app, compact: true)
                }
                .font(.callout)
                .frame(height: 24)
            } else {
                Text("将指针移到矩形上查看体积，点击即可选中应用。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(height: 24)
            }
        }
    }

    private func diagram(in bounds: CGRect) -> some View {
        let groupRects = TreemapLayout.rectangles(for: groups.map(\.total), in: bounds)
        let tiles = zip(groups, groupRects).flatMap { group, rect in
            zip(group.apps, TreemapLayout.rectangles(for: group.weights, in: rect)).map { (app: $0, rect: $1) }
        }
        let lineWidth = 1 / displayScale
        let separator = Color(nsColor: .windowBackgroundColor)
        return Canvas { context, _ in
            for (app, rect) in tiles {
                let shape = Rectangle().path(in: rect)
                context.fill(shape, with: .color(app.source.color.opacity(0.28)))
                if min(rect.width, rect.height) >= 3 {
                    context.stroke(shape, with: .color(separator.opacity(0.65)), lineWidth: lineWidth)
                }
            }
            for rect in groupRects {
                context.stroke(Rectangle().path(in: rect), with: .color(separator), lineWidth: 2)
            }

            for (app, rect) in tiles where app.id == selectedID || app.id == hoveredID {
                let color: Color = app.id == selectedID ? .accentColor : .primary
                context.stroke(Rectangle().path(in: rect), with: .color(color), lineWidth: 2)
            }
        }
        .overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ForEach(tiles.filter { $0.rect.width >= 56 && $0.rect.height >= 24 }, id: \.app.id) { tile in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.displayName(for: tile.app))
                            .font(.callout.weight(.semibold))
                        if tile.rect.height >= 46 && tile.rect.width >= 78 {
                            Text(tile.app.displaySize)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                    .padding(.horizontal, 7)
                    .frame(width: tile.rect.width, height: tile.rect.height, alignment: .leading)
                    .position(x: tile.rect.midX, y: tile.rect.midY)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            let newID: String? = switch phase {
            case .active(let point): tiles.first { $0.rect.contains(point) }?.app.id
            case .ended: nil
            }
            if hoveredID != newID { hoveredID = newID }
        }
        .onTapGesture { point in
            selectedID = tiles.first { $0.rect.contains(point) }?.app.id
        }
        .accessibilityLabel(Text("应用体积地图"))
        .accessibilityHint(Text("切换到应用列表可查看和选择所有应用。"))
    }
}
