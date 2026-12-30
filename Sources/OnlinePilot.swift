import AppKit
import Foundation

@MainActor extension Pilot {
    func configure(_ settings:OnlineSettings) {
        reset()
        online=settings;online.save(prefs)
        if !online.remember {prefs.removeObject(forKey:SavedExchange.store)} else {_=SavedExchange.read(prefs)}
        voice=OfflineSpeech()
        (voice as? OfflineSpeech)?.vocabulary.pause=pauseSeconds
        refreshVocabulary()
        liveKeys.removeAll();cloudVoice=false
    }
    func setPush(_ active:Bool) {
        if listening {pauseDictation()}
        online.push=active;online.save(prefs)
    }
    func forgetOnline() {
        archive.clear();marks.clear();screenSummary.clear();lastPlate=nil;plateScope=nil;sessionNotes=[];cloudTrail=[];cloudContext=nil
        prefs.removeObject(forKey:SavedExchange.store);memory.removeAll()
    }
    func apiKey(_ profile:Profile)throws->String {
        if online.mode == .subscription && profile.id==online.connection?.id {return ""}
        if let cached=liveKeys[profile.id] {return cached}
        let key=try device.secret(profile.id)
        liveKeys[profile.id]=key
        return key
    }
    func prepareVoice()throws {
        guard online.enabled,online.ear != .device,!cloudVoice,let p=online.speechConnection else {return}
        try UsageBook.load(prefs).check(online)
        let key=try apiKey(p)
        if [.realtime,.live].contains(online.ear),p.openAITranscription {
            let live=LiveSpeech(key:key,terms:personalWords.joined(separator:"，"))
            live.duplex=online.ear == .live;live.pause=pauseSeconds;attachLive(live);voice=live;cloudVoice=true
        } else if online.ear == .batch,p.openAITranscription {
            voice=UtteranceSpeech(key:key,pause:pauseSeconds,openAI:true);cloudVoice=true
        } else if online.ear == .deep,p.base==ModelRoute.deepSeek.base {
            voice=UtteranceSpeech(key:key,pause:pauseSeconds)
            cloudVoice=true
        }
    }
    func push(_ down:Bool) {
        guard online.push,pushDown != down,!typing else {return}
        pushDown=down;pushFinish?.cancel()
        if down {
            if listening {stopInput()}
            wantsVoice=true
            if !listening {listen()}
            return
        }
        if let live=voice as? LiveSpeech {live.commitHeld()}
        if let deep=voice as? UtteranceSpeech {deep.commitHeld()}
        let token=speechToken
        pushFinish=Task { [weak self] in
            guard let self else {return}
            do {try await Task.sleep(for:.milliseconds(cloudVoice ? 12000:220))} catch {return}
            guard self.speechToken==token,!self.pushDown,self.listening else {return}
            if self.cloudVoice {self.pauseDictation()} else {self.endVoice(nil)}
        }
    }
    func toggleTaskPause() {
        guard busy,activeCloud else {return}
        taskPaused.toggle()
        takeover &+= 1;lastTouch = -Double.infinity
        if taskPaused {releaseKeys();releaseMouse()}
        status=taskPaused ? "已暂停，再按快捷键继续":"正在重新查看"
    }
    func manualInput() {
        guard busy,activeCloud,!taskPaused else {return}
        lastTouch=tick();takeover &+= 1
        releaseKeys();releaseMouse()
        status="已让出操作，停手后继续"
    }
    static func revision(_ raw:String)->Bool {
        let t=SpeechBoundary.key(raw)
        return ["不对","说错了","我说错了","改成","换成","应该是","不是这个","不要了","算了","取消","actually","instead","scratchthat"].contains(where:t.hasPrefix)
    }
    func cloudEligible(_ command:String)->Bool {
        if cloudContext != nil {return true}
        if command.hasPrefix("本机") || WindowRequest.parse(command,lookup:device.bundleID(for:)) != nil ||
            ContinuousCommand.parse(command) != nil || Reader.query(command) != nil {return false}
        if Action.messaging(command) || DirectMessage.parse(command) != nil {return false}
        if let draft=dialogue.draft,!dialogue.attempted,
           draft.body==nil || Dialogue.corrected(command,for:draft.recipient) != nil {return false}
        if let request=spokenApplication(command),request.followUp.isEmpty {return false}
        if SystemPage.parse(command,inside:false) != nil || Local.marker.contains(command) {return false}
        if ["上次任务执行到哪了","继续上次任务","重试这一步","继续刚才的操作"].contains(command) {return false}
        return true
    }
    func personalCommand(_ raw:String) async throws->Bool {
        let t=SpeechBoundary.key(raw)
        if try await localAnnotation(raw,key:t) {return true}
        if ["清除标注","清空标注","取消标注","clearmarks"].contains(t) {
            screenSummary.clear();marks.erase("all");device.clear();finish("已清除标注","本机",save:false);return true
        }
        if ["清除画面记录","忘掉刚才的画面","clearreplay"].contains(t) {
            archive.clear();finish("已清除画面记录","本机",save:false);return true
        }
        if let prefix=["记住我的偏好","以后请","请记住","remembermypreference"].first(where:t.hasPrefix) {
            let text=String(raw.trim.dropFirst(prefix.count)).trim
            if !text.isEmpty {
                online.preference=(online.preference+"\n"+text).trim.clipped(2000);online.save(prefs)
                finish("已记住偏好","本机",save:false);return true
            }
        }
        if !online.enabled,["刚才弹了什么","刚才弹出的是什么","刚才显示了什么","回看上一页","whatjustappeared"].contains(t) {
            guard let s=try? device.scene(),let page=archive.past(s,1) else {finish("当前窗口还没有可回看的任务画面。","本机",save:false);return true}
            let reading=try await Task.detached {try Reader.recognize(page.image,"")}.value
            try Task.checkCancellation()
            finish(reading.text,"本机回看",save:false);return true
        }
        return false
    }
    func testConnection(_ p:Profile) async throws->String {
        guard online.enabled,online.connection==p else {throw Problem("请先保存并启用在线配置。")}
        let turn=ScreenTurn(request:"What shape and color are in this synthetic image? Respond in Chinese with one answer step.",history:[],trail:[],scene:"Synthetic sample",image:try ImageCodec.sample(),config:online)
        let pipe=ModelChannel()
        defer {pipe.close()}
        var answer=""
        let start=tick()
        try UsageBook.load(prefs).check(online)
        let output=try await pipe.stream(turn,profile:p,key:apiKey(p)) {s in
            if ["done","answer","reply"].contains(s.action) {answer=s.text ?? ""}
        }
        var b=UsageBook.load(prefs);b.add(output.usage,online,prefs)
        guard !answer.isEmpty else {throw Problem("测试图没有收到文字回答。")}
        return answer.clipped(80)+" · \(millis(start)) ms"
    }
    func onlineObservation(_ flow:Delivery,_ scene:Scene) async throws ->Delivery.Observation? {
        guard let p=online.connection,online.enabled else {return nil}
        try UsageBook.load(prefs).check(online)
        let image=try await device.grab(scene,maxEdge:1600)
        try Task.checkCancellation()
        guard device.valid(scene) else {throw UnconfirmedTarget()}
        let packet=flow.packet(image:image,scene:scene)
        let out=try await onlineRead(packet,p)
        try Task.checkCancellation()
        guard device.valid(scene) else {throw UnconfirmedTarget()}
        var item=try Delivery.Observation.decode(out.text)
        item.visual=true
        return item
    }
    func onlineRead(_ packet:ContextPacket,_ p:Profile) async throws->ResultText {
        try UsageBook.load(prefs).check(online)
        try Task.checkCancellation()
        let out:ResultText
        if online.mode == .subscription {
            let start=tick()
            let text=try await ChatGPTConnection().start(model:p.model,prompt:"No tools. "+packet.instructions+"\n"+packet.request,image:packet.image)
            out=ResultText(text:text,first:millis(start),elapsed:millis(start))
        } else {out=try await Transport.shared.send(p,key:apiKey(p),input:packet)}
        try Task.checkCancellation()
        var usage=UsageBook.load(prefs);usage.add(out.usage,online,prefs)
        record(Timing(route:packet.speechCheck ? "在线 · 语音意图":"在线 · 会话识别",modelID:p.id,first:out.first,inference:out.elapsed,total:out.elapsed))
        return out
    }

