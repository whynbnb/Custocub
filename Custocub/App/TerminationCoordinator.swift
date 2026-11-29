import Foundation

/// 退出应用时等待关键写入完成的协调器。
///
/// 快照保存可能正在写文件或构建图标缓存；直接终止进程会让这次保存丢失。
/// 虽然后台写入都使用原子写入，不会破坏已有数据，但这里仍给正在进行的
/// 保存留出短暂时间，尽量让用户刚触发的操作完成。
@MainActor
final class TerminationCoordinator {
    static let shared = TerminationCoordinator()

    private var activeSaves = 0

    var isSaving: Bool { activeSaves > 0 }

    func beginSave() {
        activeSaves += 1
    }

    func endSave() {
        activeSaves = max(0, activeSaves - 1)
    }
}
