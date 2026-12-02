import AppKit
import SwiftUI

/// 工作区布局记忆。
///
/// 主窗口宽度和左侧边栏宽度是全局的，不随「应用」/「Homebrew」切换。
/// 右侧详情面板仍按应用和 Homebrew 分别记忆。
///
/// 只影响 Custocub 自己的窗口尺寸，不修改系统或其他应用的设置。
enum WorkspaceLayoutStore {
    static let sidebarMinWidth: CGFloat = 220
    static let sidebarMaxWidth: CGFloat = 300
    static let sidebarDefaultWidth: CGFloat = 240
    static let windowMinWidth: CGFloat = 1240
    static let windowMinHeight: CGFloat = 700

    // MARK: - 侧边栏宽度

    private static let sidebarKey = "workspace.sidebarWidth"

    static func sidebarWidth() -> CGFloat {
        migrateLegacyKeysIfNeeded()
        guard let value = UserDefaults.standard.object(forKey: sidebarKey) else {
            return sidebarDefaultWidth
        }
        return min(max(CGFloat(UserDefaults.standard.double(forKey: sidebarKey)), sidebarMinWidth), sidebarMaxWidth)
    }

    /// 保存侧边栏宽度。过窄（例如被折叠）的值会被忽略，避免下次启动只剩一条细边。
    static func setSidebarWidth(_ width: CGFloat) {
        guard width >= sidebarMinWidth - 1,
              width <= sidebarMaxWidth + 1 else { return }
        UserDefaults.standard.set(Double(width), forKey: sidebarKey)
    }

    // MARK: - 窗口宽度

    private static let windowKey = "workspace.windowWidth"

    static func windowWidth() -> CGFloat? {
        migrateLegacyKeysIfNeeded()
        guard UserDefaults.standard.object(forKey: windowKey) != nil else { return nil }
        return CGFloat(UserDefaults.standard.double(forKey: windowKey))
    }

    static func setWindowWidth(_ width: CGFloat) {
        guard width >= windowMinWidth - 1 else { return }
        UserDefaults.standard.set(Double(width), forKey: windowKey)
    }

    // MARK: - 旧版本迁移

    /// 旧版本按 apps/homebrew 分别保存。升级后只保留一份全局值，
    /// 优先沿用应用工作区的宽度，避免首次启动突然回到默认值。
    private static func migrateLegacyKeysIfNeeded() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: sidebarKey) == nil,
           let legacy = legacyValue("workspace.sidebarWidth.apps", defaults)
            ?? legacyValue("workspace.sidebarWidth.homebrew", defaults) {
            defaults.set(legacy, forKey: sidebarKey)
        }
        if defaults.object(forKey: windowKey) == nil,
           let legacy = legacyValue("workspace.windowWidth.apps", defaults)
            ?? legacyValue("workspace.windowWidth.homebrew", defaults) {
            defaults.set(legacy, forKey: windowKey)
        }
    }

    private static func legacyValue(_ key: String, _ defaults: UserDefaults) -> Double? {
        guard defaults.object(forKey: key) != nil else { return nil }
        let value = defaults.double(forKey: key)
        return value > 0 ? value : nil
    }
}

// MARK: - 侧边栏宽度同步

