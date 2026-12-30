import AppKit
import Combine

struct Confirmation {
    let title:String
    let detail:String
    let button:String
    var allowRemember:Bool = false
}
@MainActor final class Pilot:ObservableObject {
    #if TRANSPORT_FIXTURES
    @Published var profiles:[Profile] = []
    @Published var selected:UUID?
    #endif
    @Published var typing=false
    @Published var micLive=false
    let meter=Meter()
    var wantsVoice=false
    private var resumeTask:Task<Void,Never>?
    private var clearTask:Task<Void,Never>?
    private var dispatched=false
    private var moreSteps=false
    private var progress:TaskProgress?
    private var lastProgress:TaskProgress?
    private var remaining=[String]()
    private var missedControl:Scene?
    private var resumePoint:(scene:Scene,parts:[String],offset:Int)?
    private var stepActed=false
    private func checkpoint(_ phase:TaskProgress.Phase) {
        guard var currentStep=progress else {return}
        currentStep.phase=phase
        progress=currentStep
        lastProgress=currentStep
        trace(.checkpoint,currentStep.fields)
    }
    private func startStep(_ index:Int,_ count:Int) {
        stepActed=false
        missedControl=nil
        let unverified=index>1 && (progress ?? lastProgress)?.unverifiedPointer==true
        progress=TaskProgress(index,count,.working)
        progress?.unverifiedPointer=unverified
        checkpoint(.working)
        trace(.step,["index":String(index),"count":String(count)])
    }
    private var held=[CGKeyCode:(KeyStroke,Scene)]()
    private var keyWatcher:Task<Void,Never>?
    private var previewJob:Task<Void,Never>?
    private var readyButton:(phrase:String,scope:WindowScope)?
    private var voiceTime:(sound:Double?,final:Double,local:Bool)?
    private var queuedTimes=[(sound:Double?,final:Double,local:Bool)]()
    private var actionTimed=false
    private var lead:VoiceLead?
    private var leadWork:Task<Bool,Never>?
    private var opening=false
    private var visualRoutes=[String]()
    private var lastVision:(pid:pid_t,id:CGWindowID?,name:String,frame:Data,hits:[LocalOption],time:Double)?
    var dialogue=Dialogue()
    private enum MissingText {case input, search, web}
    private var followUp:(kind:MissingText,window:Scene?,rest:[String],offset:Int)?
    private var scroll:QuickPlan.Scroll?
    var speechToken=UUID()
    private var boundary=SpeechBoundary()
    private var endTask:Task<Void,Never>?
    private var voiceIssue:String?
    @Published private(set) var waiting=[String]()
    @Published private(set) var appAliases=[AppAlias]()
    @Published private(set) var personalWords=[String]()
    @Published private(set) var contactWords:ContactVocabulary
    @Published var pauseSeconds=EndpointPacing.defaultSeconds {
        didSet {
            prefs.set(pauseSeconds,forKey:"speech.pauseSeconds")
            (voice as? OfflineSpeech)?.vocabulary.pause=pauseSeconds
        }
    }
    private var lastAppTerm:String?
    private var selectedAlias:AppAlias?
    private var destinations=DestinationChoices()
    private lazy var wordTable=SpeechPack.location.flatMap{try? HotwordTable(folder:$0)}
    var focusKeyboard:()->Void={}
    var releaseKeyboard:()->Void={}
    @Published var draft = ""
    @Published var reply = ""
    let screenSummary=ScreenSummary()
    @Published var floatingReply=false
    @Published var lastPlate:DesktopStep?
    var plateScope:WindowScope?
    @Published var taskPaused=false
    @Published var prompt = ""
    @Published var status = ""
    @Published var error = false
    @Published var busy = false
    @Published var listening = false
    @Published private(set) var choices=[String]()
    private var choiceCallback:CheckedContinuation<Int?,Never>?
    func chooseNumber(_ index:Int?) {
        guard let callback=choiceCallback else {return}
        if let index,!choices.indices.contains(index) {
            trace(.choice,["result":"outOfRange","count":String(choices.count)])
            status="请说第 1 到第 \(choices.count) 个";return}
        trace(.choice,["number":index.map{String($0+1)} ?? "cancel","count":String(choices.count)])
        choiceCallback=nil
        choices=[]
        callback.resume(returning:index)
    }
    func pick(_ title:String,_ labels:[String],always:Bool=false,line:Int=#line) async throws ->Int {
        try Task.checkCancellation()
        guard !labels.isEmpty else {throw Problem("当前窗口没有可选项。")}
        if labels.count==1 && !always {return 0}
        trace(.picker,["count":String(labels.count),"site":String(line)])
        if let next=waiting.first,let n=SpokenChoice.resolve(next,labels:labels) {
            waiting.removeFirst()
            if !queuedTimes.isEmpty {queuedTimes.removeFirst()}
            if labels.indices.contains(n) {
                trace(.choice,["number":String(n+1),"source":"queue"])
                return n
            }
        }
        status=title
        choices=labels
        show()
        let selection=await withCheckedContinuation { choiceCallback=$0 }
        try Task.checkCancellation()
        guard let n=selection else {throw CancellationError()}
        status="正在定位"
        return n
    }
    @Published var pending:Confirmation?
    @Published var rememberSharing = false
    @Published var history:[Timing] = []
    @Published var focus = 0
    @Published var shortcutOK = true
    @Published var summon = Hotkeys.chosen
    var refreshKeys:()->Void = {}
    @Published var settingsTab = 0
    @Published var memory:[Turn] = []
    #if TRANSPORT_FIXTURES
    var profile:Profile? {profiles.first(where:{$0.id==selected})}
    #endif
    var idle:Bool {!busy && !listening}
    var setup:(Int)->Void = {_ in}
    var hide:()->Void = {}
    var show:()->Void = {}
    var beforeInput:()->Void = {}
    var afterInput:()->Void = {}
    var moveAside:(CGPoint)->Void = {_ in}
    let device:any Device
    var voice:any SpeechInput
    @Published var online=OnlineSettings()
    @Published var videoActive=false
    let intent=SpokenIntent()
    var currentVerdict:VoiceVerdict?
    var contextTime = -Double.infinity
    let archive=ScreenMemory()
    let marks=SessionMarks()
    var takeover=0
    var lastTouch = -Double.infinity
    var pushDown=false
    var pushFinish:Task<Void,Never>?
    var queuedRevision:String?
    var cloudContext:String?
    var activeCloud=false
    var cloudWaiting=false
    var cloudTrail=[String]()
    var cloudVoice=false
    var grip:CGPoint?
    var rightGrip=false
    var liveKeys=[UUID:String]()
    var channel:ModelChannel?
    var sessionNotes=[String]()
    var current = UUID()
    private var work:Task<Void,Never>?
    private var resolve:CheckedContinuation<Bool,Never>?
    private var useLocal:Bool {
        #if TRANSPORT_FIXTURES
        return prefs.bool(forKey:"local")
        #else
        return true
        #endif
    }
    private let journal:OperationLog?
    private var lastPermissions:[String:String]?
    private var began:Double=0
    private var historyAtStart:UUID?
    private let launchID=UUID()
    func reportPermissions(ax:Bool,screen:Bool,mic:Bool) {
        let flags=["ax":String(ax),"screen":String(screen),"mic":String(mic)]
        guard flags != lastPermissions else {return}
        lastPermissions=flags
        journal?.write(launchID,.permissions,flags)
    }
    private func trace(_ event:OperationLog.Event,_ fields:@autoclosure ()->[String:String]) {
        guard let journal,!Task.isCancelled else {return}
        var info=fields()
        info["elapsedMs"]=String(millis(began))
        if let timing=voiceTime {
            if event == .start {
                info["afterFinalMs"]=String(millis(timing.final))
                info["shortcut"]=String(timing.local)
                if let sound=timing.sound {info["quietToFinalMs"]=String(max(0,Int(1000*(timing.final-sound))))}
            }
            if event == .action && !actionTimed {
                actionTimed=true
                info["finalToActionMs"]=String(millis(timing.final))
                if let sound=timing.sound {info["quietToActionMs"]=String(millis(sound))}
            }
        }
        journal.write(current,event,info)
    }
    let prefs:UserDefaults
    init(load:Bool = true,device:(any Device)?=nil,prefs:UserDefaults = .standard,voice:(any SpeechInput)?=nil,journal:OperationLog?=nil) {
        self.voice=voice ?? OfflineSpeech()
        self.device=device ?? MacDevice()
        self.prefs=prefs
        self.journal=journal
        contactWords=ContactVocabulary(prefs)
        appAliases=AppAlias.read(prefs)
        personalWords=prefs.stringArray(forKey:SpeechWords.storage) ?? []
        let savedPause=prefs.double(forKey:"speech.pauseSeconds")
        if EndpointPacing.range.contains(savedPause) {pauseSeconds=savedPause}
        (self.voice as? OfflineSpeech)?.vocabulary.pause=pauseSeconds
        refreshVocabulary()
        if let journal {
            history=journal.recent()
            lastProgress=journal.lastProgress()
            journal.write(launchID,.launch)
        }
        guard load else {return}
        online=OnlineSettings.load(prefs)
        if online.remember {_=SavedExchange.read(prefs)}
        self.device.feed?.archive=online.enabled && online.film==false ? nil:archive
        prefs.register(defaults:["maxEdge":1280,"delay":300,"language":"zh-CN","readAloud":false,"local":true])
    }
    #if TRANSPORT_FIXTURES
    func update(_ p:Profile?,delete:Bool = false) {
        guard idle else {return}
        if let p {
            profiles.removeAll(where:{$0.id == p.id})
            if !delete {profiles.insert(p,at:0)}
        }
        prefs.set(try? JSONEncoder().encode(profiles),forKey:"models")
        choose(profiles.first?.id)
    }
    func choose(_ id:UUID?) {
        guard idle else {return}
        selected = id
        prefs.set(id?.uuidString,forKey:"active")
        reset()
    }
    #endif
    func reset() {
        stop(silent:true)
        archive.clear();marks.clear();lastPlate=nil;plateScope=nil;sessionNotes=[];cloudContext=nil;cloudTrail=[];queuedRevision=nil
        dialogue=Dialogue();scroll=nil;lastAppTerm=nil;selectedAlias=nil;destinations=DestinationChoices()
        memory.removeAll();reply = "";draft = "";prompt = "";error = false;status = ""
        focus += 1
    }
    private func cancelExecution(keepMarks:Bool=false) {
        intent.reset();channel?.close();channel=nil;activeCloud=false;cloudWaiting=false
        releaseMouse();releaseKeys();if !keepMarks {marks.clear();screenSummary.clear()};floatingReply=false;taskPaused=false
        device.feed?.stop()
        cancelPreparation();lastVision=nil
        if busy {
            checkpoint(dispatched ? .uncertain:.cancelled)
            trace(.cancelled,["dispatched":String(dispatched)])
        }
        progress=nil;remaining=[];resumePoint=nil;missedControl=nil
        current=UUID();followUp=nil;moreSteps=false;lastAppTerm=nil;selectedAlias=nil
        work?.cancel();work=nil
        clearTask?.cancel();waiting.removeAll();queuedTimes.removeAll();decide(false);chooseNumber(nil)
        device.clear()
        busy=false;dispatched=false
    }
    func stop(silent:Bool=false,keepMarks:Bool=false) {
        let uncertain=dispatched
        dialogue.awaitingBody=false
        wantsVoice=false;resumeTask?.cancel();voiceIssue=nil
        pushFinish?.cancel();pushDown=false;queuedRevision=nil
        liveKeys.removeAll()
        cancelExecution(keepMarks:keepMarks);stopInput()
        if !silent {status="已停止";error=false;dialogue.draft=nil;cloudContext=nil}
        if uncertain {reply="已尝试发送，结果尚未核实。为避免重复，不会重发。";draft=""}
    }
    func dismiss() {dialogue=Dialogue();stop(silent:true);typing=false;draft="";reply="";status="";hide()}
    func decide(_ yes:Bool) {
        let c = resolve;resolve = nil;pending = nil;c?.resume(returning:yes)
    }
    func ask(_ title:String, _ detail:String, _ button:String, offerRemember:Bool=false) async throws {
        try Task.checkCancellation()
        rememberSharing=false
        pending = Confirmation(title:title,detail:detail,button:button,allowRemember:offerRemember)
        show()
        let yes = await withCheckedContinuation { c in resolve = c }
        guard yes else {throw CancellationError()}
        try Task.checkCancellation()
    }
    func startListening() {
        guard !busy,!listening,!online.push || pushDown else {return}
        resumeTask?.cancel();typing=false;wantsVoice=true
        releaseKeyboard()
        voice.stop()
        listen()
    }
    func typeInstead() {
        let text = listening ? draft : ""
        let pendingBody=dialogue.awaitingBody,pendingText=followUp,retry=busy ? nil:resumePoint
        stop(silent:true,keepMarks:true);dialogue.awaitingBody=pendingBody;followUp=pendingText;reply="";floatingReply=false;status="";error=false;draft=text
        resumePoint=retry
        typing=true;focusKeyboard();focus+=1
    }
    func pauseDictation() {
        guard wantsVoice || listening else {return}
        wantsVoice=false;resumeTask?.cancel();voiceIssue=nil
        stopInput();draft=""
        if !busy {clearTask?.cancel();clearResult()}
    }
    func toggleVoice() {
        if busy || listening || wantsVoice {
            stop(silent:true);draft="";reply="";status="";error=false;typing=false;releaseKeyboard()
        } else {
            draft="";reply="";status="";error=false;startListening()
        }
    }
    func toggleTyping(){if typing {draft="";startListening()} else {typeInstead()}}
    private func resume(after ms:Int) {
        guard wantsVoice else {return}
        resumeTask?.cancel()
        resumeTask=Task { [weak self] in
            try? await Task.sleep(for:.milliseconds(ms))
            while !Task.isCancelled,self?.voice.speaking==true {try? await Task.sleep(for:.milliseconds(100))}
            guard !Task.isCancelled,let self,self.wantsVoice,!self.listening,!self.typing else {return}
            self.listen()
        }
    }
    // A recognition session can span multiple foreground actions and vice versa.
    // Its generation must not be used as the cancellation token of the active task.
    func listen(){
        guard wantsVoice,!listening,!typing else {return}
        if online.push && !pushDown {return}
        let token=UUID()
        speechToken=token;listening=true;draft="";boundary=SpeechBoundary()
        Task {
            do {
                guard speechToken==token,listening else {return}
                try prepareVoice()
                (voice as? OfflineSpeech)?.ready={ [weak self] text in
                    guard let self,self.listening,self.speechToken==token else {return false}
                    return await self.earlyCommand(text,turn:token)
                }
                try await voice.listen(locale:prefs.string(forKey:"language") ?? "zh-CN",onLevel:{[weak self] strength in
                    guard let self,self.speechToken==token else {return}
                    if !self.micLive {self.micLive=true}
                    self.boundary.level(strength,at:tick())
                    self.meter.update(strength)
                },onText:{[weak self] text in
                    guard let self,self.speechToken==token else {return}
                    if SpeechBoundary.key(text).isEmpty {
                        self.draft=""
                        if !self.busy {self.cancelPreparation()}
                        return
                    }
                    if self.draft != text {
                        if !self.busy {self.clearTask?.cancel();self.clearResult(keepReplyContext:true)}
                        self.draft=text
                        if self.busy,self.activeCloud,(Self.revision(text) || self.cloudWaiting),self.queuedRevision==nil {
                            self.queuedRevision=self.prompt
                            self.cancelExecution()
                            self.status="听取更正"
                        }
                        if !self.busy && !self.dialogue.awaitingBody && self.followUp==nil {
                            if self.online.judge {
                                if self.online.ear == .device {self.prepareLocalVoice(text)}
                                if !self.localVoiceCommand(text) {self.intent.warm(text,pilot:self)}
                            } else {self.preview(text)}
                        }
                    }
                    if self.busy,let pending=self.dialogue.draft,!self.dialogue.attempted,
                       Dialogue.corrected(text,for:pending.recipient) != nil {
                        // A live name correction invalidates an in-flight search before dispatch.
                        self.cancelExecution()
                        self.clearResult()
                    }
                    if !self.voice.suppliesEndpoint,self.boundary.revise(text,at:tick()) {self.scheduleEnd(token)}
                },finish:{[weak self] message in
                    guard let self,self.speechToken==token else {return}
                    self.endVoice(message)
                })
            } catch {
                if speechToken==token {endVoice(error.localizedDescription)}
            }
        }
    }
    private func scheduleEnd(_ token:UUID) {
        endTask?.cancel()
        endTask=Task { [weak self] in
            while !Task.isCancelled,let self,self.speechToken==token {
                let wait=self.boundary.delay(at:tick())
                if wait<=0 {
                    self.endTask=nil
                    self.endVoice(nil)
                    return
                }
                do {try await Task.sleep(for:.seconds(wait))} catch {return}
            }
        }
    }
    func stopInput() {
        if !busy {cancelPreparation()}
        intent.reset();speechToken=UUID();endTask?.cancel();endTask=nil
        listening=false;micLive=false;meter.reset();voice.stop()
    }
    func endVoice(_ message:String?) {
        guard listening else {return}
        let command=draft.trim
        let sound=(voice as? OfflineSpeech)?.lastSound,final=tick()
        let verdict=(voice as? LiveSpeech)?.verdict
        speechToken=UUID();endTask?.cancel();endTask=nil
        listening=false;draft=""
        if let message {
            journal?.write(busy ? current:launchID,.voiceIssue,["busy":String(busy),"mic":String(Voice.mic)])
            stopInput();wantsVoice=false
            if busy {voiceIssue=message}
            else {status="听写已暂停";error=true;reply=message}
            return
        }
        if online.push && !pushDown {wantsVoice=false;voice.stop();micLive=false;meter.reset()}
        if command.isEmpty {queuedRevision=nil;if !busy {cancelPreparation()};resume(after:180);return}
        // Re-arm immediately, including while waiting for a window or voice selection.
        listen()
        if SpeechBoundary.isStop(command) {
            queuedRevision=nil;cloudContext=nil
            let uncertain=dispatched
            dialogue.draft=nil
            cancelExecution()
            reply=uncertain ? "已尝试发送，尚未核实结果，不会重发。" : "已停止"
            error=false;status="";settle()
            return
        }
        if resolve != nil {
            let key=SpeechBoundary.key(command)
            if ["确认","确认执行","同意","可以","是","继续","yes","confirm"].contains(key) {decide(true);return}
            if ["不要","取消","拒绝","no","cancel"].contains(key) {decide(false);return}
        }
        if let previous=queuedRevision {
            queuedRevision=nil
            if ["取消","算了","不要了"].contains(SpeechBoundary.key(command)) {
                cloudContext=nil;reply="已停止";status="";settle();return
            }
            cloudContext=previous+"\n"+cloudTrail.joined(separator:"\n")
            execute(command,source:"voice")
            return
        }
        if choiceCallback != nil {
            if SpeechBoundary.key(command)=="取消" {chooseNumber(nil);return}
            if let index=SpokenChoice.resolve(command,labels:choices) {chooseNumber(index)}
            else {trace(.choice,["result":"unresolved"]);status="请说第 1 到第 \(choices.count) 个"}
            return
        }
        let local=localVoiceCommand(command)
        readyButton=nil
        if online.judge && !local {
            let engaged=busy || dialogue.awaitingBody || followUp != nil ||
                (cloudContext != nil && (online.behavior.taskTalk==0 || tick()-contextTime<Double(online.behavior.taskTalk)))
            intent.receive(command,native:verdict,pilot:self,engaged:engaged){ [weak self] text in
                self?.dispatchVoice(text,sound:sound,final:final,local:false)
            }
        } else {
            intent.endPreview()
            dispatchVoice(command,sound:sound,final:final,local:local)
        }
    }
    private func dispatchVoice(_ command:String,sound:Double?,final:Double,local:Bool) {
        if busy {
            queuedTimes.append((sound,final,local))
            waiting.append(command)
            trace(.step,["queueDepth":String(waiting.count)])
        } else {execute(command,source:"voice",timing:(sound,final,local))}
    }

