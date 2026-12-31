import Foundation
import Darwin

/// Called on a conversion worker. Reap only the child we launched before
/// unwinding its scratch directory. Keep acceptance of exit codes in callers.
enum ProcessRunner {
    static func run(_ child:Process, seconds:Double, timeout:String, finishOnCancel:Bool = false,
                    didStart:() -> Void = {}) throws {
        try Task.checkCancellation()
        let exit = DispatchSemaphore(value:0)
        child.terminationHandler = { _ in exit.signal() }
        try child.run()
        didStart()
        let deadline = DispatchTime.now() + seconds
        while exit.wait(timeout:.now()+0.08) == .timedOut {
            guard (!finishOnCancel && Task.isCancelled) || .now() >= deadline else { continue }
            if child.isRunning { child.terminate() }
            if exit.wait(timeout:.now()+2) == .timedOut, child.isRunning {
                kill(child.processIdentifier,SIGKILL)
                child.waitUntilExit()
            }
            try Task.checkCancellation()
            throw DeskError(timeout)
        }
        try Task.checkCancellation()
    }
}
