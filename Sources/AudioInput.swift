import AVFoundation
import AudioToolbox
import CoreAudio

// Change the input of this process's audio unit only. Never change the Mac default.
enum AudioInput {
    static let selection="lightdive.microphone.uid"
    static var microphones:[AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes:[.microphone,.external],mediaType:.audio,position:.unspecified).devices
    }
    static func node(_ engine:AVAudioEngine) throws->AVAudioInputNode {
        let node=engine.inputNode
        guard let uid=UserDefaults.standard.string(forKey:selection),!uid.isEmpty else {return node}
        var address=AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyTranslateUIDToDevice,
            mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        var id=AudioDeviceID(kAudioObjectUnknown)
        var bytes=UInt32(MemoryLayout<AudioDeviceID>.size)
        var key=uid as CFString
        let result=withUnsafePointer(to:&key){ptr in
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),&address,
                                       UInt32(MemoryLayout<CFString>.size),ptr,&bytes,&id)
        }
        guard result==noErr,id != kAudioObjectUnknown,let unit=node.audioUnit,
              AudioUnitSetProperty(unit,kAudioOutputUnitProperty_CurrentDevice,kAudioUnitScope_Global,0,&id,bytes)==noErr
        else {throw Problem("所选麦克风不可用，请在设置中选择系统默认麦克风。")}
        return node
    }
}