    func clearResult(keepReplyContext:Bool=false){
        if !keepReplyContext {dialogue.awaitingBody=false}
        floatingReply=false;reply="";status="";error=false
    }
    private func settle(){
        clearTask?.cancel()
        if let issue=voiceIssue {
            voiceIssue=nil;reply=[reply,issue].filter{!$0.isEmpty}.joined(separator:"\n");error=true
        }
        if !reply.isEmpty && !error && !dialogue.awaitingBody && followUp==nil && cloudContext==nil {
            let ms=min(16000,max(4000,reply.count*85))
            clearTask=Task { [weak self] in
                try? await Task.sleep(for:.milliseconds(ms))
                if !Task.isCancelled {self?.clearResult()}
            }
        }
    }
    func submit() {
        let command=draft.trim
        if choiceCallback != nil,let n=SpokenChoice.resolve(command,labels:choices) {draft="";chooseNumber(n);return}
        guard !command.isEmpty,!busy else {return}
        draft=""
        execute(command)
    }
    private func execute(_ command:String,source:String="keyboard",timing:(sound:Double?,final:Double,local:Bool)?=nil) {
        voiceTime=timing;actionTimed=false
        let token = UUID()
        currentVerdict=source=="keyboard" ? nil:intent.take(command)
        if online.enabled,online.behavior.taskSeconds>0,tick()-contextTime>Double(online.behavior.taskSeconds),contextTime.isFinite {
            cloudContext=nil;sessionNotes=[]
        }
        previewJob?.cancel();previewJob=nil
        let first=source=="voice" && opening && lead != nil && lead==openingClause(command)
        let prepared=first ? leadWork:nil
        if !first {leadWork?.cancel()}
        leadWork=nil;lead=nil;opening=false
        clearTask?.cancel()
        let parent=(dialogue.awaitingBody || followUp != nil) ? current.uuidString:""
        current=token
        progress=nil;remaining=[];missedControl=nil;stepActed=false
        selectedAlias=nil
        began=tick()
        historyAtStart=history.first?.id
        trace(.start,["source":source,"parent":parent,"session":launchID.uuidString])
        typing=false;releaseKeyboard();dispatched=false
        device.feed?.maxFPS=Int32(online.enabled ? min(60,max(1,online.behavior.captureFPS)):30)
        (device as? MacDevice)?.imageQuality=online.enabled ? min(0.95,max(0.35,Double(online.behavior.jpegQuality)/100)):0.73
        marks.strokeMS=online.enabled ? online.behavior.stroke:60
        device.feed?.archive=online.enabled && online.film==false ? nil:archive
        screenSummary.clear()
        prompt=command;reply="";floatingReply=false;busy=true;status="准备中";error=false;device.clear()
        work=Task {
            do {
                if let prepared {
                    let ready=await withTaskCancellationHandler(operation:{await prepared.value},onCancel:{prepared.cancel()})
                    try Task.checkCancellation()
                    trace(.activate,["early":String(ready),"elapsedMs":String(millis(began))])
                }
                try Task.checkCancellation()
                try await run(command,token,spoken:source=="voice" || source=="queue")
                guard current==token else {return}
                let pending=dialogue.awaitingBody || followUp != nil || status=="待补充"
                if progress?.phase != .verifiedSend {checkpoint(pending ? .waiting:.finished)}
                trace(.finish,["result":pending ? "awaitingInput":"complete"])
            } catch {
                guard current==token else {return}
                checkpoint(dispatched ? .uncertain:(error is CancellationError ? .cancelled:.failed))
                var fields=OperationLog.failure(error)
                fields["dispatched"]=String(dispatched)
                trace(error is CancellationError ? .cancelled:.failed,fields)
                if history.first?.id==historyAtStart {
                    record(Timing(route:dispatched ? "本机 · 发送未核实":(error is CancellationError ? "本机 · 取消":"本机 · 未完成"),total:millis(began)))
                }
                device.clear()
                if error is CancellationError {status="已停止";waiting.removeAll();queuedTimes.removeAll()}
                else {
                    self.error=true;reply=error.localizedDescription;status="未完成"
                    if dispatched {reply="已尝试发送，未能核实结果，不会重复发送。"}
                    else {
                        if !stepActed,let scene=missedControl,!remaining.isEmpty,let progress {
                            resumePoint=(scene,remaining,progress.index-1)
                        }
                        if let progress,progress.index>1 {
                            reply="已执行前"+String(progress.index-1)+"步。"+reply
                        }
                        if resumePoint != nil {reply+=" 可以说「继续上次任务」。"}
                        // A verified earlier send or click must not reappear in the retry draft.
                        if !wantsVoice && draft.isEmpty {
                            draft=remaining.isEmpty ? command:remaining.joined(separator:"，然后")
                        }
                    }
                }
            }
            guard current==token else {return}
            if let feed=device.feed,feed.running {
                trace(.observe,["method":"windowStream","frames":String(feed.frames)])
            }
            device.feed?.stop()
            busy=false;work=nil;dispatched=false;remaining=[];missedControl=nil;progress=nil
            if !waiting.isEmpty {
                let time=queuedTimes.isEmpty ? nil:queuedTimes.removeFirst()
                execute(waiting.removeFirst(),source:"queue",timing:time);return
            }
            if listening,!draft.isEmpty,!dialogue.awaitingBody,followUp==nil,!online.judge {preview(draft)}
            settle()
        }
    }
    func demo() {guard !busy else {return};draft = "标记鼠标";submit()}
    func record(_ t:Timing) {
        guard !Task.isCancelled else {return}
        history.insert(t,at:0);history=Array(history.prefix(50))
        trace(.summary,["route":t.route,"ms":String(t.total),"captureMs":String(t.capture),
                        "firstMs":String(t.first),"inferenceMs":String(t.inference)])
    }
    private func remember(_ q:String,_ answer:String) {
        memory.append(Turn(user:q,assistant:answer))
        memory = Array(memory.suffix(4))
    }
    func finish(_ message:String,_ info:String,save:Bool=true) {
        if !floatingReply && !error && info != "待补充" && !dialogue.awaitingBody && followUp==nil,
           message.count>80 || message.contains("\n") {
            presentReply(message,step:.init(action:"answer"),scene:nil)
        }
        reply = message;status = info
        if save {remember(prompt,message)}
        // Do not let synthesised replies become commands or interrupt a follow-up.
        if prefs.bool(forKey:"readAloud"),waiting.isEmpty,draft.isEmpty,!moreSteps || dialogue.awaitingBody || followUp != nil {
            if wantsVoice {stopInput()}
            voice.say(message)
            if wantsVoice {resume(after:200)}
        }
    }
    /// Never substitute whichever other application happens to be visible during launch.
    func waitForWindow(_ target:LaunchRequest) async throws {
        status = "等待\(target.name)窗口"
        let began=tick(),deadline=began+8
        var prior:Scene?
        while tick()<deadline {
            try Task.checkCancellation()
            if let w=try? device.scene(),w.bundle==target.bundle,device.valid(w) {
                if let prior,prior.pid==w.pid,prior.id==w.id,prior.frame==w.frame {return}
                prior=w
            } else {prior=nil}
            // Confirm the same process, window and frame twice. Slow launches back off.
            let interval=prior != nil ? 22 : (tick()-began<0.6 ? 32 : 90)
            try await Task.sleep(for:.milliseconds(interval))
        }
        throw Problem("未等到「\(target.name)」的前台窗口。请把它切到前台，确认已登录且窗口未最小化，再重试。")
    }
    func activate(_ target:LaunchRequest,_ command:String,openOnly:Bool=false) async throws {
        let visible=(try? device.scene()).map { $0.bundle==target.bundle && device.valid($0) } ?? false
        trace(.activate,["bundle":target.bundle,"front":String(visible)])
        if !visible {
            let local=Scene(frame:.zero,pid:0,name:"本机",bundle:"",id:nil)
            status="打开"+target.name
            _ = try await apply(Action(action:.open,value:target.name),local,command)
            try Task.checkCancellation()
            // Menu bar utilities and some newly activated applications have no window.
            if !openOnly || !device.isLaunched(target.bundle) {try await waitForWindow(target)}
        }
        if !target.followUp.isEmpty,DirectMessage.parse(target.followUp)==nil,
           try await device.focusWindow(command,bundle:target.bundle,choose:{try await self.pick("切换到哪个窗口？",$0)}) {
            try await waitForWindow(target)
        }
    }
    func findApplication(_ name:String) async throws -> String {
        if let bundle=device.bundleID(for:name) {return bundle}
        status="聚焦搜索 · "+name
        await device.refreshApplications()
        try Task.checkCancellation()
        guard let bundle=device.bundleID(for:name) else {throw Problem("本机和聚焦中均未找到「"+name+"」。")}
        return bundle
    }
    private func resolve(_ command:String) async throws -> Route? {
        if LaunchRequest.hasLaunchVerb(command) {
            if let exact=spokenApplication(command) {return .application(exact)}
            #if !TRANSPORT_FIXTURES
            if let match=try await matchLaunch(command,localOnly:true) {return .application(match)}
            #endif
            status="聚焦搜索应用"
            await device.refreshApplications()
            try Task.checkCancellation()
            if let indexed=spokenApplication(command) {return .application(indexed)}
            #if !TRANSPORT_FIXTURES
            if let match=try await matchLaunch(command,localOnly:false) {return .application(match)}
            #endif
        }
        let route=Route.decide(command,names:device.appNames(),lookup:device.bundleID(for:))
        if case .conversation=route {
            let front = try? device.scene().bundle
            var options=[String:LaunchRequest]()
            for name in LaunchRequest.chatNames {
                guard let id=device.bundleID(for:name),options[id]==nil else {continue}
                let target=LaunchRequest(name:name,bundle:id,followUp:command)
                if id == front {return .application(target)}
                options[id]=target
            }
            let items=options.values.sorted{$0.name<$1.name}
            if items.count>1 {
                let n=try await pick("用哪个应用发消息？",items.map{$0.name})
                return .application(items[n])
            }
            guard let only=items.first else {
                throw Problem("请说出要用的聊天应用，例如「用钉钉给小林发消息说你好」。")
            }
            return .application(only)
        }
        guard case .infer=route else {return route}
    #if TRANSPORT_FIXTURES
        guard let config=profile else {throw Problem("请右键点击声波，在设置中接入模型。")}
        let key=try device.secret(config.id)
        status="选择应用"
        var previous=memory
        if let app=dialogue.app {
            previous.append(Turn(user:"上次使用的应用",assistant:app.name))
        }
        let packet=Route.context(command,preferences:prefs.string(forKey:"instructions") ?? "",previous:previous)
        let out=try await Transport.shared.send(config,key:key,input:packet)
        try Task.checkCancellation()
        record(Timing(route:config.display,modelID:config.id,first:out.first,inference:out.elapsed,total:out.elapsed))
        let decision=try Route.read(out.text)
        if let answer=decision.answer {finish(answer,"已完成");return nil}
        if let name=decision.app?.trim {
            try Action(action:.open,value:name).validate()
            let bundle=try await findApplication(name)
            return .application(LaunchRequest(name:name,bundle:bundle,followUp:command))
        }
        return .foreground
    #else
        return try await localRoute(command)
    #endif
    }
    private func applicationCandidates(_ term:String,localOnly:Bool=false)->[LaunchRequest] {
        let names=device.appNames()+(localOnly ? []:device.indexedNames())
        return AppAlias.candidates(term,names:names,browsers:device.browserNames(),
                                   learned:appAliases,lookup:device.bundleID(for:))
    }
    private func matchLaunch(_ command:String,localOnly:Bool) async throws ->LaunchRequest? {
        guard let term=LaunchRequest.simpleName(command) else {return nil}
        return try await selectApplication(term,localOnly:localOnly)
    }
    private func selectApplication(_ term:String,localOnly:Bool) async throws ->LaunchRequest? {
        let items=applicationCandidates(term,localOnly:localOnly)
        guard !items.isEmpty else {return nil}
        let n=try await pick("打开哪个应用？",items.map{$0.name})
        let target=items[n]
        if items.count>1 {selectedAlias=AppAlias(heard:term,name:target.name,bundle:target.bundle)}
        return target
    }
    private func localRoute(_ command:String) async throws ->Route {
        if let term=LaunchRequest.simpleName(command) {
            throw Problem("本机和聚焦中均未找到「"+term+"」。")
        }
        return .foreground
    }
    private func locate(_ name:String,in scene:Scene,ocr:Bool) async throws ->[LocalOption] {
        try Task.checkCancellation()
        guard device.valid(scene) else {throw Problem("目标窗口已变化。")}
        if !ocr {return await device.controls(name,in:scene)}
        return try await visualOptions(name,in:scene)
    }
    private func localAction(_ phrase:String,in scene:Scene?,command:String,start:Double) async throws -> Bool {
        let bare=Local.phrase(phrase)
        if ["输入","输入：","键入","写入","搜索","搜索一下","搜一下","上网搜索","在网上搜"].contains(bare) {
            let writing=["输入","输入：","键入","写入"].contains(bare)
            let web=bare.contains("网")
            followUp=(writing ? .input:(web ? .web:.search),web ? nil:scene,[],0)
            finish(writing ? "要输入什么？":"要搜索什么？","待补充",save:false)
            return true
        }
        if let goal=DesktopGoal.parse(phrase) {
            try await complete(goal,scene:scene,command:command,start:start)
            return true
        }
        let plan=QuickPlan.plan(phrase,scene:scene,last:scroll)
        var local=plan?.first ?? Local.match(phrase,scene:nil)
        try Task.checkCancellation()
        let enumerate=["显示选项","列出选项","有哪些选项","有什么选项","显示按钮","选择一下"].contains(Local.phrase(phrase))
        if local==nil,let scene,device.control,
           let (kind,name)=enumerate ? (Kind.click,"") : Local.namedControl(phrase),
           device.valid(scene) {
            if kind == .click,SearchUI.requested(TargetHint(name).label) {
                if try await focusSearch(in:scene,command:command,requested:name) {
                    finish("已定位搜索框","本机",save:false)
                    return true
                }
                throw Problem("「"+scene.name+"」暂时没有显示可用的搜索框。")
            }
            if let target=try await locateControl(name,in:scene,enumerate:enumerate) {
                local=Action(action:kind,text:target.label,x:target.x,y:target.y)
            } else if enumerate {throw Problem("当前窗口没有可识别的按钮。")}
        }
        guard let local else {return false}
        guard let scene else {throw Problem("没有可用的输入窗口。请在指令中说明要操作的应用。")}
        let actions=plan ?? [local]
        for action in actions {try action.validate()}
        var result:String?
        for (index,action) in actions.enumerated() {
            if index>0 {
                // Newly opened find bars usually get focus within one run loop.
                let deadline=tick()+0.145
                repeat {
                    try await Task.sleep(for:.milliseconds(20))
                    if device.findReady(scene) {break}
                } while tick()<deadline
            }
            result=try await apply(action,scene,command)
            if let recent=QuickPlan.Scroll(action,scene) {scroll=recent}
        }
        if !enumerate,[.click,.doubleClick,.key].contains(actions.last?.action ?? .wait),
           device.control,let dialog=try? device.scene(),dialog.pid==scene.pid,
           device.hasDialog(dialog) {
            let options=try await locate("",in:dialog,ocr:false)
            if options.count>1 {
                let n=try await pick("请选择对话框中的操作",LocalOption.captions(options))
                let refreshed=try await locate("",in:dialog,ocr:false)
                guard let item=ChoiceBinding.control(options[n],options,refreshed) else {
                    return try await localAction("显示选项",in:dialog,command:command,start:start)
                }
                result=try await apply(Action(action:.click,text:item.label,x:item.x,y:item.y),dialog,command)
                    ?? "已选择「"+item.label+"」"
            }
        }
        let elapsed=millis(start)
        record(Timing(route:"本机",total:elapsed))
        if result==nil,actions.count==1,let a=actions.first,a.action == .click {
            let target=(a.text ?? "").trim
            result=NSLocalizedString("已完成单击",comment:"Click result")+(target.isEmpty ? "":" · "+target)
        }
        finish(result ?? "已完成"+actions.map{$0.summary}.joined(separator:"、"),"本机 · \(elapsed) ms",save:false)
        return true
    }
    // Operate only on the final utterance. Check the current window again.
    // Contextual turns and anything without a unique native target keep the
    // existing visual planner. Do not replay a click through the planner.
    private func directVoiceAction(_ command:String,_ token:UUID) async throws ->Bool {
        guard online.ear == .device,!online.ask,cloudContext==nil,
              currentVerdict?.think != true,!taskPaused,device.control,
              let scene=try? device.scene(),!scene.background,device.valid(scene) else {return false}
        let line=CommandsEN.normalize(Intent.clean(command))
        let start=tick(),epoch=takeover
        let action:Action
        if let a=QuickPlan.single(line,scene:scene,last:scroll) {
            action=a
        } else if let name=QuickPlan.button(line),let button=await device.singleButton(name,in:scene),
                  button.label.localizedCaseInsensitiveCompare(name) == .orderedSame {
            action=Action(action:.click,text:button.label,x:button.x,y:button.y)
        } else {return false}
        try checkedTurn(token)
        guard epoch==takeover,device.valid(scene),!taskPaused else {return false}
        let result=try await apply(action,scene,command)
        if let recent=QuickPlan.Scroll(action,scene) {scroll=recent}
        let ms=millis(start)
        record(Timing(route:"本机",total:ms))
        finish(result ?? "已执行"+action.summary,"本机 · \(ms) ms",save:false)
        return true
    }
    private func run(_ command:String,_ token:UUID,spoken:Bool=false) async throws {
        if !dialogue.awaitingBody,followUp==nil,try await personalCommand(command) {return}
        if online.enabled,followUp==nil,!dialogue.awaitingBody,cloudEligible(command) {
            if spoken,try await directVoiceAction(command,token) {return}
            try await onlineGoal(command,token)
            return
        }
        #if TRANSPORT_FIXTURES
        try await performGoal(command,token,interpret:false)
        #else
        defer {if token==current {moreSteps=false}}
        let trimmed=dialogue.awaitingBody || followUp != nil ? Intent.clean(command):CommandsEN.normalize(Intent.clean(command))
        let key=SpeechBoundary.key(trimmed)
        let free = !dialogue.awaitingBody && followUp==nil
        if free,["上次任务执行到哪了","刚才执行到哪了","上次任务进度","上次任务完成了吗"].contains(key) {
            finish(lastProgress?.summary ?? "还没有任务记录。","本机",save:false)
            return
        }
        let continuing=free && ["继续上次任务","重试这一步","继续刚才的操作"].contains(key)
        if continuing,resumePoint==nil {
            finish((lastProgress?.summary ?? "")+"没有可继续的步骤。","本机",save:false)
            return
        }
        let retry=continuing ? resumePoint:nil
        resumePoint=nil
        if let retry {
            if retry.scene.background,let input=retry.parts.first {
                if try await windowAction(input,resume:retry.scene,offset:retry.offset) {return}
                resumePoint=retry
                finish("未找到刚才的后台窗口。","本机",save:false)
                return
            }
            guard let live=try? device.scene(),live.pid==retry.scene.pid,live.bundle==retry.scene.bundle,
                  live.id==retry.scene.id,device.valid(live) else {
                resumePoint=retry
                finish("请回到原来的窗口再说「继续上次任务」。","本机",save:false)
                return
            }
            trace(.lookup,["method":"resumeStep","completed":String(retry.offset)])
            try await runSteps(retry.parts,offset:retry.offset,token:token)
            return
        }
        if !dialogue.awaitingBody,followUp==nil {
            if try await windowAction(trimmed) {return}
            if let condition=ScreenCondition(trimmed) {
                let branch=try await observe(condition)
                if let branch {try await run(branch,token)}
                else {finish("未看到「"+condition.label+"」，无需执行。","本机",save:false)}
                return
            }
        }
        if let old=dialogue.draft,old.body==nil,!dialogue.attempted,
           ["发消息","发个消息","发条消息","发送消息","发信息","发送"].contains(Dialogue.simplify(trimmed)) {
            dialogue.awaitingBody=true
            finish(old.recipient+"，要发什么？","本机",save:false)
            return
        }
        var tasks:[String]
        let pending=followUp
        followUp=nil
        if let pending,!Dialogue.isTask(command) {
            let payload=DirectMessage.unquote(command.trim)
            startStep(max(1,pending.offset),max(1,pending.offset)+pending.rest.count)
            moreSteps = !pending.rest.isEmpty
            if let scene=pending.window,!device.valid(scene) {
                throw Problem("原来的输入窗口已切换。")
            }
            switch pending.kind {
            case .input:
                guard let window=pending.window else {throw Problem("没有找到输入窗口。")}
                _=try await apply(.init(action:.type,value:payload),window,command)
                finish("已输入文字","本机",save:false)
            case .search,.web:
                let goal:DesktopGoal = pending.kind == .web ? .web(payload):.search(payload)
                try await complete(goal,scene:pending.window,command:command,start:tick())
            }
            if !pending.rest.isEmpty {checkpoint(.finished)}
            tasks=pending.rest
        } else {
            tasks=dialogue.awaitingBody || dialogue.draft?.body==nil && dialogue.draft != nil
                ? [command] : Intent.tasks(trimmed)
        }
        try await runSteps(tasks,offset:pending != nil && !Dialogue.isTask(command) ? (pending?.offset ?? 0):0,token:token)
        #endif
    }
    #if !TRANSPORT_FIXTURES
    private func runSteps(_ tasks:[String],offset:Int,token:UUID) async throws {
        for (index,part) in tasks.enumerated() {
            try Task.checkCancellation()
            if index>0 {try await Task.sleep(for:.milliseconds(28));status="第 \(index+offset+1) 步"}
            moreSteps=index+1<tasks.count
            remaining=Array(tasks.dropFirst(index))
            startStep(offset+index+1,offset+tasks.count)
            try await performGoal(part,token,interpret:true)
            try Task.checkCancellation()
            if followUp != nil {
                followUp?.rest=Array(tasks.dropFirst(index+1))
                followUp?.offset=offset+index+1
                return
            }
            if dialogue.awaitingBody || status=="待补充" {return}
            if index+1<tasks.count {checkpoint(.finished);reply=""}
        }
    }
    #endif
    private func performGoal(_ input:String,_ token:UUID,interpret:Bool) async throws {
        var raw=input
        #if !TRANSPORT_FIXTURES
        if !dialogue.awaitingBody || Action.messaging(input) {
            let expression=Intent.conversational(input)
            if expression != input {raw=expression}
        }
        #endif
        let start=tick()
        let front=try? device.scene()
        #if !TRANSPORT_FIXTURES
        let prior=lastAppTerm
        lastAppTerm=nil
        #endif
        if !dialogue.awaitingBody,let control=ContinuousCommand.parse(raw) {
            try await continuous(control,scene:front)
            return
        }
        #if !TRANSPORT_FIXTURES
        if !dialogue.awaitingBody,dialogue.draft==nil,let prior,
           let corrected=AppAlias.correction(raw),!corrected.isEmpty {
            let target=try await correctedApplication(corrected)
            try await activate(target,raw,openOnly:true)
            try Task.checkCancellation()
            saveAlias(AppAlias(heard:prior,name:target.name,bundle:target.bundle))
            lastAppTerm=prior
            dialogue.app=target
            finish("已记住「"+prior+"」对应「"+target.name+"」","本机",save:false)
            return
        }
        #endif
        var explicit=spokenApplication(raw)
        #if !TRANSPORT_FIXTURES
        if explicit==nil,!dialogue.awaitingBody,DesktopGoal.parse(raw)==nil,
           let slot=LaunchRequest.compound(raw) {
            var app=try await selectApplication(slot.name,localOnly:true)
            if app==nil {
                await device.refreshApplications()
                try Task.checkCancellation()
                app=AppAlias.application(slot.name,aliases:appAliases,lookup:device.bundleID(for:))
                if app==nil {app=try await selectApplication(slot.name,localOnly:false)}
            }
            if let app {explicit=LaunchRequest(name:app.name,bundle:app.bundle,followUp:slot.task)}
        }
        #endif
        if !dialogue.awaitingBody,explicit?.followUp.isEmpty != false {
            lastAppTerm=LaunchRequest.simpleName(raw)
        }
        #if !TRANSPORT_FIXTURES
        if let goal=DesktopGoal.parse(raw), explicit==nil, !dialogue.awaitingBody || Dialogue.isTask(raw) {
            dialogue.draft=nil;dialogue.awaitingBody=false
            try await complete(goal,scene:front,command:raw,start:start)
            return
        }
        #endif
        var foreground=front.flatMap { scene -> String? in
            if scene.bundle==DirectMessage.weChatID {return "微信"}
            if Dialogue.chatName(scene.name) {return scene.name}
            if scene.bundle==dialogue.app?.bundle,let name=dialogue.app?.name,Dialogue.chatName(name) {return name}
            return nil
        }
        #if !TRANSPORT_FIXTURES
        if explicit == nil,foreground==nil,let front,
           Dialogue.split(raw,allowShort:false) != nil || raw.hasPrefix("发消息说") || raw.hasPrefix("回复说") {
            if let matched=LaunchRequest.chatNames.first(where:{device.bundleID(for:$0)==front.bundle}) {
                foreground=matched
            } else if await device.hasChat(in:front),device.valid(front) {
                foreground=front.name
            }
            try Task.checkCancellation()
        }
        #endif
    #if TRANSPORT_FIXTURES
        let lastChat=Dialogue.channel(dialogue.app,lookup:device.bundleID(for:))
        let pending=dialogue.attempted ? nil : dialogue.draft
    #endif
        var candidate=dialogue
        var heard=raw
        #if !TRANSPORT_FIXTURES
        if let explicit,!explicit.followUp.isEmpty {
            heard=Intent.inApplication(explicit.followUp)
        }
        #endif
        let stated=explicit.map{LaunchRequest(name:$0.name,bundle:$0.bundle,followUp:heard==raw ? $0.followUp:heard)}
        let prepared=candidate.prepare(raw,explicit:stated,foreground:foreground,lookup:device.bundleID(for:))
    #if TRANSPORT_FIXTURES
        var decision=prepared
        var requestKey:(UUID,String)?
        let positional=candidate.draft?.position != nil && candidate.draft?.body != nil
        let exactPosition=positional && !raw.contains("是什么意思") && !raw.contains("怎么操作") &&
            !raw.contains("能不能") && !raw.contains("是不是") && !raw.contains("要不要") &&
            !raw.hasSuffix("？") && !raw.hasSuffix("?")
        if let config=profile,!(useLocal && exactPosition),MessageIntent.needed(raw,explicit:explicit,local:decision,inChat:lastChat != nil || foreground != nil) {
            status="理解指令"
            let packet=MessageIntent.packet(raw,app:explicit?.name,last:lastChat,front:foreground,draft:candidate.draft,pending:pending)
            let secret=try device.secret(config.id)
            requestKey=(config.id,secret)
            let out=try await Transport.shared.send(config,key:secret,input:packet)
            try Task.checkCancellation()
            record(Timing(route:"理解指令",modelID:config.id,first:out.first,inference:out.elapsed,total:out.elapsed))
            if let plan=MessageIntent.read(out.text) {
                if plan.intent=="answer",let answer=plan.answer?.trim,!answer.isEmpty {
                    presentReply(answer,step:.init(action:"answer"),scene:nil);finish(answer,"已回答")
                    return
                }
                if plan.intent=="other" {
                    decision=nil;candidate.draft=nil
                } else if let note=plan.draft(request:raw,local:candidate.draft,pending:pending,channel:explicit?.name ?? lastChat ?? foreground) {
                    var interpreted=candidate
                    if let result=interpreted.bind(note) {candidate=interpreted;decision=result}
                }
            }
        }
    #else
        var decision=prepared
        if online.enabled,let profile=online.connection,prepared==nil,Action.messaging(raw),!dialogue.awaitingBody {
            let last=Dialogue.channel(dialogue.app,lookup:device.bundleID(for:))
            let packet=MessageIntent.packet(raw,app:explicit?.name,last:last,front:foreground,draft:candidate.draft,pending:dialogue.draft)
            let out=try await onlineRead(packet,profile)
            if let plan=MessageIntent.read(out.text) {
                if plan.intent=="answer",let answer=plan.answer {presentReply(answer,step:.init(action:"answer"),scene:nil);finish(answer,"在线");return}
                if let note=plan.draft(request:raw,local:candidate.draft,pending:dialogue.draft,channel:explicit?.name ?? last ?? foreground) {
                    decision=candidate.bind(note)
                }
            }
        }
    #endif
        dialogue=candidate
        var command=raw
        switch decision {
        case .answer(let answer):
            presentReply(answer,step:.init(action:"answer"),scene:nil)
            finish(answer,"本机",save:false)
            return
        case .command(let full):
            #if !TRANSPORT_FIXTURES
            if let note=candidate.draft,note.body != nil {
                try await deliver(note,command:full)
                return
            }
            #endif
            command=full
            prompt=full
        case nil:break
        }
        let bare = command.trimmingCharacters(in:CharacterSet(charactersIn:"。！？!?"))
        if ["清除标注","取消标注","清空标注"].contains(bare) {status = "已清除";return}
        if Local.marker.contains(bare) {
            let p = Desktop.mouse
            moveAside(p)
            device.draw(Action(action:.point,text:"鼠标在这里",x:0,y:0),frame:CGRect(origin:p,size:CGSize(width:2,height:2)),hold:false)
            let n = millis(start)
            record(Timing(route:"本机标注",total:n));status = "本机标注 · \(n) ms";return
        }
        if let term = Reader.query(command) {
            guard !term.isEmpty || !command.hasPrefix("本机查找") else {throw Problem("请在「本机查找」后输入文字。")}
            let target = try device.scene()
            status = "本机文字识别中"
            let image = try await device.grab(target,maxEdge:1600)
            let captured = millis(start)
            try Task.checkCancellation()
            let frame=contactWords.enabled ? target.frame:nil
            let scan=try await device.scan(image,in:target)
            let result = try await Task.detached(priority:.userInitiated) {try Reader.recognize(scan,term,rosterFrame:frame)}.value
            await learnScreenTitles(result.contactTitles,in:target)
            try Task.checkCancellation()
            guard device.valid(target) else {throw Problem("窗口已切换，未显示识别结果。")}
            if result.options.count>1 {
                let n=try await pick("标记哪一处？",LocalOption.captions(result.options))
                let item=result.options[n]
                guard device.valid(target) else {throw Problem("窗口已切换。")}
                let mark=Action(action:.point,text:term,x:item.x,y:item.y)
                moveAside(mark.point(target.frame));device.draw(mark,frame:target.frame,hold:false)
            } else if let mark=result.mark {moveAside(mark.point(target.frame));device.draw(mark,frame:target.frame,hold:false)}
            let total = millis(start)
            record(Timing(route:"本机文字识别",capture:captured,imageKB:image.count/1024,total:total))
            finish(result.text,"本机文字识别 · \(total) ms",save:false)
            return
        }
        var target:LaunchRequest?
        var steps=[String]()
        if let page=SystemPage.parse(command,inside:front?.systemSettings==true) {
            status="打开系统设置 · "+page.title
            try device.showSettings(page)
            try await waitForWindow(LaunchRequest(name:"系统设置",bundle:SystemPage.bundle,followUp:""))
            dialogue.app=LaunchRequest(name:"系统设置",bundle:SystemPage.bundle,followUp:"")
            finish("已打开系统设置，已请求显示「"+page.title+"」。","本机",save:false)
            return
        }
        // Resolve a named launch before looking for a control in an unrelated window.
        if explicit==nil,useLocal,try await localAction(command,in:front,command:command,start:start) {return}
        #if !TRANSPORT_FIXTURES
        if explicit==nil,let front,try await screenGoal(raw,scene:front,command:command,start:start) {return}
        #endif
        let route:Route
        if command==raw,let explicit {route = .application(explicit)}
        else if let resolved=try await resolve(command) {route=resolved}
        else {return}
        try Task.checkCancellation()
        var textOnly=false
        switch route {
        case .application(let launch):
            try await activate(launch,command,openOnly:launch.followUp.isEmpty)
            try Task.checkCancellation()
            if let selected=selectedAlias,selected.bundle==launch.bundle {
                saveAlias(selected);selectedAlias=nil
            }
            dialogue.app=LaunchRequest(name:launch.name,bundle:launch.bundle,followUp:"")
            if launch.followUp.isEmpty {
                // WeChat also uses “进入微信” as a button on its welcome screen.
                if launch.bundle==DirectMessage.weChatID,front?.bundle==launch.bundle,
                   Local.namedControl(command)?.1=="进入微信",useLocal,
                   let active=try? device.scene(),active.bundle==launch.bundle,
                   try await localAction(command,in:active,command:command,start:start) {return}
                finish("已打开"+launch.name,"本机",save:false)
                return
            }
            if useLocal,let active=try? device.scene(),active.bundle==launch.bundle,
               try await localAction(Intent.common(launch.followUp),in:active,command:command,start:start) {return}
            target=launch
            steps.append("已打开"+launch.name+"，请继续其余任务。")
        case .foreground:
            if let active=try? device.scene(){
                target=LaunchRequest(name:active.name,bundle:active.bundle,followUp:command)
            } else {throw Problem("没有可操作的前台应用，请在指令中指定应用名称。")}
        case .answer:textOnly=true
        case .conversation,.infer:throw Problem("未能确定目标应用。")
        }
        var delivery:Delivery?
        if let target,let note=DirectMessage.parse(target.followUp) {
            guard device.control else {throw Problem("请先在系统设置中允许轻指使用辅助功能。")}
            dialogue.draft=Dialogue.Draft(channel:target.name,recipient:note.recipient,body:note.body,isGroup:note.isGroup,position:note.position)
            dialogue.attempted=false
            delivery=Delivery(message:note,bundle:target.bundle)
        }
        #if TRANSPORT_FIXTURES
        let limit=textOnly ? 1 : min(30,max(1,prefs.integer(forKey:"limit")))
        var boundPID:pid_t?
        var allowed:pid_t?,previous:Action?
        var repeatCount = 0
        let instructions = prefs.string(forKey:"instructions") ?? ""
        for i in 1...limit {
            try Task.checkCancellation()
            var metric = Timing()
            var scene:Scene?,image:Data?
            var begun = tick()
            if !textOnly {
                let s = try device.scene()
                if let target,s.bundle != target.bundle {
                    throw Problem("前台应用已改变。请切回「\(target.name)」后重试，未共享其他应用的画面。")
                }
                try delivery?.checkWindow(s)
                if let pid=boundPID,pid != s.pid {throw Problem("目标进程发生变化，任务已停止。")}
                boundPID=s.pid
                scene=s
                if let flow=delivery,s.bundle==DirectMessage.weChatID,useLocal {
                    status=flow.message.position.flatMap { flow.stage == .list ? $0.instruction : nil } ?? flow.stage.title
                    if let local=try await readyObservation(flow,in:s) {
                        try Task.checkCancellation()
                        let elapsed=millis(begun)
                        record(Timing(route:"微信 · 本机",total:elapsed))
                        delivery=try await advance(flow,local,s,info:"本机 · \(elapsed) ms")
                        if delivery==nil {return}
                        continue
                    }
                    try Task.checkCancellation()
                }
                guard device.screen else {throw Problem("请在系统设置中允许轻指录制屏幕，随后重新打开轻指。")}
            }
            guard var config=profile else {throw Problem("这一步需要视觉或文字模型。请在设置中接入模型。")}
            let key:String
            if let requestKey,requestKey.0==config.id {key=requestKey.1}
            else {key=try device.secret(config.id);requestKey=(config.id,key)}
            _ = try config.endpoint()
            metric=Timing(route:config.display,modelID:config.id)
            if let s=scene {
                if allowed != s.pid {
                    if !config.approved {
                        let detail="将「\(s.name)」窗口与指令发送到 \(config.host) 的 \(config.model)。仅截取执行任务所需的应用窗口。"
                        try await ask("允许共享应用画面吗？",detail,"允许共享",offerRemember:true)
                        guard device.valid(s) else {throw Problem("窗口已切换，请再试一次。")}
                        if rememberSharing {
                            config.approved=true
                            if let index=profiles.firstIndex(where:{$0.id==config.id}) {profiles[index]=config}
                            prefs.set(try? JSONEncoder().encode(profiles),forKey:"models")
                        }
                    }
                    allowed=s.pid
                }
                status = "读取\(s.name) · \(i)/\(limit)"
                begun = tick()
                image = try await device.grab(s,maxEdge:prefs.integer(forKey:"maxEdge"))
                try Task.checkCancellation()
                guard device.valid(s) else {throw Problem("画面已切换，未发送截图。")}
                metric.capture = millis(begun);metric.imageKB = (image?.count ?? 0)/1024
            }
            if let flow=delivery,flow.stage == .list {status=flow.message.position?.instruction ?? flow.stage.title}
            else if let flow=delivery,flow.stage == .contact,flow.isGroup {status="匹配群聊"}
            else {status=delivery?.stage.title ?? "处理中"}
            let packet:ContextPacket
            if let delivery,let image,let scene {
                packet=delivery.packet(image:image,scene:scene)
            } else {
                packet=Brain.context(task:command,instructions:instructions,memory:memory,steps:steps,scene:scene?.summary ?? "",image:image)
            }
            let out = try await Transport.shared.send(config,key:key,input:packet) { [weak self] text,first in
                if packet.instructions.hasPrefix("You are LightCue") {await self?.partial(text,first,token)}
            }
            try Task.checkCancellation()
            metric.first = out.first;metric.inference = out.elapsed;metric.total = millis(begun); record(metric)
            let info = "首字 \(metric.first) ms · 本轮 \(metric.total) ms"
            if textOnly {finish(out.text,info);return}
            if let flow=delivery,let scene {
                delivery=try await advance(flow,Delivery.Observation.decode(out.text),scene,info:info)
                if delivery==nil {return}
                continue
            }
            let a = try Action.parse(out.text)
            if [.answer,.done,.ask].contains(a.action) {finish(a.text ?? "",info);return}
            guard let scene,device.valid(scene) else {throw Problem("目标窗口已有变化，未执行操作。")}
            if previous?.action == a.action && previous?.value == a.value && previous?.x == a.x && previous?.y == a.y {
                repeatCount += 1
                if repeatCount >= (a.action == .scroll || a.action == .wait ? 3 : 1) {throw Problem("模型重复请求同一操作，已暂停。请核对页面后再继续。")}
            } else {repeatCount=0}
            previous = a
            var next:LaunchRequest?
            if a.action == .open {
                guard let name=a.value else {throw Problem("缺少应用名。")}
                let bundle=try await findApplication(name)
                guard device.valid(scene) else {throw Problem("目标窗口已有变化，未执行操作。")}
                guard bundle != scene.bundle else {throw Problem("目标应用已在前台，模型重复要求打开，已停止。")}
                next=LaunchRequest(name:name,bundle:bundle,followUp:command)
            }
            if let end = try await apply(a,scene,command) {finish(end,info);return}
            try Task.checkCancellation()
            steps.append(a.action == .type ? "输入文本完成" : a.summary)
            status = steps.last ?? "处理中"
            if i == limit {finish("已达到本次 \(limit) 步上限。请检查结果后继续。",info);return}
            if let next {
                target=next;boundPID=nil
                try await waitForWindow(next)
                continue
            }
            let wait = a.action == .wait ? 720 : max(120,prefs.integer(forKey:"delay"))
            try await Task.sleep(for:.milliseconds(wait))
        }
        #else
        if let delivery {try await runOfflineDelivery(delivery)}
        else if online.enabled {try await onlineGoal(command,token)}
        else if let explicit,let scene=try? device.scene(),try await screenGoal(explicit.followUp,scene:scene,command:command,start:start) {return}
        else if interpret,Intent.needsPlanner(raw),LocalPlanner.file != nil {
            status="正在理解指令"
            let result=try await withTaskCancellationHandler(operation:{
                try await LocalPlanner.shared.interpret(raw)
            },onCancel:{lc_cancel_plan()})
            try Task.checkCancellation()
            if let result,result != raw {
                try await performGoal(result,token,interpret:false)
            } else {finish("我听到「"+input.clipped(72)+"」。你想让我做什么？","待补充",save:false)}
        } else if let (_,name)=Local.namedControl(explicit?.followUp ?? raw) {
            throw Problem("当前窗口里没有找到「"+name+"」。")
        } else {
            finish("我听到「"+input.clipped(72)+"」。你想让我做什么？","待补充",save:false)
        }
        #endif
    }
    #if TRANSPORT_FIXTURES
    private func partial(_ raw:String,_ first:Int,_ id:UUID) {
        guard id == current else {return}
        let s = raw.trim
        if s.hasPrefix("{") || s.hasPrefix("`") {status = "定位中 · 首字 \(first) ms"}
        else {reply = raw;status = "回答中 · 首字 \(first) ms"}
    }
    #endif
    func apply(_ a:Action,_ s:Scene,_ command:String) async throws -> String? {
        try a.validate()
        trace(.action,["kind":a.action.rawValue,"bundle":s.bundle])
        if a.action != .open {
            guard device.valid(s) else {throw Problem("目标窗口已切换。")}
        }
        if a.action.marking {
            moveAside(a.point(s.frame));device.draw(a,frame:s.frame,hold:false)
            return a.text ?? a.summary
        }
        if a.action == .wait {return nil}
        guard a.action.acts else {return a.text ?? a.summary}
        guard a.action == .open || device.control else {throw Problem("需要辅助功能权限才能操作。请点齿轮进入「权限」。")}
        let p = a.point(s.frame)
        let label = a.action.positioned && a.action != .scroll && a.action != .move ? device.name(p) : ""
        try Task.checkCancellation()
        status = "正在\(a.action.label)"
        beforeInput()
        defer {afterInput()}
        // Input.run verifies the real receiver and already handles a disappearing HUD.
        if a.action.positioned {await Task.yield()}
        try Task.checkCancellation()
        if a.action == .click && !label.isEmpty && device.name(p) != label {throw Problem("控件已变化，未点击。")}
        stepActed=true
        try await device.perform(a,in:s)
        trace(.applied,["kind":a.action.rawValue])
        return nil
    }
    // Never turn a position into a contact search. Use the typed draft all the
    // way to the delivery checks instead of parsing a formatted sentence twice.
    private func deliver(_ proposed:Dialogue.Draft,command:String) async throws {
        guard var body=proposed.body else {return}
        let candidates=Intent.bodyOptions(body)
        if !candidates.isEmpty {
            body=candidates[try await pick("你说的是哪一句？",candidates)]
        }
        let app:LaunchRequest
        if let channel=proposed.channel {
            if let current=try? device.scene(),current.name.caseInsensitiveCompare(channel) == .orderedSame,device.valid(current) {
                app=LaunchRequest(name:channel,bundle:current.bundle,followUp:"")
            } else {
                let id=try await findApplication(channel)
                app=LaunchRequest(name:channel,bundle:id,followUp:"")
            }
        } else if case .application(let target)=try await resolve(command) {
            app=LaunchRequest(name:target.name,bundle:target.bundle,followUp:"")
        } else {throw Problem("没有找到聊天应用。")}
        try Task.checkCancellation()
        let message=DirectMessage(recipient:proposed.recipient,body:body,isGroup:proposed.isGroup,position:proposed.position)
        var flow=Delivery(message:message,bundle:app.bundle)
        flow.expandSearchTerms()
        trace(.delivery,["bundle":app.bundle,"target":message.position==nil ? (message.isGroup ? "group":"name"):"position",
                         "position":message.position?.index.map(String.init) ?? ""])
        prompt="给"+proposed.recipient+"发消息「"+body+"」"
        guard device.control else {throw Problem("请先在系统设置中允许轻指使用辅助功能。")}
        if online.enabled,online.ask {try await ask("确认操作",prompt,"确认")}
        try await activate(app,command)
        try Task.checkCancellation()
        dialogue.app=app
        dialogue.draft=proposed
        dialogue.draft?.channel=app.name
        dialogue.draft?.body=body
        dialogue.attempted=false
        if let scene=try? device.scene(),scene.bundle==app.bundle {
            device.watch(scene,message.position==nil ? .text(2200):.feedback)
        }
        if message.position==nil {
            let scene=try device.scene()
            try flow.checkWindow(scene)
            status="识别当前窗口"
            let rows=await device.visiblePeople(flow,in:scene)
            if device.valid(scene) {device.watch(scene,.feedback)}
            try Task.checkCancellation()
            if scene.bundle==flow.bundle,device.valid(scene) {
                learnContacts(rows.map(\.name))
            }
            let matcher=SpokenMatch(message.recipient)
            let ordered=rows.sorted{$0.rect.minY<$1.rect.minY}
            let eligible=ordered.filter{$0.group == nil || $0.group == message.isGroup}
            let ranking=matcher.ranking(eligible,phonetic:!message.isGroup) {
                message.isGroup ? NameSearch.groupTitle($0.name) : $0.name
            }
            var ranked=ranking.hits
            if ranked.contains(where:{$0.score==1}) {
                ranked.removeAll{$0.score<1 && (message.isGroup || !NameSearch.soundsLike(message.recipient,$0.row.name))}
            }
            let hits=ranked.map{$0.row}
            var lookup=device.chatRead
            lookup["method"]="window"
            lookup["rows"]=String(rows.count)
            lookup["hits"]=String(hits.count)
            lookup["threshold"]=String(Int(SpokenMatch.minimum*100))
            lookup["bestPercent"]=String(Int(ranking.best*100))
            lookup["next"]=hits.isEmpty ? "search":"visible"
            trace(.lookup,lookup)
            if !hits.isEmpty {
                func listIndex(_ candidate:ChatSurface.Row)->Int {
                    Set(ordered.filter{!$0.currentThread && $0.rect.minY<candidate.rect.minY}.map{$0.rect.minY}).count+1
                }
                let ambiguous=hits.count>1 || matcher.score(hits[0].name)<SpokenMatch.minimum
                let labels=ranked.map{item -> String in
                    if item.row.currentThread {return item.row.name+" · 当前会话"}
                    let number=listIndex(item.row)
                    return item.row.name+" · 列表第\(number)行"
                }
                let index=try await pick("你要发给谁？",labels,always:ambiguous)
                let chosen=hits[index]
                guard device.valid(scene) else {throw Problem("会话窗口已切换。")}
                flow.selectVisible(chosen)
                if ambiguous {flow.choiceNumber=index+1}
                let row=chosen.currentThread ? "current":String(listIndex(chosen))
                trace(.selected,["number":String(index+1),"row":row,"method":chosen.currentThread ? "header":"sidebar",
                                 "match":chosen.name==message.recipient ? "exact":(NameSearch.soundsLike(message.recipient,chosen.name) ? "phonetic":"similar"),
                                 "percent":String(Int(ranked[index].score*100))])
                flow.canRelocate=Set(ordered.filter{$0.name==chosen.name}.map{$0.rect.midY}).count==1
                flow.chatID=scene.id;flow.chatPID=scene.pid
                dialogue.draft?.recipient=chosen.name
                prompt="给"+chosen.name+"发消息「"+body+"」"
            }
        }
        try await runOfflineDelivery(flow)
    }
    private func runOfflineDelivery(_ initial:Delivery) async throws {
        let begin=tick()
        var flow=initial
        // The first window can become active before its AX children exist.
        if flow.stage == .list {flow.settleUntil=tick()+(flow.visibleChoice == nil ? 2.2 : 0.28)}
        if flow.stage == .search {flow.settleUntil=tick()+0.23}
        if flow.stage == .editor {flow.settleUntil=tick()+0.40}
        let channel=(try? device.scene().name) ?? "会话"
        var completed=false
        var retried=false
        defer {
            let choice=flow.choiceNumber.map{" · 候选第"+String($0)+"项"} ?? ""
            let recovery=flow.lookupName != nil ? " · 按所选名称查找":(retried ? " · 重新定位":"")
            let phase=completed ? "已核实":(Task.isCancelled ? "已取消":flow.stage.title)
            record(Timing(route:channel+" · 本机"+choice+recovery+" · "+phase,total:millis(begin)))
        }
        var lastListState:(state:String,row:ChatSurface.Row?)?
        while true {
            try Task.checkCancellation()
            status=flow.stage.title
            let scene=try device.scene()
            try flow.checkWindow(scene)
            guard device.valid(scene) else {throw Problem("目标窗口已变化，停止操作。")}
            // Reacquire once on a missing or stale hit. Never replay a send.
            for attempt in 0...1 {
                do {
                    if attempt==1 {
                        retried=true
                        if flow.stage == .list,flow.visibleChoice != nil {flow.preferVisual=true}
                        status="重新定位"+flow.stage.title
                        try await device.waitForView(scene,flow.stage == .verify ? 160 : 65)
                    }
                    let readStart=tick()
                    var observed=try await readyObservation(flow,in:scene)
                    if flow.stage == .search,attempt==1,observed?.empty==nil {
                        _=try await focusSearch(in:scene,command:prompt,chat:true)
                        flow.settleUntil=tick()+0.68
                        observed=try await readyObservation(flow,in:scene)
                    }
                    var details=device.chatRead
                    details["stage"]=flow.stage.rawValue
                    details["attempt"]=String(attempt+1)
                    details["source"]=observed==nil ? "none":(observed?.visual==true ? "ocr":"ax")
                    details["ready"]=String(observed.map{flow.stage == .list ? true:flow.isReady($0)} ?? false)
                    details["ms"]=String(millis(readStart))
                    if let rows=observed?.rows {details["rows"]=String(rows.count)}
                    trace(.observe,details)
                    guard var sample=observed else {throw UnconfirmedTarget()}
                    if flow.stage == .search && sample.empty==nil {throw UnconfirmedTarget()}
                    if flow.stage == .contact,flow.searchChoice != nil,!sample.localRows {throw UnconfirmedTarget()}
                    if flow.stage == .contact,sample.localRows {
                        let rows=(sample.rows ?? []).filter{row in
                            flow.matchesChoice(row) && (flow.isGroup ? row.group==true && row.direct != true : row.direct==true && row.group != true)
                        }
                        let matcher=SpokenMatch(flow.recipient)
                        var ranked=matcher.ranked(rows,phonetic:!flow.isGroup,title:{flow.isGroup ? NameSearch.groupTitle($0.name) : $0.name})
                        if ranked.contains(where:{$0.score==1}) {
                            ranked.removeAll{$0.score<1 && (flow.isGroup || !NameSearch.soundsLike(flow.recipient,$0.row.name))}
                        }
                        if !ranked.isEmpty {
                            let matches=ranked.map{$0.row}
                            let needPick=matches.count>1 || matcher.score(matches[0].name)<SpokenMatch.minimum
                            let chosen:Delivery.Candidate
                            if let selected=flow.searchChoice {
                                guard let row=selected.rebind(sample.rows ?? []) else {throw UnconfirmedTarget()}
                                chosen=row
                            } else {
                                let idx=try await pick("发给哪一个？",matches.enumerated().map{n,row in
                                    row.name + (row.group==true ? " · 群聊" : " · 联系人") + " · 第\(n+1)个匹配"
                                },always:needPick)
                                let binding=Delivery.SearchChoice(chosen:matches[idx],rows:sample.rows ?? [])
                                flow.searchChoice=binding
                                flow.chatID=scene.id;flow.chatPID=scene.pid
                                if needPick {
                                    flow.choiceNumber=idx+1
                                    guard let fresh=await device.observe(flow,in:scene),fresh.localRows,
                                          let row=binding.rebind(fresh.rows ?? []) else {throw UnconfirmedTarget()}
                                    sample=fresh
                                    chosen=row
                                } else {chosen=matches[idx]}
                                trace(.selected,["number":String(idx+1),"method":"search","hits":String(matches.count),
                                                 "preserved":String(flow.lookupName != nil),"relocated":String(chosen != matches[idx])])
                            }
                            flow.chooseContact(chosen)
                            dialogue.draft?.recipient=chosen.name
                            sample.rows=[chosen]
                        } else if flow.searchChoice != nil {
                            throw UnconfirmedTarget()
                        }
                    }
                    try Task.checkCancellation()
                    // A list with no scroll progress has no further target to visit.
                    if flow.stage == .list && ["belowTop","searchOpen"].contains(sample.state) {
                        if let prior=lastListState,prior.state==sample.state,prior.row==sample.topProbe {
                            // Give delayed UI updates a fresh observation before reporting the unchanged list.
                            if attempt==0 {throw UnconfirmedTarget()}
                            throw Problem(sample.state=="searchOpen" ? "搜索框仍然打开，未显示会话列表。" : "会话列表没有滚动，未找到指定位置。")
                        }
                        lastListState=(sample.state,sample.topProbe)
                    }
                    do {
                        guard let next=try await advance(flow,sample,scene,info:"本机 · \(millis(begin)) ms") else {
                            completed=true
                            return
                        }
                        flow=next
                    } catch let miss as UnconfirmedTarget {
                        flow.pinPosition(sample,in:scene)
                        throw miss
                    }
                    break
                } catch let miss as UnconfirmedTarget {
                    trace(.miss,["stage":flow.stage.rawValue,"attempt":String(attempt+1),"site":miss.site,
                                 "dispatched":String(dispatched)])
                    if attempt==1 || dispatched {
                        if !dispatched,flow.searchSelectedName() {
                            // Retry lookup only before any editor input. The same app,
                            // window, candidate spelling and payload travel together.
                            trace(.lookup,["method":"exactSelected","reason":"stale"])
                            status="按已选名称查找"
                            flow.settleUntil=tick()+0.23
                            break
                        }
                        if flow.stage == .list {
                            if !device.screen {throw Problem("「"+scene.name+"」没有提供会话列表。请在系统设置中允许轻指录屏，以便本机识别。")}
                            throw Problem("还没在「"+scene.name+"」识别到对应会话，消息未发送。")
                        }
                        if flow.stage == .search {throw Problem("「"+scene.name+"」还没有显示联系人搜索框，未输入姓名。")}
                        throw Problem(scene.name+" · "+flow.stage.title+"未能核实，已停止。")
                    }
                }
            }
        }
    }
    private func readyObservation(_ flow:Delivery,in scene:Scene) async throws ->Delivery.Observation? {
        var sample=await device.observe(flow,in:scene)
        try Task.checkCancellation()
        // A stale header or draft shortly after switching tabs is not an
        // observation of the new conversation. Poll until ready, not forever.
        while tick()<flow.settleUntil && [.list,.search,.editor,.dispatch,.contact,.verify].contains(flow.stage) {
            if let o=sample {
                if flow.stage == .list || (flow.stage == .verify && flow.verifies(o) && flow.isReady(o)) {break}
                if flow.stage != .verify,flow.stage != .search || o.empty != nil,flow.isReady(o),flow.stage != .contact || !flow.localMatches(o.rows ?? []).isEmpty {break}
            }
            try await device.waitForView(scene,flow.stage == .list ? 85 : 36)
            guard device.valid(scene) else {throw Problem("目标窗口已变化，停止操作。")}
            sample=await device.observe(flow,in:scene)
            try Task.checkCancellation()
        }
        let needsVision=sample.map{flow.stage != .list && !flow.isReady($0)} ?? true
        if online.enabled,device.screen,device.valid(scene),needsVision {
            if let observed=try await onlineObservation(flow,scene) {sample=observed}
        }
        if let sample,!sample.contactTitles.isEmpty,scene.bundle==flow.bundle,device.valid(scene) {
            learnContacts(sample.contactTitles)
        }
        return sample
    }
    // Both the local reader and the test fixtures use the same draft and receipt checks.
    private func advance(_ original:Delivery,_ observation:Delivery.Observation,_ scene:Scene,info:String) async throws -> Delivery? {
        var flow=original
        guard device.valid(scene) else {throw Problem("窗口已切换，已停止。")}
        switch try flow.evaluate(observation,scene:scene) {
        case .finished:
            trace(.receipt,["result":"verified","evidence":observation.evidence==nil ? "client":"outgoing"])
            checkpoint(.verifiedSend)
            dispatched=false
            finish("已在「"+scene.name+"」看到发给"+flow.recipient+"的消息。",info)
            return nil
        case .wait:flow.waits+=1
        case .retrySearch:
            flow.queryIndex+=1;flow.stage = .search;flow.waits=0
        case .actions(let actions,let next):
            if flow.stage == .editor || flow.stage == .list || flow.stage == .contact {flow.chatID=scene.id;flow.chatPID=scene.pid}
            try await runMessageActions(actions,flow:flow,scene:scene)
            flow.stage=next;flow.waits=0
        }
        let delay:Int
        #if TRANSPORT_FIXTURES
        delay=prefs.integer(forKey:"delay")
        #else
        delay=flow.stage == .contact || flow.stage == .verify ? 1050:650
        #endif
        if useLocal && flow.waits==0 {
            // Probe changes early. Only use a ready observation. Slower windows
            // retain the full settling budget before a visual fallback.
            let now=tick()
            let initial:Int
            switch flow.stage {
            case .editor,.dispatch: initial=10
            case .list: initial=32
            case .contact,.verify: initial=24
            case .search: initial=18
            }
            flow.settleUntil=now+Double(max(150,delay))/1000
            try await device.waitForView(scene,initial)
        } else {
            let pause = flow.waits>0 || flow.stage == .contact || flow.stage == .verify ? 480 : 230
            try await Task.sleep(for:.milliseconds(max(pause,delay)))
        }
        return flow
    }
    private func runMessageActions(_ actions:[Action],flow:Delivery,scene:Scene) async throws {
        try Task.checkCancellation()
        beforeInput()
        defer {afterInput()}
        await Task.yield()
        for (index,action) in actions.enumerated() {
            try Task.checkCancellation()
            try action.validate()
            guard device.valid(scene) else {throw Problem("目标窗口已变化，停止操作。")}
            trace(.action,["stage":flow.stage.rawValue,"kind":action.action.rawValue])
            if useLocal || flow.bundle==DirectMessage.weChatID {
                let focused=try await device.prepareChat(action,flow:flow,in:scene)
                try Task.checkCancellation()
                if focused && action.action == .click {
                    trace(.applied,["stage":flow.stage.rawValue,"kind":"focus"])
                    continue
                }
            }
            if flow.stage == .editor,action.action == .type,let value=device.editorText(scene.pid),!value.isEmpty {
                throw Problem("检测到已有内容，已保留草稿。")
            }
            if flow.stage == .dispatch {
                guard !dispatched else {throw Problem("已经尝试发送。")}
                if let value=device.editorText(scene.pid),value != flow.message.body {
                    throw Problem("输入框内容发生变化，未发送。")
                }
                dispatched=true
                checkpoint(.attemptingSend)
                journal?.flush()
                dialogue.attempted=true
                dialogue.draft?.body=nil
            }
            stepActed=true
            if useLocal || flow.bundle==DirectMessage.weChatID {try await device.performChat(action,flow:flow,in:scene)}
            else {try await device.perform(action,in:scene)}
            trace(.applied,["stage":flow.stage.rawValue,"kind":action.action.rawValue])
            if index+1<actions.count {
                if useLocal || flow.bundle==DirectMessage.weChatID,action.action == .click {
                    let deadline=tick()+0.135
                    repeat {
                        try await Task.sleep(for:.milliseconds(16))
                        if device.editorText(scene.pid) != nil {break}
                    } while tick()<deadline
                } else {try await Task.sleep(for:.milliseconds(135))}
            }
        }
    }
}

