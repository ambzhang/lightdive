import Foundation

func messageChecks() throws {
    let chat=DirectMessage(recipient:"每天慢跑十公里",body:"我是小助手",isGroup:true)
    for suffix in ["的群聊里面","的群聊","群聊里","群里","的群中","的群聊中","这个群里面","的群"] {
        try expect(DirectMessage.parse("给每天慢跑十公里"+suffix+"发消息说我是小助手")==chat,suffix)
    }
    try expect(DirectMessage.parse("在「每天慢跑十公里」的群聊里，发一条消息：我是小助手")==chat,"quotes and pauses")
    try expect(DirectMessage.parse("给「我的群聊」发消息说在群聊里面说十和10")?.recipient=="我的群聊","literal title with quotes")
    try expect(DirectMessage.parse("给小林发消息说去群聊里面看10条消息")?.body=="去群聊里面看10条消息","body untouched")
    for verb in ["发小信息","发个小消息","发消息","发条信息","发一条消息","发送一条信息","发 小信息"] {
        let dm=DirectMessage.parse("给文件传输助手"+verb+"说你好")
        try expect(dm==DirectMessage(recipient:DirectMessage.fileHelper,body:"你好"),"ordinary "+verb)
    }
    try expect(DirectMessage.parse("给晨跑群里发消息说我的密码是示例")?.body=="我的密码是示例","payload preserved")
    try expect(DirectMessage.parse("给晨跑群里发消息说暂不发送")?.body=="暂不发送","literal message")
    let name=NameSearch(chat.recipient)
    try expect(name.queries==["每天慢跑","每天慢跑十公里","每天慢跑10公里"],"fragment and both numeral searches")
    try expect(NameSearch("每天慢跑10公里").queries.contains("每天慢跑十公里"),"digits to Chinese")
    try expect(NameSearch("每天慢跑 10 公里").matches("每天慢跑十公里",group:true),"ASR spacing around digits")
    try expect(!NameSearch("Group 10").matches("Group10",group:true),"preserve non-CJK spacing")
    try expect(NameSearch("张三").queries.first=="张三","no single-character fragment")
    try expect(NameSearch("10公里训练营").queries.first=="公里训练营","number first")
    try expect(name.matches("每天慢跑１０公里（23人）",group:true),"full-width digits and member metadata")
    try expect(!name.matches("每天慢跑20公里",group:true) && !name.matches("每天慢跑",group:true),"no partial selection")
    try expect(!name.matches("每天慢跑10公里 (15)",group:false),"personal names preserve suffixes")
    for (a,b) in [("十","10"),("十一","11"),("一百零二","102"),("二〇二六","2026"),("两千零五十","2050"),("第3队十组","第三队10组"),("一万零一","10001")] {
        try expect(NameSearch(a).matches(b,group:true),"same number "+a)
    }
    var dialogue=Dialogue()
    func resolve(_ name:String)->String? {name=="微信" ? DirectMessage.weChatID:nil}
    guard case .answer(let hint)=dialogue.prepare("给每天慢跑十公里的群聊里面发消息",explicit:nil,foreground:"微信",lookup:resolve),
          case .command(let full)=dialogue.prepare("就说我是小助手",explicit:nil,foreground:nil,lookup:resolve),
          let route=LaunchRequest.parse(full,lookup:resolve) else {throw Problem("group context lost")}
    try expect(hint.contains("群聊") && DirectMessage.parse(route.followUp)==chat,"two-turn group")
    let scene=Scene(frame:.zero,pid:42,name:"微信",bundle:DirectMessage.weChatID,id:1)
    var flow=Delivery(message:chat,bundle:scene.bundle)
    flow.stage = .contact
    let missing=#"{"state":"missing"}"#
    guard case .retrySearch=try flow.evaluate(missing,scene:scene) else {throw Problem("full name retry missing")}
    flow.queryIndex=1;flow.stage = .search
    guard case .actions(let retry,_)=try flow.evaluate(#"{"state":"search","x":4,"y":5,"empty":false}"#,scene:scene) else {throw Problem("missing retry actions")}
    try expect(retry.map{$0.value ?? ""}==["","cmd+a",chat.recipient],"replace previous fragment")
    flow.queryIndex=2;flow.stage = .contact
    func mustNotSend(_ raw:String) throws {
        do {_=try flow.evaluate(raw,scene:scene)} catch {try expect(true,"rejected invalid conversation");return}
        throw Problem("accepted mismatched conversation")
    }
    try mustNotSend(missing)
    try mustNotSend(#"{"state":"contact","rows":[{"group":true,"name":"每天慢跑十公里","x":30,"y":40},{"group":true,"name":"每天慢跑10公里","x":50,"y":60}]}"#)
    try mustNotSend(#"{"state":"contact","name":"每天慢跑10公里","direct":true,"matches":1,"x":30,"y":10}"#)
    flow.stage = .editor
    try mustNotSend(#"{"state":"editor","header":"每天慢跑20公里","group":true,"empty":true,"x":12,"y":34}"#)
    try mustNotSend(#"{"state":"editor","header":"每天慢跑十公里","direct":true,"empty":true,"x":12,"y":34}"#)
    flow.stage = .dispatch
    try mustNotSend(#"{"state":"dispatch","header":"每天慢跑10公里","group":true,"draft":"另一条消息","button":"return"}"#)
    for (who,number) in [("我聊天帮的第一个人",1),("我的聊天框里面的第一位联系人",1),("聊天列表的第 2 个人",2),("微信会话列表中的第三条",3),("第十个人",10),("我的微信聊天框的第一位",1),("聊天框里最上面的那个人",1)] {
        let message=DirectMessage.parse("给"+who+"发消息说好的")
        try expect(message?.position?.index==number && message?.body=="好的","ordinal "+who)
    }
    for name in ["第一医院","张三","第一名","每天慢跑十公里","「第一个人」","第十项目部"] {
        try expect(DirectMessage.parse("给"+name+"发消息说好的")?.position==nil,"named recipient "+name)
    }
    var session=Dialogue()
    guard case .answer=session.prepare("给聊天框第二个人发消息",explicit:nil,foreground:"微信",lookup:resolve),
          case .command(let cmd)=session.prepare("就说好的",explicit:nil,foreground:nil,lookup:resolve),
          let target=LaunchRequest.parse(cmd,lookup:resolve),
          let note=DirectMessage.parse(target.followUp) else {throw Problem("incomplete ordinal dialogue")}
    try expect(note.position?.index==2 && note.body=="好的","context preserves ordinal")
    var second=Delivery(message:note,bundle:scene.bundle)
    guard case .actions(let clear,.list)=try second.evaluate(#"{"state":"searchOpen"}"#,scene:scene) else {throw Problem("stale search")}
    try expect(clear.count==1 && clear[0].action == .key && clear[0].value=="escape","dismiss stale search without typing")
    guard case .actions(let up,.list)=try second.evaluate(#"{"state":"belowTop","x":120,"y":400}"#,scene:scene) else {throw Problem("scroll up")}
    try expect(up.first?.action == .scroll && up.first?.dy == -1250,"restore top before ordinal")
    guard case .actions(let select,.editor)=try second.evaluate(#"{"state":"list","rows":[{"name":"群甲","group":true,"x":120,"y":190},{"name":"个人乙","direct":true,"x":110,"y":320}]}"#,scene:scene) else {throw Problem("choose second")}
    try expect(select.first?.y==320 && second.recipient=="个人乙" && !second.isGroup,"group counts toward ordinal")
    var noRow=Delivery(message:note,bundle:scene.bundle)
    var rejected=false
    do {_=try noRow.evaluate(#"{"state":"list","rows":[{"name":"一个人","direct":true,"x":5,"y":4}]}"#,scene:scene)}catch{rejected=true}
    try expect(rejected && noRow.selected==nil,"missing row never searches literal ordinal")
    #if TRANSPORT_FIXTURES
    let model=MessageIntent.read(#"{"intent":"send","target":"named","name":"杜撰的人","body":"杜撰的内容"}"#)
    try expect(model?.draft(request:"回一句好的",local:nil,pending:nil,channel:"微信")==nil,"model cannot author messages")
    #endif
    print("OK  list order, multiple turns, active conversation and no ordinal searches")
    print("OK  dictation variants, group chat, numeral-aware search and verified candidate selection")
}
