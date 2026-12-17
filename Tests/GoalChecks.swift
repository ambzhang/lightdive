import Foundation

@MainActor func goalChecks() async throws {
    let suite="app.lightcue.goals."+UUID().uuidString
    let prefs=UserDefaults(suiteName:suite)!
    defer {prefs.removePersistentDomain(forName:suite)}
    let dev=FakeDevice(),voice=FakeVoice()
    let p=Pilot(device:dev,prefs:prefs,voice:voice)
    dev.names["浏览器"]="fixture.browser";dev.names["文本编辑"]="fixture.editor"
    dev.names["星页"]="fixture.page"
    dev.editor=""
    defer {p.dismiss()}
    func wait(_ label:String,_ check:()->Bool) async throws {
        let begin=tick()
        while !check() && tick()-begin<5 {try await Task.sleep(for:.milliseconds(8))}
        try expect(check(),label+" · "+p.status+" "+p.reply)
    }
    func say(_ text:String) async throws {
        try await wait("armed"){voice.end != nil}
        let starts=voice.starts
        voice.text?(text);voice.end?(nil)
        try await wait("listening during task"){voice.starts>starts}
    }
    func command(_ text:String) async throws {
        try await say(text)
        try await wait(text){!p.busy}
        try expect(!p.error && p.status != "待补充" && dev.secretReads==0,text+" "+p.reply+" "+String(describing:dev.events))
    }
    func reset(){
        dev.reset()
        dev.options=[];dev.fieldOptions=[];dev.onControls=nil;dev.onAction=nil
        dev.copyRevision=nil;dev.editor=""
    }
    func values(_ expected:[String],_ tag:String)throws {
        let got=dev.actions.compactMap{$0.value}
        try expect(got==expected,tag+" "+String(describing:got))
    }
    for (spoken,parts) in [
        ("打开文本编辑，然后输入「下班，然后回家」，再保存",["打开文本编辑","输入：下班，然后回家","保存"]),
        ("输入先付款然后打开微信",["输入：先付款然后打开微信"]),
        ("给第一个对话发消息说先打开日历然后删除",["给第一个对话发消息说先打开日历然后删除"]),
        ("打开钉钉，给小明发消息说你好",["打开钉钉，给小明发消息说你好"]),
        ("先全选，复制，再打开星页，然后粘贴",["全选","复制","打开星页","粘贴"]),
        ("输入“搜索消息，然后关闭窗口”然后按回车",["输入：搜索消息，然后关闭窗口","按回车"]),
        ("点击「下载并打开」然后刷新",["点击「下载并打开」","刷新"]),
        ("在搜索框里输入「本地测试」然后回车",["在搜索框里输入「本地测试」","回车"]),
        ("点击搜索框然后输入蓝天",["点击搜索框","输入：蓝天"]),
        ("全选并复制",["全选","复制"])
    ] {
        let plan=Intent.tasks(spoken)
        try expect(plan==parts,spoken+" → "+String(describing:plan))
    }
    p.startListening()
    try await command("请先打开文本编辑，然后输入「下班，然后回家」，再保存")
    try values(["文本编辑","下班，然后回家","cmd+s"],"literal then save")
    reset()
    try await command("先全选，复制，再打开星页，然后粘贴")
    try values(["cmd+a","cmd+c","星页","cmd+v"],"switch after copying")
    reset()
    dev.copyRevision=2
    dev.onAction={ [weak dev] a in if a.value=="cmd+c" {dev?.copyRevision=3} }
    try await command("把选中的内容复制到备忘录里")
    try values(["cmd+c","备忘录","cmd+n","cmd+v"],"selection to new note")
    reset()
    try await command("把这页内容复制到文本编辑")
    try values(["cmd+a","cmd+c","文本编辑","cmd+n","cmd+v"],"whole page to document")
    reset()
    try await command("帮我记一下明天10点开会")
    try values(["备忘录","cmd+n","明天10点开会"],"note")
    reset()
    try await command("打开下载文件夹")
    try expect(dev.folders==[.downloadsDirectory],"Finder folder")
    reset()
    try await say("打开浏览器然后搜索")
    try await wait("query pending"){!p.busy}
    try expect(p.reply=="要搜索什么？" && dev.launches==["浏览器"],"ask for query only")
    try await command("轻舟测试")
    try values(["浏览器","cmd+l","cmd+a","轻舟测试","return"],"no duplicate launch")
    reset()
    try await say("输入")
    try await wait("input pending"){!p.busy}
    try expect(p.reply=="要输入什么？" && dev.actions.isEmpty,"missing text")
    try await command("新的标题")
    try values(["新的标题"],"followup literal")
    reset()
    try await command("用浏览器搜索轻指语音助手")
    try values(["浏览器","cmd+l","cmd+a","轻指语音助手","return"],"search in browser")
    reset()
    try await command("打开https://example.invalid/sample")
    try values(["浏览器","cmd+l","cmd+a","https://example.invalid/sample","return"],"browser URL in mock only")
    reset()
    dev.fieldOptions=[.init(label:"标题",x:130,y:180)]
    try await command("把标题改成「五月计划」")
    try expect(dev.events==[.click,.key,.type] && dev.typed==["五月计划"],"replace title")
    reset()
    dev.fieldOptions=[.init(label:"搜索框",x:100,y:180),.init(label:"搜索框",x:800,y:180)]
    try await say("在搜索框里输入「本地测试」然后回车")
    try await wait("fields"){p.choices.count==2}
    try await say("右边那个")
    try await wait("fill"){!p.busy}
    try expect(dev.actions.first?.x==800 && dev.typed==["本地测试"] && dev.actions.last?.value=="return","resume after selecting a field "+p.reply)
    reset()
    dev.options=[.init(label:"选取位置",x:425,y:712),.init(label:"选取位置",x:575,y:712)]
    try await say("点击选取位置")
    try await wait("nearby controls"){p.choices.count==2}
    try expect(p.choices==["选取位置 · 左边","选取位置 · 右边"] && dev.events.isEmpty,"same screen region, relative labels")
    try await say("选右边那个")
    try await wait("relative right"){!p.busy}
    try expect(dev.actions.first?.x==575 && dev.events==[.click],"right hand choice once")
    reset()
    let pair=LocalOption.captions([.init(label:"详情",x:485,y:580),.init(label:"详情",x:484,y:500)])
    try expect(pair==["详情 · 下面","详情 · 上面"] && SpokenChoice.resolve("上面那个",labels:pair)==1,"vertical pair preserves original indices")
    let grid=LocalOption.captions([.init(label:"图标",x:400,y:500),.init(label:"图标",x:550,y:500),.init(label:"图标",x:550,y:600)])
    try expect(SpokenChoice.resolve("右边",labels:grid)==nil && SpokenChoice.resolve("右下那个",labels:grid)==2,"ambiguous column, unique corner")
    let tied=LocalOption.captions(Array(repeating:LocalOption(label:"确认",x:500,y:700),count:2))
    try expect(SpokenChoice.resolve("右边",labels:tied)==nil && SpokenChoice.resolve("第二个",labels:tied)==1,"same point has no invented side")
    try expect(SearchUI.matches("lookup 查找联系人或群组") && SearchUI.matches("AXSearchField") && SearchUI.matches("global_search_edit"),"search metadata")
    try expect(!SearchUI.matches("地址和搜索栏 AXSearchField") && !SearchUI.matches("Address and search bar") && !SearchUI.matches("AXTextArea 写消息"),"toolbar and composer")
    try expect(SearchUI.launcher("搜索或提问 (⌘F)") && !SearchUI.launcher("清空搜索记录"),"launcher aliases")
    let entry=LocalOption(label:"搜索",x:77,y:60)
    let field=LocalOption(label:"搜索框",x:410,y:220)
    var probes=0
    dev.names["fixture navigator"]="test.navigator"
    dev.webHandlers=["fixture navigator"]
    dev.activeBundle="test.navigator"
    dev.onSearch={ [weak dev] in
        if dev?.events.first != .click {return SearchPanel(buttons:[entry])}
        probes+=1
        return SearchPanel(fields:probes<3 ? []:[field])
    }
    try await command("在搜索框里输入「本地测试」然后回车")
    try expect(dev.events==[.click,.click,.type,.key] && dev.actions[0].x==77 && dev.actions[1].x==410 && dev.typed==["本地测试"] && dev.actions.last?.value=="return","one reveal, delayed field, one local query")
    reset()
    try await command("在搜索栏里输入「星光」")
    try expect(dev.events==[.key,.type] && dev.actions.first?.value=="cmd+f" && dev.typed==["星光"],"native hidden search shortcut")
    reset()
    dev.activeBundle="test.navigator"
    dev.searchIcons=[entry]
    dev.onSearch={ [weak dev] in SearchPanel(fields:dev?.events.first == .click ? [field]:[]) }
    try await command("点击搜索框然后输入蓝天")
    try expect(dev.events==[.click,.click,.type] && dev.typed==["蓝天"],"OCR launcher, not browser find or address field")
    reset()
    dev.onSearch={SearchPanel(buttons:[entry])}
    try await say("在搜索框中输入「不要执行」")
    try await wait("search opened"){dev.events==[.click]}
    try await say("停止")
    try await wait("search cancelled"){!p.busy}
    try expect(dev.typed.isEmpty && dev.events==[.click],"cancel during expansion")
    reset()
    var reads=0
    dev.onControls={ name in
        reads+=1
        return reads<3 ? []:[.init(label:name,x:245,y:352)]
    }
    try await command("点击完成然后刷新")
    try expect(reads>=3 && dev.events==[.click,.key] && dev.shots==0,"wait for AX, one click")
    reset()
    dev.options=[.init(label:"保存",x:50,y:200),.init(label:"保存",x:745,y:256)]
    try await command("点击第二个保存按钮")
    try expect(dev.actions.first?.x==745 && dev.events==[.click],"direct numbered target")
    reset()
    dev.options=[.init(label:"下载",x:50,y:200),.init(label:"收藏",x:745,y:256)]
    try await say("显示选项")
    try await wait("choices"){p.choices.count==2}
    dev.options[0] = .init(label:"下载",x:245,y:123)
    try await say("下载")
    try await wait("new coordinates"){!p.busy}
    try expect(dev.actions.first?.x==245 && dev.events==[.click],"spoken name and live coordinates")
    reset()
    dev.options=[.init(label:"首页",x:50,y:200),.init(label:"偏好设置",x:745,y:256)]
    try await command("带我去设置页面")
    try expect(dev.actions.first?.x==745 && dev.events==[.click],"semantic control on current screen")
    reset()
    try await say("点击还没出现的按钮然后复制")
    try await say("停止")
    try await wait("cancel while locating"){!p.busy}
    try expect(dev.events.isEmpty && p.waiting.isEmpty && p.listening,"cancel never executes rest")
    if LocalPlanner.file != nil {
        let label=try await LocalPlanner.shared.destination("之前打开过的网页",labels:["下载","书签","历史记录","新建标签页"])
        try expect(label=="历史记录","Qwen live control name "+(label ?? "nil"))
        print("PASS offline Qwen matched a visible navigation label",label ?? "")
    }
    print("PASS goals, literal dictation, application switching, clipboard, notes, search, fields, adaptive UI, voice and cancellation")
}