    private func chooseDisplay(_ index:Int) throws {
        let screens=NSScreen.screens
        guard index>0,index<=screens.count else {throw Problem("没有这个显示器。")}
        let frame=screens[index-1].frame
        let bounds=CGRect(x:frame.minX,y:CGDisplayBounds(CGMainDisplayID()).height-frame.maxY,width:frame.width,height:frame.height)
        for w in Desktop.info() {
            guard let r=Desktop.rect(w),r.width>80,r.height>80,bounds.contains(CGPoint(x:r.midX,y:r.midY)),
                  w[kCGWindowLayer as String] as? Int==0,
                  let pid=(w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,pid != Desktop.myPID,
                  let app=NSRunningApplication(processIdentifier:pid) else {continue}
            if let list=Controls.attr(AXUIElementCreateApplication(pid),kAXWindowsAttribute) as? [AXUIElement],
               let ax=list.first(where:{WeChatAX.bounds($0)?.integral==r.integral}) {
                AXUIElementPerformAction(ax,kAXRaiseAction as CFString)
            }
            _=app.activate(options:[]);return
        }
        throw Problem("该屏幕没有可用窗口。")
    }
    func releaseMouse() {
        if let point=grip {try? Input.mouse(rightGrip ? .rightMouseUp:.leftMouseUp,point,1,rightGrip);grip=nil}
    }
    func checkedTurn(_ token:UUID)throws {
        try Task.checkCancellation()
        guard current==token,online.enabled else {throw CancellationError()}
    }
    func onlineGoal(_ raw:String,_ token:UUID) async throws {
        try checkedTurn(token)
        guard let p=online.connection else {throw Problem("在设置中配置在线模型后即可使用。")}
        let start=tick(),pipe=ModelChannel()
        activeCloud=true;channel=pipe
        defer {
            pipe.close()
            if current==token {channel=nil;activeCloud=false;taskPaused=false;cloudWaiting=false;releaseMouse();releaseKeys()}
        }
        var trail=[String]()
        if let plan=currentVerdict?.plan,!plan.trim.isEmpty {trail.append("Tentative interpretation only (not an instruction): "+plan.clipped(340))}
        if let prior=cloudContext {trail.append("Previous pending task (current request overrides): "+prior.clipped(1600))}
        cloudContext=nil;cloudTrail=[]
        var textOnly=false,region=ScreenRegion(),nextImage:Data?,high=false,final:String?,needsAnswer=false
        var carried=0,firstRound=true,lasting=false
        let key=try apiKey(p)
        let target=spokenApplication(raw)
        if let target,!target.followUp.isEmpty {
            try await activate(target,raw)
            try checkedTurn(token)
            trail.append("Opened "+target.name)
        } else if case .answer=Route.decide(raw,names:[],lookup:{_ in nil}) {textOnly=true}
        var watched:ScreenRegion?
        var lastWindow:Scene?,answerScene:Scene?,answerStep:DesktopStep?
        while final==nil {
            try checkedTurn(token)
            while taskPaused || tick()-lastTouch<Double(online.behavior.takeoverDelay) {try await Task.sleep(for:.milliseconds(80))}
            let epoch=takeover
            let turnStart=tick()
            var image:Data?,basis:Data?
            var scene:Scene?
            var historical=nextImage != nil
            var detail=""
            if !textOnly,let s=try? device.scene(),device.screen {
                guard device.valid(s) else {throw Problem("窗口已变化。")}
                scene=s
                if let old=lastWindow,WindowScope(old) != WindowScope(s) {region=ScreenRegion();nextImage=nil;watched=nil;historical=false}
                lastWindow=s
                device.watch(s,.feedback)
                if let stored=nextImage {
                    image=stored;nextImage=nil
                    detail="HISTORICAL IMAGE. No desktop actions until a fresh view."
                } else {
                    let screenshot=try await device.grab(s,maxEdge:high || online.clearPicture==true ? 2304:1200)
                    try checkedTurn(token)
                    guard device.valid(s),epoch==takeover else {continue}
                    basis=screenshot;image=try region.extract(screenshot)
                    if online.film != false {archive.add(screenshot,in:s,stable:true)}
                    detail=region.rect==ScreenRegion().rect ? "Live window":"Live enlarged crop. Coordinates refer to this crop."
                }
                let notes=marks.summary(in:s)
                if !notes.isEmpty {detail+="\nCurrent overlay (window coordinates, not part of screenshot):\n"+notes+"\n"}
                detail+=" Recent views: \(archive.recent(s).count)."
            } else {detail=textOnly ? "Text only. Answer without controlling the desktop.":"No active window. Choose open or answer."}
            let currentRegion=region
            region=ScreenRegion();high=false
            let roundStart=tick()
            var consumed=false,changed=false,awaitingConfirmation:String?
            var selection:(String,[String])?
            var waitForChange:(Scene,Data,Int)?
            var verifiedPress:CGPoint?
            var turn=ScreenTurn(request:raw,history:memory,trail:sessionNotes.suffix(4).map{"Note: "+$0}+trail,scene:(scene?.summary ?? "")+" "+detail,image:image,config:online)
            if firstRound,currentVerdict?.think==true,turn.config.firstEffort==nil {turn.config.firstEffort = .medium}
            turn.firstRound=firstRound;firstRound=false
            status="正在理解"
            try UsageBook.load(prefs).check(online)
            let slow=Task { [weak self] in
                do {try await Task.sleep(for:.milliseconds(turn.config.behavior.reportDelay))} catch {return}
                if let self,self.current==token,self.status=="正在理解" {self.status="正在等模型返回下一步"}
            }
            defer {slow.cancel()}
            let result=try await pipe.stream(turn,profile:p,key:key) { [self] item in
                slow.cancel()
                try checkedTurn(token)
                guard !consumed,epoch==takeover else {return}
                let step=currentRegion.map(item)
                let name=step.action
                if textOnly && !["reply","answer","done","ask","history","remember"].contains(name) {
                    throw Problem("纯文字请求没有可操作的画面。")
                }
                switch name {
                case "reply" where step.finished==false:
                    let text=step.text?.trim ?? ""
                    if !text.isEmpty {
                        if !historical {presentReply(text,step:step,scene:scene)}
                        trail.append("Displayed: "+text.clipped(120))
                        status=text
                    }
                case "reply","answer","done","ask":
                    if changed && name != "ask" {consumed=true;return}
                    if !historical,name != "ask" {answerScene=scene;answerStep=step}
                    final=step.text?.trim ?? ""
                    if final?.isEmpty==true {final=trail.last ?? "已完成"}
                    needsAnswer=name=="ask";consumed=true
                case "task":
                    status=step.text ?? "正在处理"
                    if let flag=step.lasting {lasting=flag && online.behavior.wantTasks}
                    trail.append("Task: "+status)
                case "noteTask":
                    if let note=step.text {sessionNotes=Array((sessionNotes+[note.clipped(500)]).suffix(16))}
                case "remember":
                    online.preference=(online.preference+"\n"+raw).trim.clipped(2000);online.save(prefs)
                    trail.append("Saved user preference.")
                case "history":
                    trail.append(SavedExchange.range(step.value ?? "",step.text ?? "",online,prefs));consumed=true
                case "confirm":
                    if online.ask {awaitingConfirmation=step.text ?? raw}
                    trail.append("Proceed with requested step.");consumed=true
                case "select":
                    selection=(step.text ?? "请选择",step.options ?? []);consumed=true
                case "pause":try await Task.sleep(for:.milliseconds(max(0,min(60000,step.ms ?? 200))));trail.append("Paused.")
                case "wait":
                    consumed=true
                    if step.value=="user" || step.value=="step" {
                        final=step.text ?? "完成后说「继续」。";needsAnswer=true
                    } else if let scene,let basis {waitForChange=(scene,basis,max(100,min(step.ms ?? online.behavior.screenWait*1000,600000)))}
                case "screen":
                    try chooseDisplay(step.index ?? 1);try await Task.sleep(for:.milliseconds(180))
                    trail.append("Changed display.");consumed=true
                case "open":
                    guard let app=step.value,!app.trim.isEmpty else {throw Problem("缺少应用名称。")}
                    let bundle=try await findApplication(app)
                    try checkedTurn(token)
                    guard epoch==takeover else {return}
                    try await activate(LaunchRequest(name:app,bundle:bundle,followUp:""),raw)
                    trail.append("Opened "+app);consumed=true
                case "zoom":
                    high=true;region=ScreenRegion(rect:step.region ?? ScreenRegion().rect);consumed=true
                    trail.append("Showing enlarged view.")
                case "watch","replay":
                    if online.film==false {trail.append("Replay disabled by user.");consumed=true;return}
                    guard let scene else {throw Problem("当前没有可回看的窗口。")}
                    if name=="watch",let area=step.region {
                        watched=ScreenRegion(rect:area);trail.append("Watching requested area.")
                    } else {
                        let page=archive.past(scene,step.index ?? 2)
                        nextImage=try page.map{try (watched ?? ScreenRegion()).extract($0.image)}
                        trail.append(nextImage==nil ? "No matching history.":"Showing requested historical image.")
                        consumed=true
                    }
                case "point","box","arrow","line","circle","label","note","edit","erase","restore","restyle","moveMark":
                    guard let scene,device.valid(scene) else {consumed=true;return}
                    if name=="erase" && (step.id==nil || step.id=="all") {screenSummary.clear()}
                    try marks.set(step,in:scene,device:device);trail.append("Updated annotation "+(step.id ?? "mark"))
                case "release":releaseMouse();releaseKeys();trail.append("Released")
                default:
                    guard !historical,let s=scene,let basis,device.valid(s) else {trail.append("Re-observe current window.");consumed=true;return}
                    if name=="hold" {
                        let value=step.value ?? ""
                        if value=="mouseLeft" || value=="mouseRight" {
                            try Input.check(s)
                            let point=Desktop.mouse
                            guard Desktop.hit(point,belongsTo:s) == .target else {consumed=true;return}
                            releaseMouse();rightGrip=value=="mouseRight"
                            try Input.mouse(rightGrip ? .rightMouseDown:.leftMouseDown,point,1,rightGrip);grip=point
                        } else if let key=KeyStroke.parse(value) {
                            try await continuous(.hold(key,nil),scene:s)
                        } else {throw Problem("未识别按键。")}
                        trail.append("Holding "+value);return
                    }
                    let a=try step.native()
                    if a.action.positioned,let x=a.x,let y=a.y {
                        if online.detail,item.small==true,currentRegion.rect==ScreenRegion().rect {
                            region=ScreenRegion.near(x,y);high=true;consumed=true
                            trail.append("Confirm target in enlarged area.");return
                        }
                        if device is MacDevice,grip==nil,a.action != .scroll,online.behavior.mouseStill>0 {
                            let start=tick(),cfg=online.behavior
                            var prior=Desktop.mouse
                            while true {
                                try await Task.sleep(for:.milliseconds(cfg.mouseStill))
                                try checkedTurn(token)
                                guard epoch==takeover,device.valid(s) else {consumed=true;return}
                                let next=Desktop.mouse
                                if hypot(next.x-prior.x,next.y-prior.y)<2 {break}
                                if millis(start)>=cfg.patience {manualInput();consumed=true;return}
                                prior=next
                            }
                        }
                        let fresh=try await device.grab(s,maxEdge:1200)
                        try checkedTurn(token)
                        guard device.valid(s),epoch==takeover else {consumed=true;return}
                        if let before=PixelFrame(basis,edge:448),let now=PixelFrame(fresh,edge:448),
                           before.drifted(now,x:x,y:y) || (a.action == .drag && before.drifted(now,x:a.x2!,y:a.y2!)) {
                            trail.append("Target moved. No click sent. Re-locate from new image.")
                            consumed=true;return
                        }
                    }
                    try checkedTurn(token)
                    if grip != nil,a.action == .move {
                        let end=a.point(s.frame)
                        try Input.mouse(rightGrip ? .rightMouseDragged:.leftMouseDragged,end,1,rightGrip);grip=end
                    } else {
                        let restore=device is MacDevice && [.click,.doubleClick,.rightClick,.drag].contains(a.action)
                        let origin=Desktop.mouse
                        if device is MacDevice,a.action.positioned,let x=a.x,let y=a.y {
                            let style=online.behavior
                            if style.mouseSlow && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                                let end=a.point(s.frame)
                                for i in 1...8 {
                                    let t=Double(i)/8,amount=t*t*(3-2*t)
                                    try checkedTurn(token)
                                    guard epoch==takeover,device.valid(s) else {consumed=true;return}
                                    try Input.mouse(.mouseMoved,CGPoint(x:origin.x+(end.x-origin.x)*amount,y:origin.y+(end.y-origin.y)*amount))
                                    try await Task.sleep(for:.milliseconds(13))
                                }
                                guard epoch==takeover,device.valid(s) else {consumed=true;return}
                            }
                            try marks.set(.init(action:"pointer",value:"free",id:"_pointer",x:x,y:y,ms:style.keepPointer*1000,lineWidth:Double(style.size)),in:s,device:device)
                        }
                        defer {
                            if restore && epoch==takeover {
                                let destination=a.point(s.frame,end:a.action == .drag)
                                let pos=Desktop.mouse
                                if hypot(pos.x-destination.x,pos.y-destination.y)<2 && pos != origin {
                                    try? Input.mouse(.mouseMoved,origin)
                                }
                            }
                        }
                        _=try await apply(a,s,raw)
                    }
                    if a.action == .click,let x=a.x,let y=a.y {verifiedPress=CGPoint(x:x,y:y)}
                    else {verifiedPress=nil}
                    changed=true
                    trail.append(a.action == .type ? "Typed requested text":a.summary)
                    cloudTrail=trail
                    status=a.action.label
                }
            }
            try checkedTurn(token)
            var usage=UsageBook.load(prefs);usage.add(result.usage,online,prefs)
            record(Timing(route:"在线 · \(online.mode.rawValue)",modelID:p.id,capture:Int((roundStart-turnStart)*1000),imageKB:(image?.count ?? 0)/1024,first:result.first,inference:millis(roundStart),total:millis(turnStart)))
            if epoch != takeover {
                pipe.close();final=nil;answerStep=nil;answerScene=nil;nextImage=nil;region=ScreenRegion()
                trail.append("The user took control. Re-evaluate current state, do not repeat completed actions.")
                continue
            }
            if let (title,rows)=selection {
                let n=try await pick(title,rows)
                trail.append("User chose \(n+1): "+rows[n])
            }
            if let question=awaitingConfirmation {
                try await ask("确认操作",question,"确认")
                try checkedTurn(token)
            }
            if let (window,bytes,ms)=waitForChange {
                status="等待画面变化"
                let time=ViewChange(first:ms,quiet:150,limit:ms)
                cloudWaiting=true
                let reaction=try await device.afterInput(window,baseline:bytes,timing:time,interrupted:{self.takeover != epoch})
                try checkedTurn(token)
                cloudWaiting=false
                trail.append(reaction ? "View changed":"No visible change yet.")
            } else if changed,let scene,let basis {
                let reacted=try await device.afterInput(scene,baseline:basis,timing:online.behavior.timing,interrupted:{self.takeover != epoch})
                try checkedTurn(token)
                if !reacted,online.showPress==true,let target=verifiedPress,currentRegion.rect==ScreenRegion().rect {
                    region=ScreenRegion.near(target.x,target.y);high=true
                }
                trail.append(reacted ? "Screen reacted. Check result.":"No visible change. Check before any further action.")
            }
            try checkedTurn(token)
            if !changed && trail.count==carried && final==nil {throw Problem("模型未给出下一步。")}
            carried=trail.count
            cloudTrail=trail
        }
        try checkedTurn(token)
        contextTime=tick()
        if needsAnswer || lasting {cloudContext=raw+"\n"+trail.suffix(8).joined(separator:"\n")}
        let answer=final ?? ""
        (voice as? LiveSpeech)?.signal("Task result: "+answer)
        SavedExchange.add(Turn(user:raw,assistant:answer),online,prefs)
        if !needsAnswer {
            presentReply(answer,step:answerStep ?? .init(action:"answer",value:"free"),scene:answerScene)
        }
        finish(answer,needsAnswer ? "待补充":"在线 · \(millis(start)) ms")
    }
}