// One owner for window switches, live observations, voice choices and input.
// Completed actions are never replayed when an observation has to be refreshed.
private extension Pilot {
    // Find a field, or expand one search affordance and look again. Never
    // enter a query in this phase, so observing a slow transition is idempotent.
    func focusSearch(in scene:Scene,command:String,requested:String="搜索框",chat:Bool=false) async throws ->Bool {
        let hint=TargetHint(requested)
        func valid() throws {
            try Task.checkCancellation()
            guard device.valid(scene) else {throw Problem("窗口已切换。")}
        }
        func choose(_ options:[LocalOption],buttons:Bool=false) async throws ->LocalOption? {
            if options.isEmpty {return nil}
            if let known=hint.select(options) {return known}
            if hint.position != nil && !buttons {return nil}
            if options.count==1 {return options[0]}
            var items=options
            while !items.isEmpty {
                let n=try await pick(buttons ? "打开哪个搜索入口？":"在哪个搜索框输入？",LocalOption.captions(items),always:true)
                try valid()
                let fresh=await device.searchPanel(in:scene)
                let observed=buttons ? fresh.buttons:fresh.fields
                if let target=ChoiceBinding.control(items[n],items,observed) {return target}
                items=observed
            }
            return nil
        }
        func click(_ option:LocalOption) async throws {
            try valid()
            _=try await apply(.init(action:.click,text:option.label,x:option.x,y:option.y),scene,command)
        }
        try valid()
        if device.feed?.running != true {device.watch(scene,.text(1600))}
        status="正在查找搜索入口"
        var panel=await device.searchPanel(in:scene)
        if panel.fields.isEmpty && panel.buttons.isEmpty {
            try await device.waitForView(scene,65)
            try valid()
            panel=await device.searchPanel(in:scene)
        }
        trace(.lookup,["method":"searchPanel","fields":String(panel.fields.count),"buttons":String(panel.buttons.count),"bundle":scene.bundle])
        if let field=try await choose(panel.fields) {
            if !chat {try await click(field)}
            return true
        }
        if !panel.fields.isEmpty {return false}
        let web=device.isBrowser(scene.bundle) || scene.bundle==device.bundleID(for:"浏览器")
        if let entry=try await choose(panel.buttons,buttons:true) {
            try await click(entry)
        } else if hint.position==nil && device.findReady(scene) {
            return true
        } else if !web {
            try valid()
            _=try await apply(.init(action:.key,value:"cmd+f"),scene,command)
        } else if !device.screen {return false}
        let deadline=tick()+(web && panel.buttons.isEmpty ? 0.12:1.0)
        var delay=32
        repeat {
            try await device.waitForView(scene,delay)
            try valid()
            if hint.position==nil && device.findReady(scene) {return true}
            let fresh=await device.searchPanel(in:scene)
            if let field=try await choose(fresh.fields) {
                if !chat {try await click(field)}
                return true
            }
            delay=min(125,delay+32)
        } while tick()<deadline
        if device.screen {
            status="识别搜索入口"
            let options=await device.searchLabels(in:scene)
            trace(.lookup,["method":"ocrSearch","hits":String(options.count)])
            try valid()
            // OCR points are accepted only on a live control, not on plain text.
            let target:LocalOption?
            if let known=hint.select(options) {target=known}
            else if hint.position==nil && !options.isEmpty {
                let n=try await pick("选择搜索入口",LocalOption.captions(options))
                if options.count>1 {
                    let fresh=await device.searchLabels(in:scene)
                    try valid()
                    target=ChoiceBinding.control(options[n],options,fresh)
                } else {target=options[n]}
            } else {target=nil}
            if let target,!panel.buttons.contains(where:{abs($0.x-target.x)<10 && abs($0.y-target.y)<10}) {
                try await click(target)
                for ms in [38,80,165,250] {
                    try await Task.sleep(for:.milliseconds(ms))
                    try valid()
                    if device.findReady(scene) {return true}
                    let fresh=await device.searchPanel(in:scene)
                    if let field=try await choose(fresh.fields) {
                        if !chat {try await click(field)}
                        return true
                    }
                }
            }
        }
        return false
    }


}
extension Pilot {
    func locateControl(_ name:String,in scene:Scene,enumerate:Bool=false,field:Bool=false) async throws ->LocalOption? {
        let hint=TargetHint(name)
        let symbol=field || enumerate ? nil:ControlSymbol(hint.label)
        let term=symbol?.label ?? hint.label
        status=enumerate ? "正在查找选项" : "查找「"+name+"」"
        var useOCR=false
        func read() async throws ->[LocalOption] {
            try Task.checkCancellation()
            guard device.valid(scene) else {throw Problem("窗口已切换。")}
            let items:[LocalOption]
            if field {items=await device.fields(term,in:scene)}
            else if useOCR,let symbol {
                items=try await visualOptions(term,in:scene)
                trace(.lookup,["method":"iconShape","symbol":symbol.rawValue,"hits":String(items.count)])
            } else {
                items=try await locate(term,in:scene,ocr:useOCR)
                if let symbol {trace(.lookup,["method":"iconAX","symbol":symbol.rawValue,"hits":String(items.count)])}
            }
            try Task.checkCancellation()
            return items
        }
        var rows=try await read()
        let began=tick()
        // Some views mount their controls on the next run loop, well before OCR finishes.
        // Read the actual icon straight away on custom-drawn controls.
        // If it isn't visible yet, retain the existing delayed AX retries.
        let route=scene.bundle+"."+String(term.hashValue)
        if (symbol != nil || BallColor(term) != nil || visualRoutes.contains(route) || lastVision?.name==term ||
            device.feed?.text.primed(scene)==true),
           rows.isEmpty,device.screen,!field,!enumerate {
            useOCR=true
            rows=try await read()
            if rows.isEmpty {useOCR=false}
        }
        if rows.isEmpty,!field,!enumerate,!term.isEmpty,device.screen {
            device.watch(scene,.text(1600))
        }
        for delay in [45,105,195] {
            if !rows.isEmpty || tick()-began>0.45 {break}
            try await device.waitForView(scene,delay)
            rows=try await read()
        }
        if rows.isEmpty,!enumerate,!field,!term.isEmpty,device.screen {
            useOCR=true
            rows=try await read()
        }
        if rows.isEmpty {missedControl=scene;return nil}
        missedControl=nil
        if useOCR,!visualRoutes.contains(route) {
            visualRoutes.append(route)
            if visualRoutes.count>64 {visualRoutes.removeFirst()}
        }
        if let match=hint.select(rows) {return match}
        if hint.position != nil {throw Problem("找到了 \(rows.count) 项，没有找到「"+name+"」。")}
        if !enumerate,rows.count==1 {return rows[0]}
        var changed=false
        while !rows.isEmpty {
            let n=try await pick(field ? "填到哪里？" : "请选择目标",LocalOption.captions(rows),always:enumerate || changed)
            let chosen=rows[n]
            let fresh=try await read()
            if let same=ChoiceBinding.control(chosen,rows,fresh) {return same}
            rows=fresh;changed=true
        }
        throw Problem("刚才的选项已离开当前窗口。")
    }

