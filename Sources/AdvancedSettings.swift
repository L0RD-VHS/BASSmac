import AppKit
import UniformTypeIdentifiers

private final class AdvancedView: NSView { override var isFlipped: Bool { true } }
private func label(_ text: String, _ rect: NSRect, secondary: Bool = false, bold: Bool = false) -> NSTextField {
    let l = NSTextField(labelWithString: text); l.frame = rect; l.font = bold ? .boldSystemFont(ofSize: 13) : .systemFont(ofSize: secondary ? 11 : 13); l.textColor = secondary ? .secondaryLabelColor : .labelColor; l.lineBreakMode = .byTruncatingTail; return l
}
private func button(_ title: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ target: AnyObject, _ action: Selector) -> NSButton {
    let b = NSButton(title: title, target: target, action: action); b.bezelStyle = .rounded; b.frame = NSRect(x:x,y:y,width:w,height:28); return b
}
struct OutputDevice {
    let name: String
    let uid: String
    static func available() -> [OutputDevice] {
        var devices = [OutputDevice(name: "System default", uid: "")]
        let count = np_device_count()
        guard count > 1 else { return devices }
        for i in 1..<count {
            var name = [CChar](repeating: 0, count: 1024), uid = [CChar](repeating: 0, count: 1024)
            let ok = name.withUnsafeMutableBufferPointer { n in uid.withUnsafeMutableBufferPointer { u in np_device_info(i, n.baseAddress, n.count, u.baseAddress, u.count) } }
            guard ok else { continue }
            let id = String(cString: uid)
            if !id.isEmpty && !devices.contains(where: { $0.uid == id }) { devices.append(OutputDevice(name: String(cString: name), uid: id)) }
        }
        return devices
    }
}
final class AdvancedSettingsModel {
    var preferences: AdvancedPreferences
    let onSave: (AdvancedPreferences) -> Void
    init(_ p: AdvancedPreferences, onSave: @escaping (AdvancedPreferences) -> Void) { preferences = p; self.onSave = onSave }
    func save(_ p: AdvancedPreferences) { preferences = p; onSave(p) }
}
final class NetworkSettingsView: NSObject {
    let view: NSView = AdvancedView(frame: NSRect(x:0,y:0,width:508,height:540))
    private let model: AdvancedSettingsModel
    private var fields: [String: NSTextField] = [:]
    private var popups: [String: NSPopUpButton] = [:]
    private let asynchronous = NSButton(checkboxWithTitle: "Asynchronous file reading", target: nil, action: nil)
    private let stereo = NSButton(checkboxWithTitle: "Limit output to stereo", target: nil, action: nil)
    private let devices = NSPopUpButton(frame: NSRect(x:200,y:40,width:292,height:26), pullsDown:false)
    private let feedback = NSTextField(wrappingLabelWithString: "Changes apply after restarting BASSmac.")
    init(model: AdvancedSettingsModel, outputs: [OutputDevice]) {
        self.model = model; super.init()
        func heading(_ text:String,_ y:CGFloat) { view.addSubview(label(text,NSRect(x:16,y:y,width:476,height:20),bold:true)) }
        func popup(_ key:String,_ title:String,_ options:[(Int,String)],_ y:CGFloat) {
            view.addSubview(label(title,NSRect(x:16,y:y+3,width:180,height:20)))
            let p = NSPopUpButton(frame:NSRect(x:200,y:y,width:292,height:26),pullsDown:false)
            for (v,t) in options { p.addItem(withTitle:t); p.lastItem?.tag = v }; p.setAccessibilityLabel(title); view.addSubview(p); popups[key] = p
        }
        func number(_ key:String,_ title:String,_ range:String,_ y:CGFloat) {
            view.addSubview(label(title,NSRect(x:16,y:y+3,width:220,height:20)))
            let f = NSTextField(frame:NSRect(x:245,y:y,width:78,height:24)); f.alignment = .right; f.setAccessibilityLabel(title); view.addSubview(f); fields[key] = f
            view.addSubview(label(range,NSRect(x:331,y:y+3,width:161,height:20),secondary:true))
        }
        heading("Core Audio output",12)
        view.addSubview(label("Output device",NSRect(x:16,y:43,width:180,height:20)))
        for item in outputs { devices.addItem(withTitle: item.name); devices.lastItem?.representedObject = item.uid }
        if !outputs.contains(where: { $0.uid == model.preferences.deviceUID }) { devices.addItem(withTitle: "Saved device unavailable"); devices.lastItem?.representedObject = model.preferences.deviceUID }
        view.addSubview(devices); devices.setAccessibilityLabel("Output device")
        popup("rate","Output sample rate",[(0,"Device's current rate")]+[44100,48000,88200,96000,176400,192000].map { ($0,"\($0) Hz") },70)
        stereo.frame = NSRect(x:16,y:100,width:476,height:24); view.addSubview(stereo)
        heading("Local files and mounted SMB / NFS shares",137)
        asynchronous.frame = NSRect(x:16,y:161,width:476,height:24); view.addSubview(asynchronous)
        popup("ahead","File read-ahead",[1,2,4,8,16,32,64].map { ($0,"\($0) MiB") },188)
        popup("disk","Network disk cache",[(0,"Off")]+[64,128,256,512,1024,2048].map { ($0,"\($0) MiB") },217)
        popup("cacheRate","Cache prefetch rate",[1,2,4,8,16].map { ($0,"Up to \($0) MiB/s") },246)
        let note = NSTextField(wrappingLabelWithString:"A temporary local cache fills gradually for the playing network file. Uncached seeks still require network I/O; no full-file RAM allocation.")
        note.frame = NSRect(x:16,y:278,width:476,height:38); note.font = .systemFont(ofSize:11); note.textColor = .secondaryLabelColor; view.addSubview(note)
        heading("Internet streams (HTTP / HTTPS / FTP)",324)
        number("netBuffer","Download buffer","1000–60000 ms",349)
        number("netPre","Initial prebuffer","0–100%",378)
        number("netTimeout","Connection timeout","1000–120000 ms",407)
        feedback.frame = NSRect(x:16,y:443,width:476,height:52); feedback.font = .systemFont(ofSize:11); feedback.textColor = .secondaryLabelColor; view.addSubview(feedback)
        view.addSubview(button("Defaults",302,506,86,self,#selector(reset))); view.addSubview(button("Apply",396,506,96,self,#selector(save)))
        load(model.preferences)
    }
    private func load(_ p: AdvancedPreferences) {
        if let item = devices.itemArray.first(where: { ($0.representedObject as? String) == p.deviceUID }) { devices.select(item) }
        for (k,v) in [("rate",p.outputRate),("ahead",p.fileReadAheadMB),("disk",p.networkDiskCacheMB),("cacheRate",p.networkCacheRateMB)] { popups[k]?.selectItem(withTag:v) }
        for (k,v) in [("netBuffer",p.internetBufferMS),("netPre",p.internetPrebufferPercent),("netTimeout",p.internetTimeoutMS)] { fields[k]?.integerValue = v }
        stereo.state = p.stereo ? .on : .off; asynchronous.state = p.asynchronousFiles ? .on : .off
    }
    @objc private func reset() { load(AdvancedPreferences()); feedback.stringValue = "Defaults loaded. Click Apply."; feedback.textColor = .secondaryLabelColor }
    @objc private func save() {
        view.window?.makeFirstResponder(nil)
        var p = model.preferences
        func num(_ k:String)->Int { Int(fields[k]?.stringValue.trimmingCharacters(in:.whitespacesAndNewlines) ?? "") ?? -1 }
        func tag(_ k:String)->Int { popups[k]?.selectedItem?.tag ?? -1 }
        p.deviceUID = devices.selectedItem?.representedObject as? String ?? ""; p.outputRate = tag("rate"); p.stereo = stereo.state == .on
        p.asynchronousFiles = asynchronous.state == .on; p.fileReadAheadMB = tag("ahead"); p.networkDiskCacheMB = tag("disk"); p.networkCacheRateMB = tag("cacheRate")
        p.internetBufferMS = num("netBuffer"); p.internetPrebufferPercent = num("netPre"); p.internetTimeoutMS = num("netTimeout")
        guard p.valid else { feedback.stringValue = "Invalid setting. Check the displayed ranges."; feedback.textColor = .systemRed; return }
        model.save(p); feedback.stringValue = "Saved. Restart BASSmac to apply these settings."; feedback.textColor = .secondaryLabelColor
    }
}
final class AddonSettingsView: NSObject {
    let view: NSView = AdvancedView(frame:NSRect(x:0,y:0,width:508,height:540))
    private let model: AdvancedSettingsModel
    private let fontField = NSTextField(frame:NSRect(x:16,y:239,width:374,height:24))
    private let voices = NSTextField(frame:NSRect(x:245,y:275,width:78,height:24))
    private let ffmpeg = NSTextField(frame:NSRect(x:16,y:358,width:374,height:24))
    private let feedback = NSTextField(wrappingLabelWithString:"SoundFont and decoder changes apply after restarting.")
    private var enabled: [String:NSButton] = [:]
    static let libraries: [(String,String)] = [("libbassmidi.dylib","MIDI"),("libbassflac.dylib","FLAC"),("libbassopus.dylib","Opus"),("libbasswebm.dylib","WebM / Matroska"),("libbassape.dylib","Monkey's Audio (APE)")]
    init(model:AdvancedSettingsModel,status:[String:String]) {
        self.model = model; super.init()
        view.addSubview(label("Native BASS decoder add-ons",NSRect(x:16,y:12,width:476,height:20),bold:true))
        for (i,pair) in Self.libraries.enumerated() {
            let y = CGFloat(37+i*29)
            let b = NSButton(checkboxWithTitle:pair.1,target:nil,action:nil); b.frame = NSRect(x:16,y:y,width:230,height:24); b.state = model.preferences.disabledAddons.contains(pair.0) ? .off : .on; view.addSubview(b); enabled[pair.0] = b
            view.addSubview(label(status[pair.0] ?? "Not loaded",NSRect(x:253,y:y+3,width:239,height:20),secondary:true))
        }
        view.addSubview(label("MIDI SoundFont (SF2, SF3, SF2PACK, SFZ)",NSRect(x:16,y:211,width:476,height:20),bold:true))
        fontField.stringValue = model.preferences.soundFont; fontField.placeholderString = "Choose a SoundFont to hear MIDI playback"; fontField.setAccessibilityLabel("SoundFont path"); view.addSubview(fontField)
        view.addSubview(button("Choose…",396,237,96,self,#selector(chooseFont)))
        view.addSubview(label("Maximum MIDI voices",NSRect(x:16,y:278,width:220,height:20))); voices.integerValue = model.preferences.midiVoices; voices.alignment = .right; view.addSubview(voices); view.addSubview(label("16–512",NSRect(x:333,y:278,width:155,height:20),secondary:true))
        view.addSubview(label("WMA fallback (native FFmpeg)",NSRect(x:16,y:321,width:476,height:20),bold:true))
        ffmpeg.stringValue = model.preferences.ffmpegPath; ffmpeg.placeholderString = "Auto-detect /opt/homebrew/bin/ffmpeg"; ffmpeg.setAccessibilityLabel("FFmpeg executable path"); view.addSubview(ffmpeg)
        view.addSubview(button("Choose…",396,356,96,self,#selector(chooseFFmpeg)))
        let desc = NSTextField(wrappingLabelWithString:"BASSWMA is Windows-only. WMA is decoded on demand to a temporary floating-point PCM file with ARM64 FFmpeg. This can take time for large files. No FFmpeg is bundled.")
        desc.frame = NSRect(x:16,y:390,width:476,height:54); desc.font = .systemFont(ofSize:11); desc.textColor = .secondaryLabelColor; view.addSubview(desc)
        feedback.frame = NSRect(x:16,y:450,width:476,height:46); feedback.font = .systemFont(ofSize:11); feedback.textColor = .secondaryLabelColor; view.addSubview(feedback)
        view.addSubview(button("Apply",396,506,96,self,#selector(save)))
    }
    @objc private func chooseFont() { let p = NSOpenPanel(); p.allowsMultipleSelection = false; p.canChooseDirectories = false; p.allowedContentTypes = ["sf2","sf3","sf2pack","sfz"].compactMap { UTType(filenameExtension: $0) }; if p.runModal() == .OK, let url = p.url { fontField.stringValue = url.path } }
    @objc private func chooseFFmpeg() { let p = NSOpenPanel(); p.allowsMultipleSelection = false; p.canChooseDirectories = false; if p.runModal() == .OK, let url = p.url { ffmpeg.stringValue = url.path } }
    @objc private func save() {
        view.window?.makeFirstResponder(nil); var p = model.preferences
        p.soundFont = fontField.stringValue.trimmingCharacters(in:.whitespacesAndNewlines); p.ffmpegPath = ffmpeg.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        p.midiVoices = Int(voices.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)) ?? -1
        p.disabledAddons = Self.libraries.map { $0.0 }.filter { enabled[$0]?.state != .on }
        guard p.valid else { feedback.stringValue = "MIDI voices must be between 16 and 512."; feedback.textColor = .systemRed; return }
        guard p.soundFont.isEmpty || FileManager.default.isReadableFile(atPath:p.soundFont) else { feedback.stringValue = "The selected SoundFont is not readable."; feedback.textColor = .systemRed; return }
        guard p.ffmpegPath.isEmpty || AudioWorker.findFFmpeg(p.ffmpegPath) != nil else { feedback.stringValue = "Select a valid ARM64 FFmpeg executable."; feedback.textColor = .systemRed; return }
        model.save(p); feedback.stringValue = "Saved. Restart BASSmac. WebM with Opus audio needs the Opus decoder enabled."; feedback.textColor = .secondaryLabelColor
    }
}
final class EffectsSettingsView: NSObject {
    let view: NSView = AdvancedView(frame:NSRect(x:0,y:0,width:508,height:540))
    private let onSave: (EffectsPreferences)->Void
    private let eq = NSButton(checkboxWithTitle:"Enable nine-band equalizer",target:nil,action:nil)
    private var bands:[NSSlider] = []
    private var bandLabels:[NSTextField] = []
    private var values:[String:NSTextField] = [:]
    private let feedback = NSTextField(wrappingLabelWithString:"All DSP is bypassed by default. Apply changes during playback; boosts may clip.")
    init(preferences:EffectsPreferences,onSave:@escaping(EffectsPreferences)->Void) {
        self.onSave = onSave; super.init()
        eq.frame = NSRect(x:16,y:10,width:476,height:25); view.addSubview(eq)
        for (i,hz) in EffectsPreferences.frequencies.enumerated() {
            let x = 20 + CGFloat(i)*52
            let freq = hz >= 1000 ? "\(hz/1000)k" : "\(hz)"
            let f = label(freq,NSRect(x:x,y:42,width:48,height:20),secondary:true); f.alignment = .center; view.addSubview(f)
            let slider = NSSlider(value:0,minValue:-15,maxValue:15,target:self,action:#selector(bandChanged(_:))); slider.frame = NSRect(x:x+12,y:64,width:24,height:100); slider.tag = i; slider.controlSize = .small; slider.setAccessibilityLabel("\(hz) Hz equalizer gain"); view.addSubview(slider); bands.append(slider)
            let v = label("0 dB",NSRect(x:x,y:169,width:48,height:17),secondary:true); v.alignment = .center; view.addSubview(v); bandLabels.append(v)
        }
        func field(_ key:String,_ title:String,_ range:String,_ y:CGFloat) {
            view.addSubview(label(title,NSRect(x:16,y:y+3,width:220,height:20))); let t = NSTextField(frame:NSRect(x:245,y:y,width:78,height:24)); t.alignment = .right; t.setAccessibilityLabel(title); view.addSubview(t); values[key] = t; view.addSubview(label(range,NSRect(x:331,y:y+3,width:161,height:20),secondary:true))
        }
        field("preamp","Preamp attenuation","−24 to 0 dB",196); field("pan","Stereo balance","−1 to +1",225)
        field("chorus","Chorus mix","0–100%",254); field("echo","Echo mix","0–100%",283); field("delay","Echo delay","1–2000 ms",312)
        field("feedback","Echo feedback","0–95%",341); field("flanger","Flanger mix","0–100%",370); field("distortion","Distortion edge","0–100%",399)
        field("reverb","Reverb level (−96 off)","−96 to 0 dB",428); field("reverbTime","Reverb decay","1–3000 ms",457)
        feedback.frame = NSRect(x:16,y:487,width:282,height:44); feedback.font = .systemFont(ofSize:10); feedback.textColor = .secondaryLabelColor; view.addSubview(feedback)
        view.addSubview(button("Reset",302,506,86,self,#selector(reset))); view.addSubview(button("Apply",396,506,96,self,#selector(save)))
        load(preferences)
    }
    private func load(_ p:EffectsPreferences) {
        eq.state = p.eqEnabled ? .on : .off
        for i in bands.indices { bands[i].doubleValue = p.gains[i]; bandChanged(bands[i]) }
        for (k,v) in [("preamp",p.preamp),("pan",p.pan),("chorus",p.chorus),("echo",p.echo),("delay",p.echoDelay),("feedback",p.echoFeedback),("flanger",p.flanger),("distortion",p.distortion),("reverb",p.reverb),("reverbTime",p.reverbTime)] { values[k]?.stringValue = String(format:"%g",v) }
    }
    @objc private func bandChanged(_ s:NSSlider) { bandLabels[s.tag].stringValue = String(format:"%+.1f",s.doubleValue) + " dB" }
    @objc private func reset() { load(EffectsPreferences()); feedback.stringValue = "Defaults loaded. Apply to bypass DSP."; feedback.textColor = .secondaryLabelColor }
    @objc private func save() {
        view.window?.makeFirstResponder(nil)
        func n(_ k:String)->Double { Double(values[k]?.stringValue.replacingOccurrences(of:",",with:".") ?? "") ?? .nan }
        var p = EffectsPreferences(); p.eqEnabled = eq.state == .on; p.gains = bands.map(\.doubleValue); p.preamp = n("preamp"); p.pan = n("pan"); p.chorus = n("chorus"); p.echo = n("echo"); p.echoDelay = n("delay"); p.echoFeedback = n("feedback"); p.flanger = n("flanger"); p.distortion = n("distortion"); p.reverb = n("reverb"); p.reverbTime = n("reverbTime")
        guard p.valid else { feedback.stringValue = "Invalid value. Check ranges."; feedback.textColor = .systemRed; return }
        onSave(p); feedback.stringValue = "Saved; applied to current and future tracks."; feedback.textColor = .secondaryLabelColor
    }
}