/// 把 `NavigationSplitView` 侧边栏的实际宽度与 `WorkspaceLayoutStore` 双向同步。
///
/// SwiftUI 没有提供侧边栏宽度的绑定，所以这里找到底层的 `NSSplitView`：
/// 用户拖动时读取宽度并保存，启动时把保存的宽度写回去。
struct SidebarWidthMemory: NSViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = ProbeView()
        view.onLayout = { [weak coordinator = context.coordinator, weak view] in
            guard let view else { return }
            coordinator?.viewDidLayout(view)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let view = nsView as? ProbeView {
            context.coordinator.viewDidLayout(view)
        }
    }

    /// 用来在窗口层级里定位自身位置的小视图。
    final class ProbeView: NSView {
        var onLayout: (() -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onLayout?()
        }

        override func layout() {
            super.layout()
            onLayout?()
        }
    }

    @MainActor
    final class Coordinator {
        private weak var probe: NSView?
        private weak var splitView: NSSplitView?
        private weak var sidebarContainer: NSView?
        private var observer: NSObjectProtocol?
        private var hasUserResized = false
        private var retries: [DispatchWorkItem] = []
        private var saveTask: Task<Void, Never>?
        /// 程序化设置宽度后会立刻收到 resize 通知，用这个值把它排除掉。
        private var lastAppliedWidth: CGFloat?
        /// 启动后的一小段时间内不保存宽度，
        /// 避免把 SwiftUI 自己恢复的宽度误写成记忆值。
        private var suppressSavesUntil = Date.distantPast
        /// 首次应用记忆宽度时即使侧边栏处于折叠状态也展开一次，
        /// 避免上次意外折叠后再也看不到侧边栏。
        private var isInitialApply = true

        func viewDidLayout(_ view: NSView) {
            probe = view
            bindIfNeeded()
        }

        private func bindIfNeeded() {
            guard splitView == nil, let probe else { return }
            guard let split = Self.enclosingSplitView(of: probe) else { return }

            splitView = split
            sidebarContainer = Self.directChild(of: probe, in: split)

            observer = NotificationCenter.default.addObserver(
                forName: NSSplitView.didResizeSubviewsNotification,
                object: split,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.splitDidResize()
                }
            }

            // 启动后的第一次布局和 SwiftUI 的恢复都发生在很短时间内，
            // 这期间只应用记忆值，不反写。
            suppressSavesUntil = Date().addingTimeInterval(1.6)
            scheduleApply()
        }

        private func splitDidResize() {
            guard Date() >= suppressSavesUntil else { return }
            guard let width = currentWidth() else { return }

            // 排除自己 setPosition 触发的那次通知。
            if let lastAppliedWidth, abs(width - lastAppliedWidth) < 1 { return }

            hasUserResized = true
            saveTask?.cancel()

            saveTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
                WorkspaceLayoutStore.setSidebarWidth(width)
            }
        }

        /// SwiftUI 会在窗口显示后恢复自己保存的分栏宽度，
        /// 因此在用户主动拖动之前，分几次把记忆宽度写回去。
        private func scheduleApply() {
            retries.forEach { $0.cancel() }
            retries = []

            for delay in [0.0, 0.15, 0.45, 0.9, 1.4] {
                let work = DispatchWorkItem { [weak self] in
                    guard let self, !self.hasUserResized else { return }
                    self.applySavedWidth()
                }
                retries.append(work)
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            }
        }

        private func applySavedWidth() {
            guard let splitView, let sidebarContainer else { return }

            // 启动时恢复一次宽度，即便上次是折叠状态也会展开；
            // 之后尊重用户当前的折叠选择。
            let collapsed = splitView.isSubviewCollapsed(sidebarContainer)
            if collapsed, !isInitialApply { return }

            let target = WorkspaceLayoutStore.sidebarWidth()
            let current = sidebarContainer.frame.width
            // 折叠状态下容器宽度可能仍是旧值，需要显式展开。
            guard collapsed || abs(current - target) >= 1 else {
                isInitialApply = false
                return
            }

            lastAppliedWidth = target
            splitView.setPosition(target, ofDividerAt: 0)
            isInitialApply = false
        }

        private func currentWidth() -> CGFloat? {
            guard let container = sidebarContainer else { return nil }
            let width = container.frame.width
            // 侧边栏被折叠或尚未布局时宽度会很小，不保存这种状态。
            guard width > 100 else { return nil }
            return width
        }

        private static func enclosingSplitView(of view: NSView) -> NSSplitView? {
            var current = view.superview
            while let candidate = current {
                if let split = candidate as? NSSplitView { return split }
                current = candidate.superview
            }
            return nil
        }

        /// 找到 `view` 在分栏视图中的直接子视图，也就是侧边栏容器。
        private static func directChild(of view: NSView, in split: NSSplitView) -> NSView? {
            var current: NSView? = view
            while let candidate = current {
                if candidate.superview === split { return candidate }
                current = candidate.superview
            }
            return nil
        }
    }
}

// MARK: - 窗口宽度同步