    func targetWindow(_ app:String,command:String) async throws ->Scene {
        let id=try await findApplication(app)
        let launch=LaunchRequest(name:app,bundle:id,followUp:"")
        try await activate(launch,command)
        try Task.checkCancellation()
        let scene=try device.scene()
        guard scene.bundle==id,device.valid(scene) else {throw Problem("正在等待「"+app+"」的窗口。")}
        dialogue.app=launch
        return scene
    }

    func complete(_ goal:DesktopGoal,scene:Scene?,command:String,start:Double) async throws {
        func front() throws ->Scene {if let scene {return scene};return try device.scene()}
        func send(_ action:Action,to target:Scene) async throws {
            try Task.checkCancellation()
            _=try await apply(action,target,command)
        }
        func key(_ name:String,in target:Scene) async throws {try await send(.init(action:.key,value:name),to:target)}
        func type(_ text:String,in target:Scene) async throws {try await send(.init(action:.type,value:text),to:target)}
        func ready(_ target:Scene,new:Bool=false) async throws ->Scene {
            let until=tick()+(new ? 1.4:0.42)
            var observed:Scene?
            repeat {
                try await Task.sleep(for:.milliseconds(24))
                if let window=try? device.scene(),window.pid==target.pid,device.valid(window) {
                    observed=window
                    if device.editorText(window.pid) != nil || device.findReady(window) {return window}
                }
            } while tick()<until
            guard let observed else {throw Problem("没有找到「"+target.name+"」的输入窗口。")}
            return observed
        }
        func document(_ app:String) async throws ->Scene {
            let window=try await targetWindow(app,command:command)
            try await key("cmd+n",in:window)
            return try await ready(window,new:true)
        }
        func search(_ query:String,_ window:Scene,web:Bool) async throws {
            if web {
                try await key("cmd+l",in:window)
            } else {
                _=try await focusSearch(in:window,command:command)
            }
            let edit=try await ready(window)
            try await key("cmd+a",in:edit)
            try await type(query,in:edit)
            try await key("return",in:edit)
        }
        let completed:String
        switch goal {
        case .folder(let directory):
            try Task.checkCancellation()
            try device.openFolder(directory)
            completed="已在访达中请求打开文件夹"
        case .web(let query):
            let browser=try await targetWindow("浏览器",command:command)
            try await search(query,browser,web:true)
            completed="已在浏览器中提交「"+query.clipped(56)+"」"
        case .search(let query):
            let window=try front()
            let web=device.isBrowser(window.bundle) ||
                window.bundle==device.bundleID(for:"浏览器")
            try await search(query,window,web:web)
            completed="已在「"+window.name+"」搜索「"+query.clipped(56)+"」"
        case .newDocument:
            let window=try front()
            try await key("cmd+n",in:window)
            _=try await ready(window,new:true)
            completed="已在「"+window.name+"」执行新建"
        case .note(let content):
            let editor=try await document("备忘录")
            if !content.isEmpty {try await type(content,in:editor)}
            completed=content.isEmpty ? "已新建备忘录" : "已向新备忘录输入内容"
        case .transfer(let all,let app,let new):
            let original=try front()
            if all {try await key("cmd+a",in:original)}
            let before=device.copyRevision
            try await key("cmd+c",in:original)
            if let before {
                let deadline=tick()+1.5
                while device.copyRevision==before && tick()<deadline {try await Task.sleep(for:.milliseconds(22))}
                guard device.copyRevision != before else {throw Problem("没有复制到新内容。请检查选区。")}
            }
            let target:Scene
            if new {target=try await document(app)}
            else {target=try await targetWindow(app,command:command)}
            try await key("cmd+v",in:target)
            completed="已复制并在「"+app+"」粘贴"
        case .fill(let field,let text,let replace):
            let window=try front()
            let label:String
            if SearchUI.requested(TargetHint(field).label) || ["搜索","查找","搜尋","search"].contains(field.lowercased()) {
                guard try await focusSearch(in:window,command:command,requested:field) else {
                    throw Problem("「"+window.name+"」暂时没有显示可用的搜索框。")
                }
                label="搜索框"
            } else {
                guard let target=try await locateControl(field,in:window,field:true) else {throw Problem("在「"+window.name+"」中没有找到「"+field+"」输入框。")}
                try await send(.init(action:.click,text:target.label,x:target.x,y:target.y),to:window)
                label=target.label
            }
            let edit=try await ready(window)
            if replace {try await key("cmd+a",in:edit)}
            try await type(text,in:edit)
            completed="已向「"+label+"」输入内容"
        }
        try Task.checkCancellation()
        let elapsed=millis(start)
        record(Timing(route:"本机 · 桌面操作",total:elapsed))
        finish(completed,"本机 · \(elapsed) ms",save:false)
    }

