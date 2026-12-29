import AppKit
import Foundation

// Optional, user-selected official Codex CLI. The CLI owns its own sign-in.
// No browser cookies, existing Codex state or API key is read by lightdive.
final class ChatGPTConnection:@unchecked Sendable {
    static let pathKey="online.codexExecutable"
    private let child=Process()
    private let lock=NSLock()
    private var cancelled=false
    private func interrupt() {
        lock.withLock {
            cancelled=true
            if child.isRunning {child.terminate()}
        }
    }
    static func executable()->URL? {
        let custom=UserDefaults.standard.string(forKey:pathKey) ?? ""
        let paths=[custom,"/Applications/Codex.app/Contents/Resources/codex","/usr/local/bin/codex","/opt/homebrew/bin/codex"]
        return paths.first(where:{!$0.isEmpty && FileManager.default.isExecutableFile(atPath:$0)}).map{URL(fileURLWithPath:$0)}
    }
    @MainActor static func choose() -> Bool {
        let dialog=NSOpenPanel()
        dialog.allowsMultipleSelection=false
        dialog.canChooseDirectories=false
        dialog.message=NSLocalizedString("选择已安装的官方 codex 可执行文件",comment:"")
        guard dialog.runModal() == .OK,let url=dialog.url,url.lastPathComponent=="codex",FileManager.default.isExecutableFile(atPath:url.path) else {return false}
        UserDefaults.standard.set(url.path,forKey:pathKey)
        return true
    }
    func start(login:Bool=false,model:String="",prompt:String="",image:Data?=nil) async throws->String {
        guard let executable=Self.executable() else {throw Problem("请在设置中选择已安装的 Codex CLI。")}
        return try await withTaskCancellationHandler(operation:{
            try await Task.detached(priority:.userInitiated) { [self] in
                let fm=FileManager.default
                let home=try fm.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true).appendingPathComponent("LightCue/ChatGPT",isDirectory:true)
                let dir=fm.temporaryDirectory.appendingPathComponent("lightdive-"+UUID().uuidString,isDirectory:true)
                for url in [home,dir] {try fm.createDirectory(at:url,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])}
                defer {try? fm.removeItem(at:dir)}
                let result=dir.appendingPathComponent("reply.txt")
                let input=dir.appendingPathComponent("task.txt")
                var args=["login"]
                if !login {
                    args=["exec","--ephemeral","--ignore-user-config","--skip-git-repo-check","--sandbox","read-only",
                          "--disable","shell_tool","--disable","unified_exec","--disable","plugins",
                          "-c","web_search=\"disabled\"","--model",model,"--output-last-message",result.path]
                    if let image {
                        let view=dir.appendingPathComponent("window.jpg")
                        try image.write(to:view)
                        args+=["--image",view.path]
                    }
                    args.append("-")
                }
                try Data(prompt.utf8).write(to:input)
                let stdin=try FileHandle(forReadingFrom:input)
                defer {try? stdin.close()}
                child.executableURL=executable;child.arguments=args;child.currentDirectoryURL=dir
                child.environment=["HOME":fm.homeDirectoryForCurrentUser.path,"CODEX_HOME":home.path,
                                   "PATH":executable.deletingLastPathComponent().path+":/usr/bin:/bin:/usr/local/bin:/opt/homebrew/bin",
                                   "TMPDIR":fm.temporaryDirectory.path,"LANG":"en_US.UTF-8"]
                child.standardInput=stdin;child.standardOutput=FileHandle.nullDevice;child.standardError=FileHandle.nullDevice
                try lock.withLock {
                    if cancelled {throw CancellationError()}
                    try child.run()
                }
                child.waitUntilExit()
                if lock.withLock({cancelled}) {throw CancellationError()}
                guard child.terminationStatus==0 else {throw Problem("ChatGPT 连接未完成，请核对 Codex CLI 版本、登录和模型权限。")}
                if login {return NSLocalizedString("登录完成",comment:"")}
                return try String(contentsOf:result,encoding:.utf8).trim
            }.value
        },onCancel:{self.interrupt()})
    }
    func plan(_ turn:ScreenTurn,profile:Profile) async throws -> [DesktopStep] {
        let start = """
        Use no tools and take no actions yourself. Produce one JSON plan for lightdive to execute.
        Return only {"steps":[{"action":"..."}]}, without markdown. For a text answer use {"steps":[{"action":"answer","text":"..."}]}.
        \(DesktopStep.rules)
        """
        let confirmations=turn.config.ask ? "\nUse confirm before sending, paying or deleting.":""
        let data:[String:Any]=["user":turn.request,"preferences":turn.config.preference,
                               "prior":turn.history.suffix(4).map{[$0.user,$0.assistant]},"results":Array(turn.trail.suffix(24)),"window":turn.scene]
        let text=String(decoding:try JSONSerialization.data(withJSONObject:data),as:UTF8.self)
        let raw=try await self.start(model:profile.model,prompt:start+confirmations+"\n"+text,image:turn.image)
        var d=StepDecoder()
        let steps=try d.feed(raw);try d.finish()
        return steps
    }
}