/// 全局记住主窗口宽度。
///
/// 用户拖动窗口时保存；切换「应用」/「Homebrew」不会再改变窗口宽度。
struct WindowWidthMemory: NSViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = WindowProbeView()
        view.onWindowChange = { [weak coordinator = context.coordinator, weak view] in
            coordinator?.attach(view?.window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if nsView.window !== context.coordinator.window {
            context.coordinator.attach(nsView.window)
        }
    }

    final class WindowProbeView: NSView {
        var onWindowChange: (() -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowChange?()
        }
    }

    @MainActor
    final class Coordinator {
        private(set) weak var window: NSWindow?
        private var observers: [NSObjectProtocol] = []
        private var hasUserResized = false
        private var lastAppliedWidth: CGFloat?
        private var saveTask: Task<Void, Never>?
        private var suppressSavesUntil = Date.distantPast

        func attach(_ window: NSWindow?) {
            guard let window, window !== self.window else { return }
            self.window = window
            hasUserResized = false
            suppressSavesUntil = Date().addingTimeInterval(1.2)

            window.minSize = NSSize(
                width: WorkspaceLayoutStore.windowMinWidth,
                height: WorkspaceLayoutStore.windowMinHeight
            )

            for observer in observers {
                NotificationCenter.default.removeObserver(observer)
            }
            // 程序化 setFrame 也会触发 didResize，所以用 lastAppliedWidth 区分；
            // 只有宽度确实变化到别的值时才保存，这样拖动、缩放按钮都能记住。
            observers = [
                NotificationCenter.default.addObserver(
                    forName: NSWindow.didResizeNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.scheduleSave()
                    }
                },
                NotificationCenter.default.addObserver(
                    forName: NSWindow.didEndLiveResizeNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.saveNow()
                    }
                }
            ]

            // SwiftUI 会在窗口显示后恢复自己保存的 frame。
            // 在用户主动调整之前，分几次把记忆宽度写回去，确保最终生效。
            for delay in [0.0, 0.15, 0.45, 0.9] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self, self.window === window, !self.hasUserResized else { return }
                    self.applyWindowWidth()
                }
            }
        }

        private func scheduleSave() {
            guard Date() >= suppressSavesUntil else { return }
            guard let window else { return }
            // 排除自己 setFrame 触发的那次通知。
            if let lastAppliedWidth, abs(window.frame.width - lastAppliedWidth) < 1 { return }

            hasUserResized = true
            saveTask?.cancel()

            let width = window.frame.width
            saveTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                WorkspaceLayoutStore.setWindowWidth(width)
            }
        }

        private func saveNow() {
            guard let window else { return }
            WorkspaceLayoutStore.setWindowWidth(window.frame.width)
        }

        private func applyWindowWidth() {
            guard let window else { return }

            let saved = WorkspaceLayoutStore.windowWidth()
            let visibleWidth = window.screen?.visibleFrame.width ?? 1920

            var target = saved ?? window.frame.width
            target = min(max(target, WorkspaceLayoutStore.windowMinWidth), visibleWidth)

            var frame = window.frame
            // 没有保存过窗口宽度时，只在窗口小于最小值时纠正，
            // 避免启动时强行改变用户当前的窗口尺寸。
            if saved == nil, frame.width >= WorkspaceLayoutStore.windowMinWidth {
                return
            }
            guard abs(frame.width - target) >= 1 else { return }

            frame.size.width = target
            if let visible = window.screen?.visibleFrame, frame.maxX > visible.maxX {
                frame.origin.x = max(visible.minX, visible.maxX - target)
            }
            lastAppliedWidth = target
            window.setFrame(frame, display: true)
        }
    }
}

// MARK: - 详情面板宽度

/// 「列表 + 详情」布局里详情面板的宽度。
///
/// 详情面板默认收起，展开后用户可以拖动分隔条调整宽度，
/// 关掉再打开、或者下次启动都会用回上次的宽度。
enum DetailPaneWidth {
    static let minWidth: CGFloat = 240
    static let idealWidth: CGFloat = 300
    static let maxWidth: CGFloat = 420

    private static let key = "workspace.detailPaneWidth"

    static func load() -> CGFloat {
        guard let value = UserDefaults.standard.object(forKey: key) as? Double else {
            return idealWidth
        }
        return clamp(CGFloat(value))
    }

    static func save(_ width: CGFloat) {
        UserDefaults.standard.set(Double(clamp(width)), forKey: key)
    }

    static func clamp(_ width: CGFloat) -> CGFloat {
        min(max(width, minWidth), maxWidth)
    }
}

/// Homebrew「列表 + 详情」布局的详情宽度。
///
/// 与应用的详情面板分开记忆，默认更窄一些；拖动分隔条后下次启动沿用。
enum BrewDetailPaneWidth {
    static let minWidth: CGFloat = 260
    static let idealWidth: CGFloat = 300
    static let maxWidth: CGFloat = 440

    private static let key = "workspace.brewDetailPaneWidth"

    static func load() -> CGFloat {
        guard let value = UserDefaults.standard.object(forKey: key) as? Double else {
            return idealWidth
        }
        return clamp(CGFloat(value))
    }

    static func save(_ width: CGFloat) {
        UserDefaults.standard.set(Double(clamp(width)), forKey: key)
    }

    static func clamp(_ width: CGFloat) -> CGFloat {
        min(max(width, minWidth), maxWidth)
    }
}
