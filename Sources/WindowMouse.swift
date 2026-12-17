import AppKit

/// A mouse request scoped to an existing window. The ordinary launch path
/// still owns explicit activation and keyboard/text workflows.
struct WindowRequest {
    let app:String
    let bundle:String
    let phrase:String
    let explicit:Bool

    static func parse(_ text:String,lookup:(String)->String?) -> Self? {
        var line=Local.phrase(text)
        let prefix=["在后台","后台","不用切换窗口","不要切换窗口"].first(where:line.hasPrefix)
        if let prefix {line=String(line.dropFirst(prefix.count)).trim}
        guard !LaunchRequest.hasLaunchVerb(line) else {return nil}
        if let m=QuickPlan.parts(#"^(双击|右击|右键点击|点击|单击|点一下|点开)(.+?)(?:里面的|里的|中的|的)(.+)$"#,line),
           let bundle=lookup(m[1]) {
            return Self(app:m[1],bundle:bundle,phrase:m[0]+m[2],explicit:prefix != nil)
        }
        if let m=QuickPlan.parts(#"^(?:在|让|用)?(.+?)(?:里面|里|中|上)?(?:，|,|\s)*(后台)?((?:双击|右击|右键点击|点击|点一下|点开|单击|向上|向下|往上|往下|滚动).+)$"#,line),
           let bundle=lookup(m[0]) {
            return Self(app:m[0],bundle:bundle,phrase:m[2],explicit:prefix != nil || !m[1].isEmpty)
        }
        return nil
    }
}

enum WindowMouse {
    static func windows(_ bundle:String)->[Scene] {
        let apps=NSRunningApplication.runningApplications(withBundleIdentifier:bundle)
        return Desktop.info().compactMap { w in
            guard let pid=(w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let app=apps.first(where:{$0.processIdentifier==pid && !$0.isTerminated}),
                  (w[kCGWindowLayer as String] as? Int)==0,
                  let id=(w[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let frame=Desktop.rect(w),frame.width>=60,frame.height>=40 else {return nil}
            let title=(w[kCGWindowName as String] as? String)?.trim ?? ""
            let name=title.isEmpty ? (app.localizedName ?? bundle) : title
            return Scene(frame:frame,pid:pid,name:name,bundle:bundle,id:id,background:true)
        }
    }
    static func current(_ scene:Scene)->Bool {
        guard scene.background,let id=scene.id,
              let app=NSRunningApplication(processIdentifier:scene.pid),!app.isTerminated,
              (app.bundleIdentifier ?? "")==scene.bundle else {return false}
        return Desktop.info().contains { item in
            (item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value==scene.pid &&
            (item[kCGWindowNumber as String] as? NSNumber)?.uint32Value==id &&
            Desktop.rect(item)==scene.frame
        }
    }
    static func root(_ app:AXUIElement,_ scene:Scene)->AXUIElement? {
        let windows=Controls.attr(app,kAXWindowsAttribute) as? [AXUIElement] ?? []
        let matches=windows.filter { item in
            guard let frame=WeChatAX.bounds(item) else {return false}
            return frame.integral==scene.frame.integral
        }
        if matches.count==1 {return matches[0]}
        let named=matches.filter{Controls.attr($0,kAXTitleAttribute) as? String==scene.name}
        return named.count==1 ? named[0]:nil
    }

    // Never fall through to a second click after a timeout. The app may have
    // performed the press even if it failed to reply.
    static func press(_ action:Action,_ scene:Scene) throws ->Bool {
        guard action.action == .click,let label=action.text,!label.isEmpty else {return false}
        var result:AXError?
        _=Controls.options(label,in:scene) { option,element in
            guard option.label==label,let x=action.x,let y=action.y,
                  abs(option.x-x)<0.5,abs(option.y-y)<0.5 else {return false}
            var list:CFArray?
            guard AXUIElementCopyActionNames(element,&list) == .success,
                  (list as? [String])?.contains(kAXPressAction)==true else {return false}
            guard !Task.isCancelled,current(scene) else {return true}
            result=AXUIElementPerformAction(element,kAXPressAction as CFString)
            return true
        }
        if let result {
            if result == .success {return true}
            if result != .actionUnsupported && result != .notImplemented {
                throw Problem("目标按钮未返回执行结果，未重复点击。")
            }
        }
        return false
    }

    // Only this error guarantees no input was submitted, including AXPress.
    struct MovedBeforeInput:LocalizedError {
        var errorDescription:String? {"后台窗口位置已变化。"}
    }
    @MainActor private static var sequence=0
    @MainActor static func events(_ action:Action,in scene:Scene) throws ->[CGEvent] {
        try action.validate()
        guard let id=scene.id,scene.background else {throw Problem("未找到后台目标窗口。")}
        let point=action.point(scene.frame)
        var events=[CGEvent]()
        if action.action == .scroll,let dy=action.dy {
            let delta=Int32(clamping:dy == Int.min ? Int.max : -dy)
            // A bare wheel event reaches AppKit with windowNumber 0 even
            // when the two CG mouse-window fields are set. Seed the event
            // with an AppKit window association. Only the wheel is posted.
            let local=CGPoint(x:point.x-scene.frame.minX,y:scene.frame.maxY-point.y)
            guard let wheel=CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:1,wheel1:delta,wheel2:0,wheel3:0),
                  let e=NSEvent.mouseEvent(with:.mouseMoved,location:local,modifierFlags:[],
                    timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:Int(id),context:nil,
                    eventNumber:0,clickCount:0,pressure:0)?.cgEvent?.copy()
            else {throw Problem("无法创建滚动事件。")}
            e.type = .scrollWheel
            for field in [CGEventField.scrollWheelEventIsContinuous,.scrollWheelEventDeltaAxis1,
                          .scrollWheelEventFixedPtDeltaAxis1,.scrollWheelEventPointDeltaAxis1] {
                e.setIntegerValueField(field,value:wheel.getIntegerValueField(field))
            }
            e.setIntegerValueField(.scrollWheelEventPointDeltaAxis1,value:Int64(delta))
            events=[e]
        } else {
            guard [.click,.doubleClick,.rightClick].contains(action.action) else {throw Problem("没有识别到鼠标动作。")}
            let right=action.action == .rightClick
            let local=CGPoint(x:point.x-scene.frame.minX,y:scene.frame.maxY-point.y)
            let types:[NSEvent.EventType]=right ? [.rightMouseDown,.rightMouseUp] : [.leftMouseDown,.leftMouseUp]
            for n in 1...(action.action == .doubleClick ? 2:1) {
                sequence=sequence%32767+1
                for type in types {
                    guard let e=NSEvent.mouseEvent(with:type,location:local,modifierFlags:[],
                        timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:Int(id),context:nil,
                        eventNumber:sequence,clickCount:n,pressure:type==types.first ? 1:0)?.cgEvent?.copy()
                    else {throw Problem("无法创建后台鼠标事件。")}
                    e.setIntegerValueField(.mouseEventNumber,value:Int64(sequence))
                    e.setIntegerValueField(.mouseEventClickState,value:Int64(n))
                    events.append(e)
                }
            }
        }
        for e in events {
            e.flags=[]
            // Resetting an already correct location invalidates AppKit's
            // cached local mouseDown coordinates on macOS 14.
            if e.location != point {e.location=point}
            e.setIntegerValueField(.mouseEventWindowUnderMousePointer,value:Int64(id))
            e.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent,value:Int64(id))
            let relative=CGPoint(x:point.x-scene.frame.minX,y:point.y-scene.frame.minY)
            guard lc_set_window_point(e,relative) else {throw Problem("当前系统不支持后台鼠标定位。")}
        }
        return events
    }

    // Treat a press and its release as a single unit. Once down has been
    // posted, cancellation must release it on the original PID, even if
    // the window moved. Never retry a partially submitted double click.
    @MainActor static func dispatch(_ batch:[CGEvent],valid:()->Bool,post:(CGEvent)->Void) async throws {
        for i in stride(from:0,to:batch.count,by:2) {
            if i>0 {try await Task.sleep(for:.milliseconds(32))}
            try Task.checkCancellation()
            guard valid() else {
                if i==0 {throw MovedBeforeInput()}
                throw Problem("双击过程中窗口已变化，已发出第一次点击。")
            }
            let down=batch[i]
            down.timestamp=DispatchTime.now().uptimeNanoseconds
            post(down)
            if i+1<batch.count {
                let up=batch[i+1]
                defer {
                    up.timestamp=DispatchTime.now().uptimeNanoseconds
                    post(up)
                }
                try await Task.sleep(for:.milliseconds(12))
            }
        }
    }

    @MainActor static func send(_ action:Action,in scene:Scene) async throws ->String {
        try Task.checkCancellation()
        try action.validate()
        guard current(scene) else {throw MovedBeforeInput()}
        if action.action == .click,action.text?.isEmpty==false {
            let job=Task.detached(priority:.userInitiated){try press(action,scene)}
            if try await withTaskCancellationHandler(operation:{try await job.value},onCancel:{job.cancel()}) {return "AXPress"}
        }
        let batch=try events(action,in:scene)
        try await dispatch(batch,valid:{current(scene)},post:{$0.postToPid(scene.pid)})
        return "pid"
    }
}
