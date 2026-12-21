import AppKit
import Foundation
import GammaSkydiveCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let config: Config
    private let configPath: String?
    private let mode: String
    private let fullAccess: Bool
    private var controller: ShellController?
    private var signalSources: [DispatchSourceSignal] = []

    init(config: Config, configPath: String?, mode: String, fullAccess: Bool) {
        self.config = config
        self.configPath = configPath
        self.mode = mode
        self.fullAccess = fullAccess
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let controller = ShellController(config: config, configPath: configPath,
                                         mode: mode, fullAccess: fullAccess)
        self.controller = controller
        controller.start()
        installSignalHandlers()
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func installSignalHandlers() {
        for sig in [SIGINT, SIGTERM] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in
                self?.controller?.shutdown()
                exit(0)
            }
            source.resume()
            signalSources.append(source)
        }
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
var configPath: String?
var modeOverride: String?
var fullAccess = false
var index = 0
while index < arguments.count {
    let arg = arguments[index]
    if arg == "--config", index + 1 < arguments.count {
        configPath = arguments[index + 1]
        index += 2
    } else if arg == "--mode", index + 1 < arguments.count {
        modeOverride = arguments[index + 1]
        index += 2
    } else if arg.hasPrefix("--config=") {
        configPath = String(arg.dropFirst("--config=".count))
        index += 1
    } else if arg.hasPrefix("--mode=") {
        modeOverride = String(arg.dropFirst("--mode=".count))
        index += 1
    } else if arg == "--full-access" {
        fullAccess = true
        index += 1
    } else if arg == "--help" || arg == "-h" {
        print("""
        gamma-skydive-shell [--config PATH] [--mode dry_run|drive] [--full-access]

          悬浮输入面板；执行时向下展开进度面板。
          ⌥Space 呼出/收起  ⌥. 暂停/恢复  Esc 暂停（满 1 秒后再按恢复）  Esc×2 急停
          拖动左侧握把或面板空白处可移动位置；右键面板可重置位置或退出。
          --full-access 全权模式：所有需要确认的动作自动允许，不弹确认卡片（拒绝类规则仍生效）。
        """)
        exit(0)
    } else {
        FileHandle.standardError.write(Data("error: unknown argument \(arg)\n".utf8))
        exit(2)
    }
}

let config: Config
do {
    config = try Config.load(path: configPath)
    try config.validate()
} catch {
    FileHandle.standardError.write(Data("error: config error: \(error)\n".utf8))
    exit(1)
}
let mode = modeOverride ?? config.input.mode
guard mode == "dry_run" || mode == "drive" else {
    FileHandle.standardError.write(Data("error: unknown mode: \(mode)\n".utf8))
    exit(2)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.mainMenu = makeMainMenu()
let delegate = AppDelegate(config: config, configPath: configPath, mode: mode, fullAccess: fullAccess)
app.delegate = delegate
app.run()

func makeMainMenu() -> NSMenu {
    let main = NSMenu()

    let appItem = NSMenuItem()
    main.addItem(appItem)
    let appMenu = NSMenu()
    appMenu.addItem(withTitle: "退出 Gamma Skydive",
                    action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    appItem.submenu = appMenu

    let editItem = NSMenuItem()
    main.addItem(editItem)
    let editMenu = NSMenu(title: "编辑")
    editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
    editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
    editMenu.addItem(.separator())
    editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    editItem.submenu = editMenu

    return main
}