    func screenGoal(_ request:String,scene:Scene,command:String,start:Double) async throws ->Bool {
        guard device.control,device.valid(scene),let name=ScreenGoal.target(request) else {return false}
        let began=tick()
        let labels=try await locate("",in:scene,ocr:false)
        let offered=ScreenGoal.matches(name,in:labels)
        var grounded=destinations.preferred(name,bundle:scene.bundle,in:offered)
        trace(.lookup,["method":"screenLabels","count":String(labels.count),"hits":String(grounded.count),"ms":String(millis(began))])
        if grounded.isEmpty,!labels.isEmpty,LocalPlanner.file != nil {
            status="匹配当前窗口"
            let inference=tick()
            let selected=try await withTaskCancellationHandler(operation:{
                try await LocalPlanner.shared.destination(name,labels:labels.map{$0.label})
            },onCancel:{lc_cancel_plan()})
            try Task.checkCancellation()
            if let selected {grounded=labels.filter{$0.label==selected}}
            trace(.lookup,["method":"localDestination","hits":String(grounded.count),"ms":String(millis(inference))])
        }
        if grounded.isEmpty {return false}
        let n=try await pick("选择哪一项？",LocalOption.captions(grounded))
        let option=grounded[n]
        let refreshed=try await locate("",in:scene,ocr:false)
        let current=refreshed.filter{$0.label==option.label}
        if current.count==1 || labels==refreshed {
            let hit=current.count==1 ? current[0]:option
            let a=Action(action:.click,text:hit.label,x:hit.x,y:hit.y)
            _=try await apply(a,scene,command)
            try Task.checkCancellation()
            if grounded.count>1 {
                destinations.remember(name,bundle:scene.bundle,choices:grounded,label:hit.label)
            }
            let elapsed=millis(start)
            record(Timing(route:"本机 · 窗口",total:elapsed))
            finish("已点击「"+hit.label+"」","本机 · \(elapsed) ms",save:false)
            return true
        }
        return try await localAction("点击「"+option.label+"」",in:scene,command:command,start:start)
    }
}


