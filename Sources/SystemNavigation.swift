import Foundation

/// Only navigation is handled here. Settings pages stay local to the Mac.
struct SystemPage:Equatable {
    static let bundle="com.apple.systempreferences"
    static let names=["系统偏好设置","系统偏好设定","系统设置","系统设定","systempreferences","systemsettings"]
    let title:String
    let identifier:String
    var url:URL {URL(string:"x-apple.systempreferences:"+identifier)!}

    static let pages:[([String],String)]=[
        (["通用","general"],"com.apple.systempreferences.GeneralSettings"),
        (["关于本机","关于这台mac","关于","about"],"com.apple.SystemProfiler.AboutExtension"),
        (["显示器","显示屏","显示","displays"],"com.apple.Displays-Settings.extension"),
        (["外观","appearance"],"com.apple.Appearance-Settings.extension"),
        (["声音","音频","声音设置","sound"],"com.apple.Sound-Settings.extension"),
        (["键盘","keyboard"],"com.apple.Keyboard-Settings.extension"),
        (["鼠标","mouse"],"com.apple.Mouse-Settings.extension"),
        (["触控板","触摸板","trackpad"],"com.apple.Trackpad-Settings.extension"),
        (["蓝牙","bluetooth"],"com.apple.BluetoothSettings"),
        (["Wi-Fi","wifi","无线局域网","无线网络"],"com.apple.wifi-settings-extension"),
        (["网络","network"],"com.apple.Network-Settings.extension"),
        (["通知","notifications"],"com.apple.Notifications-Settings.extension"),
        (["桌面与程序坞","桌面和程序坞","程序坞"],"com.apple.Desktop-Settings.extension"),
        (["墙纸","壁纸","wallpaper"],"com.apple.Wallpaper-Settings.extension"),
        (["电池","battery"],"com.apple.Battery-Settings.extension"),
        (["存储空间","储存空间","storage"],"com.apple.settings.Storage"),
        (["日期与时间","日期和时间"],"com.apple.Date-Time-Settings.extension"),
        (["语言与地区","语言和地区"],"com.apple.Localization-Settings.extension"),
        (["软件更新"],"com.apple.Software-Update-Settings.extension"),
        (["辅助功能","无障碍"],"com.apple.Accessibility-Settings.extension"),
        (["隐私与安全性","隐私和安全性","隐私与安全","隐私和安全"],"com.apple.settings.PrivacySecurity.extension"),
        (["屏幕录制","录屏权限"],"com.apple.preference.security?Privacy_ScreenCapture"),
        (["辅助功能权限","隐私与安全性辅助功能","隐私与安全性的辅助功能"],"com.apple.preference.security?Privacy_Accessibility"),
        (["麦克风权限","麦克风"],"com.apple.preference.security?Privacy_Microphone"),
        (["语音识别权限","语音识别"],"com.apple.preference.security?Privacy_SpeechRecognition")
    ]
    static func parse(_ command:String,inside:Bool)->SystemPage? {
        var text=ApplicationSearch.key(command).filter{!"，,。！!；;「」“”\"、".contains($0)}
        func remove(_ prefixes:[String])->Bool {
            guard let prefix=prefixes.first(where:text.hasPrefix) else {return false}
            text.removeFirst(prefix.count)
            return true
        }
        _=remove(["请帮我","麻烦帮我","帮我","请","麻烦"])
        let actions=["切换到","跳转到","点击一下","点一下","打开一下","打开","启动","进入","前往","转到","点开","点击","选择","切到","查看","点","去"]
        let action=remove(actions)
        _=remove(["在"])
        let explicit=remove(names)
        if explicit {
            _=remove(["里面的","中的","里的","里面","下的","的","中","里"])
            _=remove(["然后","并且","并","再"])
            _=remove(actions)
        }
        var suffix=false
        for end in ["设置页面","设置界面","页面","界面","选项卡","设置","选项","面板"] where text.hasSuffix(end) {
            text.removeLast(end.count);suffix=end.hasPrefix("设置");break
        }
        guard explicit || inside || (action && suffix) else {return nil}
        for (labels,identifier) in pages where labels.map({$0.lowercased()}).contains(text) {
            return SystemPage(title:labels[0],identifier:identifier)
        }
        return nil
    }
}
