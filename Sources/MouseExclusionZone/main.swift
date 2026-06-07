import AppKit

// Safety watchdog (off by default): a misbehaving event tap can wedge the whole
// HID pipeline and lock the user out of mouse and keyboard. Set
// MEZ_WATCHDOG_SECONDS to a positive value (e.g. while developing) to have the
// process hard-kill itself after that many seconds so any freeze self-recovers.
// Runs on its own thread (not the main run loop, which may be what's blocked)
// and uses SIGKILL so it fires even if the process is wedged.
let watchdogSeconds = (ProcessInfo.processInfo.environment["MEZ_WATCHDOG_SECONDS"]
    .flatMap { Double($0) }) ?? 0
if watchdogSeconds > 0 {
    let watchdog = Thread {
        Thread.sleep(forTimeInterval: watchdogSeconds)
        MEZLog.log("watchdog: %.0fs elapsed, killing process", watchdogSeconds)
        kill(getpid(), SIGKILL)
    }
    watchdog.start()
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
// Menu-bar agent: no Dock icon, no main window.
app.setActivationPolicy(.accessory)
app.run()
