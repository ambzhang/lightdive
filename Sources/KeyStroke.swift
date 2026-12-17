import AppKit

/// Resolve a key and its modifiers separately, without a shortcut allow-list.
struct KeyStroke {
    let code:CGKeyCode
    let flags:CGEventFlags
    private static let codes:[String:CGKeyCode] = {
        var result=[String:CGKeyCode]()
        let rows=[
            "a s d f h g z x c v _ b q w e r y t 1 2 3 4 6 5 = 9 7 - 8 0 ] o u [ i p return l j ' k ; \\ , / n m . tab space grave delete _ escape",
            "f17 keypaddecimal _ keypadmultiply _ keypadplus _ keypadclear _ _ _ keypaddivide keypadenter _ keypadminus f18 f19 keypadequal keypad0 keypad1 keypad2 keypad3 keypad4 keypad5 keypad6 keypad7 f20 keypad8 keypad9",
            "f5 f6 f7 f3 f8 f9 _ f11 _ f13 f16 f14 _ f10 _ f12 _ f15 help home pageup forwarddelete f4 end f2 pagedown f1 left right down up"
        ]
        for (start,row) in zip([0,64,96],rows) {
            for (i,key) in row.split(separator:" ").enumerated() where key != "_" {
                result[String(key)]=CGKeyCode(start+i)
            }
        }
        result["\u{60}"]=50
        let alias=["回车":"return","回车键":"return","enter":"return","换行":"return","制表":"tab","空格":"space","空格键":"space",
                   "退出键":"escape","esc":"escape","上":"up","下":"down","左":"left","右":"right","上箭头":"up","下箭头":"down","左箭头":"left","右箭头":"right",
                   "向上键":"up","向下键":"down","向左键":"left","向右键":"right","删除":"delete","退格":"delete","backspace":"delete","del":"forwarddelete",
                   "plus":"=","minus":"-","减号":"-","加号":"=","上一页":"pageup","下一页":"pagedown","逗号":",","句号":".","斜杠":"/","反斜杠":"\\"]
        for (name,key) in alias {result[name]=result[key]}
        return result
    }()
    static func parse(_ raw:String)->Self? {
        var s=raw.lowercased().filter{!$0.isWhitespace}
        for (symbol,word) in [("⌘","cmd+"),("⌥","alt+"),("⇧","shift+"),("⌃","ctrl+"),("＋","+")] {
            s=s.replacingOccurrences(of:symbol,with:word)
        }
        if s=="+" {s="plus"}
        if s.hasSuffix("++") {s.removeLast();s+="plus"}
        let parts=s.split(separator:"+")
        guard let last=parts.last else {return nil}
        let key=String(last)
        let code:CGKeyCode
        if let value=codes[key] {code=value}
        else if key.hasPrefix("keycode"),let n=CGKeyCode(key.dropFirst(7)) {code=n}
        else {return nil}
        var flags:CGEventFlags=[]
        for item in parts.dropLast() {
            switch item {
            case "cmd","command","命令","命令键":flags.insert(.maskCommand)
            case "ctrl","control","控制","控制键":flags.insert(.maskControl)
            case "alt","opt","option","选项","选项键":flags.insert(.maskAlternate)
            case "shift","换挡","上档":flags.insert(.maskShift)
            case "fn","function":flags.insert(.maskSecondaryFn)
            default:return nil
            }
        }
        return Self(code:code,flags:flags)
    }
}