@MainActor extension Pilot {
    func cancelPreparation() {
        leadWork?.cancel();leadWork=nil;lead=nil;opening=false
        previewJob?.cancel();previewJob=nil;readyButton=nil
        device.feed?.stop()
    }
    func openingClause(_ text:String)->VoiceLead? {
        guard useLocal,let proposal=VoiceLead.parse(text,lookup:device.bundleID(for:)),
              !appAliases.contains(where:{$0.id==ApplicationSearch.key(proposal.name)}) else {return nil}
        return proposal
    }
    func preview(_ text:String) {
        previewJob?.cancel()
        let proposal=openingClause(text)
        if proposal != lead {
            leadWork?.cancel();leadWork=nil;lead=proposal;opening=false
            device.feed?.stop()
            if let proposal {
                let turn=speechToken
                leadWork=Task { [weak self] in
                    do {
                        try await Task.sleep(for:.milliseconds(230))
                        guard let self,self.speechToken==turn,self.listening,!self.busy,
                              self.lead==proposal,self.openingClause(self.draft)==proposal else {return false}
                        self.opening=true
                        let target=LaunchRequest(name:proposal.name,bundle:proposal.bundle,followUp:"")
                        try await self.activate(target,self.draft)
                        try Task.checkCancellation()
                        if self.speechToken==turn,!self.busy,let scene=try? self.device.scene(),
                           scene.bundle==proposal.bundle {
                            self.prepareView(self.draft,scene)
                        }
                        return true
                    } catch {return false}
                }
            }
        }
        // A partial may prepare visual evidence. The final request still
        // resolves the current controls, recipient, draft and input target.
        guard device.screen else {return}
        previewJob=Task { [weak self] in
            do {
                try await Task.sleep(for:.milliseconds(80))
                guard let self,self.listening,!self.busy,self.draft==text,
                      let scene=try? self.device.scene(),self.device.valid(scene),
                      proposal==nil || proposal?.bundle==scene.bundle else {return}
                self.prepareView(text,scene)
                if let (_,name)=Local.namedControl(text),ControlSymbol(name) != nil || BallColor(name) != nil {
                    let term=TargetHint(name).label
                    guard await self.device.controls(term,in:scene).isEmpty else {return}
                    try Task.checkCancellation()
                    _=try await self.visualOptions(term,in:scene)
                }
            } catch {}
        }
    }
    func prepareView(_ text:String,_ scene:Scene) {
        let raw=CommandsEN.normalize(Intent.clean(text))
        if Action.messaging(raw) || DirectMessage.parse(raw) != nil {
            device.watch(scene,.text(2200))
        } else if Local.namedControl(raw) != nil || Reader.query(raw) != nil ||
                  DesktopGoal.parse(raw) != nil || ScreenCondition(raw) != nil || lead != nil {
            device.watch(scene,.text(1600))
        } else {device.feed?.stop()}
    }
    func visualOptions(_ name:String,in scene:Scene) async throws ->[LocalOption] {
        try Task.checkCancellation()
        let icon=ControlSymbol(name)
        let image=try await device.grab(scene,maxEdge:icon==nil ? 1600:2400)
        try Task.checkCancellation()
        guard device.valid(scene) else {throw Problem("识别时目标窗口已变化。")}
        if let old=lastVision,old.pid==scene.pid,old.id==scene.id,old.name==name,
           tick()-old.time<1.5,old.frame==image {return old.hits}
        let frame=contactWords.enabled ? scene.frame:nil
        let reader=device
        let job=Task.detached(priority:.userInitiated) { ()->([LocalOption],[String]) in
            if let icon {
                let hits=icon.options(in:image)
                if !hits.isEmpty {return (hits,[])}
            }
            if let color=BallColor(name),let frame=PixelFrame(image,edge:720) {
                let hits=frame.circles(color)
                if !hits.isEmpty {return (hits,[])}
            }
            guard let scan=try? await reader.scan(image,in:scene),let result=try? Reader.recognize(scan,name,exact:true,rosterFrame:frame) else {return ([],[])}
            return (result.options,result.contactTitles)
        }
        let (hits,titles)=await withTaskCancellationHandler(operation:{await job.value},onCancel:{job.cancel()})
        await learnScreenTitles(titles,in:scene)
        try Task.checkCancellation()
        guard device.valid(scene) else {throw Problem("目标窗口已变化。")}
        let time=tick()
        lastVision=(scene.pid,scene.id,name,image,hits,time)
        Task { [weak self] in
            try? await Task.sleep(for:.milliseconds(1550))
            if self?.lastVision?.time==time {self?.lastVision=nil}
        }
        return hits
    }

