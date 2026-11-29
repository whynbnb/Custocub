import Darwin
import Foundation

/// 应用退出时需要一起结束的子进程。
///
/// macOS 不会因为父进程退出而自动结束子进程：直接退出应用时，
/// 正在运行的 `brew upgrade`、`git`、`pkgutil` 等命令会继续留在后台。
/// 所有通过 `Process` 启动的命令都登记到这里，退出时统一结束。
enum ChildProcessRegistry {
    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var processes: [ObjectIdentifier: Process] = [:]
    }

    private static let state = State()

    static func register(_ process: Process) {
        state.lock.lock()
        state.processes[ObjectIdentifier(process)] = process
        state.lock.unlock()
    }

    static func unregister(_ process: Process) {
        state.lock.lock()
        state.processes.removeValue(forKey: ObjectIdentifier(process))
        state.lock.unlock()
    }

    /// 结束全部登记的子进程及其派生的子进程。
    ///
    /// 先发 SIGINT，让 Homebrew 有机会清理临时文件和锁；超时后再升级为
    /// SIGTERM / SIGKILL，确保退出后不再有后台活动。
    static func terminateAll() {
        state.lock.lock()
        let processes = Array(state.processes.values)
        state.processes.removeAll()
        state.lock.unlock()

        var targets: [pid_t] = []
        for process in processes where process.isRunning {
            let pid = process.processIdentifier
            guard pid > 0 else { continue }
            targets.append(pid)
            targets.append(contentsOf: descendants(of: pid))
        }

        var seen = Set<pid_t>()
        let pids = targets.filter { $0 > 0 && seen.insert($0).inserted }
        guard !pids.isEmpty else { return }

        for pid in pids {
            kill(pid, SIGINT)
        }
        if waitUntilGone(pids, timeout: 1.0) { return }

        for pid in pids where isAlive(pid) {
            kill(pid, SIGTERM)
        }
        if waitUntilGone(pids, timeout: 0.6) { return }

        for pid in pids where isAlive(pid) {
            kill(pid, SIGKILL)
        }
    }

    /// 递归收集某个进程派生的全部子进程。
    private static func descendants(of pid: pid_t) -> [pid_t] {
        var result: [pid_t] = []
        var queue: [pid_t] = [pid]

        while let current = queue.popLast() {
            var buffer = [pid_t](repeating: 0, count: 256)
            let bytes = proc_listchildpids(
                current,
                &buffer,
                Int32(buffer.count * MemoryLayout<pid_t>.size)
            )
            guard bytes > 0 else { continue }

            let count = Int(bytes) / MemoryLayout<pid_t>.size
            for index in 0..<count where buffer[index] > 0 {
                result.append(buffer[index])
                queue.append(buffer[index])
            }
        }

        return result
    }

    private static func isAlive(_ pid: pid_t) -> Bool {
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    /// 等待进程退出。返回 true 表示全部结束。
    private static func waitUntilGone(_ pids: [pid_t], timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !pids.contains(where: isAlive) { return true }
            usleep(50_000)
        }
        return !pids.contains(where: isAlive)
    }
}