    func observe(_ condition:ScreenCondition) async throws ->String? {
        let scene=try device.scene(),start=tick()
        var frames=0,found=false
        device.watch(scene,.text(1600))
        status="等待「"+condition.label+"」"
        repeat {
            try Task.checkCancellation()
            frames+=1
            let rows=try await locate(condition.label,in:scene,ocr:false)
            found=rows.contains{$0.label.localizedCaseInsensitiveCompare(condition.label) == .orderedSame}
            if !found,device.screen {
                found = !(try await visualOptions(condition.label,in:scene)).isEmpty
            }
            guard device.valid(scene) else {throw Problem("观察的目标窗口已变化。")}
            if found || !condition.wait {break}
            try await device.waitForView(scene,90)
        } while tick()-start<10
        trace(.observe,["frames":String(frames),"matched":String(found),"ms":String(millis(start))])
        if !found,condition.wait,condition.otherwise==nil {throw Problem("等待 10 秒后仍未看到「"+condition.label+"」。")}
        return found ? condition.thenAction:condition.otherwise
    }

    func windowAction(_ input:String,resume:Scene?=nil,offset:Int=0) async throws ->Bool {
        guard let request=WindowRequest.parse(input,lookup:device.bundleID(for:)) else {return false}
        let started=tick(),front=try? device.scene()
        if !request.explicit,front?.bundle==request.bundle {return false}
        let parts=Intent.tasks(request.phrase)
        func direct(_ phrase:String)->Action? {
            if let plan=QuickPlan.plan(phrase,scene:nil,last:nil),plan.count==1 {return plan[0]}
            return Local.match(phrase,scene:nil)
        }
        let kinds:[Kind]=[.click,.rightClick,.doubleClick,.scroll]
        guard !parts.isEmpty,parts.allSatisfy({ part in
            guard let kind=direct(part)?.action ?? Local.namedControl(part)?.0 else {return false}
            return kinds.contains(kind)
        }) else {return false}
        let windows=device.windows(request.bundle)
        if resume != nil,windows.isEmpty {return false}
        guard !windows.isEmpty else {
            if request.explicit {throw Problem("「"+request.app+"」没有可用的后台窗口。")}
            return false
        }
        guard device.control else {throw Problem("需要辅助功能权限才能操作。")}
        var scene:Scene
        if let resume {
            guard let id=resume.id,let same=windows.first(where:{
                $0.id==id && $0.pid==resume.pid && $0.bundle==resume.bundle
            }) else {return false}
            scene=same
        } else {
            let index=windows.count==1 ? 0 : try await pick("选择「"+request.app+"」窗口",windows.enumerated().map{
                $0.element.name+" · "+String(Int($0.element.frame.width))+" × "+String(Int($0.element.frame.height))
            })
            scene=windows[index]
        }
        var receipts=[String]()
        for (index,phrase) in parts.enumerated() {
            try Task.checkCancellation()
            startStep(index+1+offset,parts.count+offset)
            remaining=["后台在"+request.app+"里"+parts.dropFirst(index).joined(separator:"然后")]
            func submitToWindow() async throws ->(Action,PixelFrame?,String)? {
                for attempt in 0...2 {
                    if attempt>0 {
                        try await Task.sleep(for:.milliseconds(30))
                        guard let id=scene.id,let fresh=device.windows(scene.bundle).first(where:{
                            $0.pid==scene.pid && $0.id==id
                        }) else {throw Problem("刚才选择的后台窗口已关闭。")}
                        trace(.lookup,["method":"windowRebind","attempt":String(attempt)])
                        scene=fresh
                    }
                    var action=direct(phrase)
                    let before:PixelFrame?
                    do {
                        guard device.valid(scene) else {throw WindowMouse.MovedBeforeInput()}
                        if action==nil,let (kind,name)=Local.namedControl(phrase) {
                            guard let option=try await locateControl(name,in:scene) else {
                                throw Problem("在「"+request.app+"」窗口里没找到「"+name+"」。")
                            }
                            action=Action(action:kind,text:option.label,x:option.x,y:option.y)
                        }
                        before=await snapshot(scene)
                    } catch {
                        try Task.checkCancellation()
                        if attempt<2 && (error is WindowMouse.MovedBeforeInput || !device.valid(scene)) {continue}
                        throw error
                    }
                    guard let action else {return nil}
                    try action.validate()
                    try Task.checkCancellation()
                    // Past this point a timeout could mean success. Only a guaranteed
                    // pre-dispatch geometry change is safe to retry.
                    do {
                        guard device.valid(scene) else {throw WindowMouse.MovedBeforeInput()}
                        trace(.action,["kind":action.action.rawValue,"bundle":scene.bundle,"route":"background",
                                       "attempt":String(attempt+1)])
                        stepActed=true
                        let method=try await device.background(action,in:scene)
                        return (action,before,method)
                    } catch is WindowMouse.MovedBeforeInput where attempt<2 {continue}
                }
                throw WindowMouse.MovedBeforeInput()
            }
            guard let (action,before,method)=try await submitToWindow() else {return false}
            trace(.applied,["method":method])
            var confirmed=method=="AXPress"
            var result=confirmed ? "按钮已响应":"已发出，未核实界面变化"
            if let before {
                for delay in [45,90,160] {
                    try await Task.sleep(for:.milliseconds(delay))
                    if !device.valid(scene) {result="窗口已变化";break}
                    if let after=await snapshot(scene),after.changed(from:before) {confirmed=true;result="界面已变化";break}
                }
            }
            if !confirmed {progress?.unverifiedPointer=true}
            let changed=(try? device.scene().pid) != front?.pid
            if changed {result+="，前台应用已变化"}
            trace(.receipt,["background":method,"result":result,"frontChanged":String(changed)])
            receipts.append(action.action.label+" · "+result)
            if index+1<parts.count {checkpoint(.finished)}
        }
        let elapsed=millis(started)
        record(Timing(route:"本机 · 后台",total:elapsed))
        finish("「"+request.app+"」"+receipts.joined(separator:"\n"),"后台 · \(elapsed) ms",save:false)
        return true
    }
    func snapshot(_ scene:Scene) async ->PixelFrame? {
        guard device.screen,let image=try? await device.grab(scene,maxEdge:224) else {return nil}
        return PixelFrame(image,edge:160)
    }

    func releaseKeys(_ code:CGKeyCode?=nil) {
        for (c,(key,scene)) in held where code==nil || code==c {
            try? device.key(key,down:false,in:scene)
            held[c]=nil
        }
        if held.isEmpty {keyWatcher?.cancel();keyWatcher=nil}
    }
    func continuous(_ control:ContinuousCommand,scene:Scene?) async throws {
        let start=tick()
        switch control {
        case .release(let key):
            releaseKeys(key?.code)
            finish("已松开按键","本机",save:false)
        case .hold(let key,let duration):
            guard let scene,device.valid(scene),device.control else {throw Problem("未找到可接收按键的窗口。")}
            try Task.checkCancellation()
            releaseKeys(key.code)
            try device.key(key,down:true,in:scene)
            held[key.code]=(key,scene)
            if keyWatcher==nil {
                keyWatcher=Task { [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(for:.milliseconds(65))
                        guard let self,!Task.isCancelled else {return}
                        for (code,(_,window)) in self.held where !self.device.valid(window) {self.releaseKeys(code)}
                    }
                }
            }
            if let duration {
                defer {releaseKeys(key.code)}
                let end=tick()+duration
                while tick()<end,held[key.code] != nil {
                    try await Task.sleep(for:.seconds(min(0.05,max(0,end-tick()))))
                }
                finish("已松开按键","本机",save:false)
            } else {finish("已按住，说「松开」即可结束","本机",save:false)}
        case .track(let color,let duration):
            guard let scene else {throw Problem("没有找到要跟踪的窗口。")}
            device.watch(scene,.tracking)
            status="跟踪"+color.name
            var tracked:TrackPoint?,frames=0,hits=0,lastSample = -Double.infinity
            defer {device.clear()}
            repeat {
                try Task.checkCancellation()
                guard device.valid(scene) else {break}
                let points:[LocalOption]
                if let sample=device.feed?.takeFrame(in:scene) {
                    points=await Task.detached(priority:.userInitiated) {
                        sample.image().flatMap{PixelFrame($0)}?.circles(color) ?? []
                    }.value
                } else if device.feed?.running==true,tick()-lastSample<0.18 {
                    try await device.waitForView(scene,34)
                    continue
                } else {
                    let image=try await device.grab(scene,maxEdge:640)
                    points=await Task.detached(priority:.userInitiated) {
                        PixelFrame(image,edge:640)?.circles(color) ?? []
                    }.value
                }
                lastSample=tick()
                try Task.checkCancellation()
                guard device.valid(scene) else {break}
                frames+=1
                if tracked==nil,!points.isEmpty {
                    let choice=points.count==1 ? 0:try await pick("跟踪哪一个？",LocalOption.captions(points))
                    tracked=TrackPoint(last:points[choice])
                }
                if let point=tracked?.advance(points) {
                    hits+=1
                    device.draw(Action(action:.point,text:color.name,x:point.x,y:point.y),frame:scene.frame,hold:true)
                } else {device.clear()}
                if device.feed?.running != true {try await Task.sleep(for:.milliseconds(12))}
            } while tick()-start<duration
            trace(.observe,["frames":String(frames),"hits":String(hits)])
            guard hits>0 else {throw Problem("这段时间没有看到"+color.name+"。")}
            finish("跟踪到 \(hits) 帧，共 \(frames) 帧","本机",save:false)
        }
        record(Timing(route:"本机 · 连续",total:millis(start)))
    }
}

@MainActor extension Pilot {
    func refreshVocabulary() {
        guard let recognizer=voice as? OfflineSpeech else {return}
        recognizer.vocabulary.set(SpeechWords.make(personal:personalWords,aliases:appAliases,installed:Desktop.installedNames,
                                                   contacts:contactWords.active))
    }
    func setContactLearning(_ enabled:Bool) {
        contactWords.setEnabled(enabled,in:prefs)
        refreshVocabulary()
    }
    func removeContactWord(_ word:String?) {
        contactWords.remove(word,in:prefs)
        refreshVocabulary()
    }
    private func learnScreenTitles(_ titles:[String],in scene:Scene) async {
        guard contactWords.enabled,!titles.isEmpty,!Task.isCancelled,device.valid(scene) else {return}
        if !Dialogue.chatName(scene.name),scene.bundle != DirectMessage.weChatID {
            guard await device.hasChat(in:scene),device.valid(scene) else {return}
        }
        learnContacts(titles)
    }
    private func learnContacts(_ titles:[String]) {
        guard contactWords.enabled,!titles.isEmpty,!Task.isCancelled,let table=wordTable else {return}
        var next=contactWords
        next.learn(titles,table:table,in:prefs)
        guard next != contactWords else {return}
        let changed=next.active != contactWords.active
        contactWords=next
        if changed {refreshVocabulary()}
    }
    @discardableResult func addHotword(_ input:String)->Bool {
        let word=input.trim
        guard wordTable?.tokens(word) != nil else {return false}
        personalWords.removeAll{$0.caseInsensitiveCompare(word) == .orderedSame}
        personalWords.insert(word,at:0)
        prefs.set(personalWords,forKey:SpeechWords.storage)
        refreshVocabulary()
        return true
    }
    func removeHotword(_ word:String) {
        personalWords.removeAll{$0==word}
        prefs.set(personalWords,forKey:SpeechWords.storage)
        refreshVocabulary()
    }

    private func persistAliases() {
        prefs.set(try? JSONEncoder().encode(appAliases),forKey:AppAlias.storage)
        refreshVocabulary()
    }
    func removeAlias(_ entry:AppAlias) {
        appAliases.removeAll{$0.id==entry.id}
        persistAliases()
    }
    private func saveAlias(_ entry:AppAlias) {
        guard !entry.id.isEmpty else {return}
        appAliases.removeAll{$0.id==entry.id}
        if entry.id != ApplicationSearch.key(entry.name) {appAliases.insert(entry,at:0)}
        persistAliases()
    }
    // Preferences may edit a mapping without launching its target.
    func setAlias(_ heard:String,to target:String) async ->Bool {
        let name=target.trim
        guard !heard.trim.isEmpty,!name.isEmpty else {return false}
        func resolveTarget()->LaunchRequest? {
            if let exact=AppAlias.application(name,aliases:[],lookup:device.bundleID(for:)) {return exact}
            let items=AppAlias.candidates(name,names:device.appNames()+device.indexedNames(),browsers:device.browserNames(),lookup:device.bundleID(for:))
            return items.count==1 ? items.first:nil
        }
        var resolved=resolveTarget()
        if resolved==nil {await device.refreshApplications();resolved=resolveTarget()}
        guard let app=resolved else {return false}
        saveAlias(AppAlias(heard:heard.trim,name:app.name,bundle:app.bundle))
        return true
    }
    func spokenApplication(_ text:String)->LaunchRequest? {
        var chosen:LaunchRequest?
        let parsed=LaunchRequest.parse(text) { term in
            chosen=AppAlias.application(term,aliases:appAliases,lookup:device.bundleID(for:))
            return chosen?.bundle
        }
        guard let parsed,let chosen else {return nil}
        return LaunchRequest(name:chosen.name,bundle:chosen.bundle,followUp:parsed.followUp)
    }
    private func correctedApplication(_ term:String) async throws ->LaunchRequest {
        if let app=AppAlias.application(term,aliases:[],lookup:device.bundleID(for:)) {return app}
        let local=applicationCandidates(term,localOnly:true)
        if !local.isEmpty {
            let n=try await pick("打开哪个应用？",local.map{$0.name})
            return local[n]
        }
        status="聚焦搜索应用"
        await device.refreshApplications()
        try Task.checkCancellation()
        if let app=AppAlias.application(term,aliases:[],lookup:device.bundleID(for:)) {return app}
        let items=applicationCandidates(term)
        guard !items.isEmpty else {throw Problem("没有找到「"+term+"」，可以在设置里修改应用名。")}
        let n=try await pick("打开哪个应用？",items.map{$0.name})
        return items[n]
    }
}

@MainActor extension Pilot {
    private var canUseShortcut:Bool {
        (!online.enabled || (online.ear == .device && !online.ask)) && !busy && !taskPaused &&
        !dialogue.awaitingBody && followUp==nil && cloudContext==nil && resolve==nil &&
        choiceCallback==nil && queuedRevision==nil && intent.idle && waiting.isEmpty
    }

    // Only complete, unambiguous commands can bypass the online intent pass.
    // A button match is scoped to this window and must be found again at execution.
    func localVoiceCommand(_ text:String)->Bool {
        guard canUseShortcut else {return false}
        let line=CommandsEN.normalize(Intent.clean(text))
        if QuickPlan.single(line,scene:nil,last:nil) != nil {return true}
        if LaunchRequest.simpleName(line) != nil,let target=spokenApplication(line),
           target.followUp.isEmpty {return true}
        if let hit=readyButton,hit.phrase==SpeechBoundary.key(text),
           let scene=try? device.scene(),WindowScope(scene)==hit.scope,device.valid(scene) {return true}
        return false
    }

    private func prepareButton(_ text:String,scene:Scene,turn:UUID) async ->Bool {
        let line=CommandsEN.normalize(Intent.clean(text))
        guard device.control,!scene.background,device.valid(scene),
              let name=QuickPlan.button(line),let item=await device.singleButton(name,in:scene),
              item.label.localizedCaseInsensitiveCompare(name) == .orderedSame,
              !Task.isCancelled,speechToken==turn,canUseShortcut,device.valid(scene) else {return false}
        readyButton=(SpeechBoundary.key(text),WindowScope(scene))
        return true
    }

    func earlyCommand(_ text:String,turn:UUID) async ->Bool {
        guard speechToken==turn,canUseShortcut,!opening else {return false}
        if localVoiceCommand(text) {return true}
        let line=Local.phrase(text)
        guard line.hasSuffix("按钮") || line.lowercased().hasSuffix(" button"),
              let scene=try? device.scene() else {return false}
        return await prepareButton(text,scene:scene,turn:turn)
    }

    // While cloud intent is enabled, preview locally without activating another
    // app, sending intermediate screenshots or committing a partial action.
    private func prepareLocalVoice(_ text:String) {
        previewJob?.cancel()
        if !busy {device.feed?.stop()}
        if readyButton?.phrase != SpeechBoundary.key(text) {readyButton=nil}
        let turn=speechToken
        guard canUseShortcut,text.count>=2 else {return}
        previewJob=Task { [weak self] in
            do {
                try await Task.sleep(for:.milliseconds(65))
                guard let self,self.speechToken==turn,self.listening,self.draft==text,
                      self.canUseShortcut,!self.localVoiceCommand(text) else {return}
                let line=CommandsEN.normalize(Intent.clean(text))
                guard !LaunchRequest.hasLaunchVerb(line),let scene=try? self.device.scene(),
                      !scene.background,self.device.valid(scene) else {return}
                if QuickPlan.button(line) != nil {
                    self.device.watch(scene,.text(1600))
                    _=await self.prepareButton(text,scene:scene,turn:turn)
                } else {
                    self.prepareView(text,scene)
                }
                // No indefinitely running capture for ambient or unfinished speech.
                try await Task.sleep(for:.seconds(2))
                if !self.busy && (self.speechToken==turn || self.draft.isEmpty) {self.device.feed?.stop()}
            } catch {}
        }
    }
}
