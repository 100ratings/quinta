import UIKit
import WebKit
import CryptoKit
import AVFoundation

private let github = "https://api.github.com/repos/100ratings/quinta/"
private let raw = "https://raw.githubusercontent.com/100ratings/quinta/"
private let pages = "https://100ratings.github.io/quinta/quinta2/"
private let background = UIColor(red:10/255,green:11/255,blue:13/255,alpha:1)
private let essential = ["index.html","app.js","audioPack.js","styles.css","version.json","site.webmanifest","apple-touch-icon.png","icon-192.png","icon-512.png","favicon-16x16.png","favicon-32x32.png"]
private let extensions = Set(["html","js","css","json","webmanifest","png","jpg","jpeg","webp","svg","ico","woff","woff2","mp3","wav","ogg","m4a","txt"])
private let fm = FileManager.default
private let preferenceKey="quinta.native.preferences.v2"

private enum AppError:Error {case invalid, network, storage, incompatible, interrupted}
private func validVersion(_ s:String)->Bool {s.range(of:"^[0-9]{1,6}\\.[0-9]{1,6}\\.[0-9]{1,6}$",options:.regularExpression) != nil}
private func newer(_ a:String,_ b:String)->Bool { a.compare(b,options:.numeric) == .orderedDescending }
private func json(_ data:Data)throws->[String:Any] {
    guard let object = try JSONSerialization.jsonObject(with:data) as? [String:Any] else {throw AppError.invalid}
    return object
}
private func string(_ data:Data)->String? {String(data:data,encoding:.utf8)}
private func readVersion(_ root:URL)->String? {
    guard let d=try? Data(contentsOf:root.appendingPathComponent("version.json")),let v=(try? json(d))?["version"] as? String,validVersion(v) else{return nil}
    return v
}
private func allowed(_ path:String)->Bool {
    let parts=path.split(separator:"/",omittingEmptySubsequences:false)
    return !parts.isEmpty && parts.count <= 10 && parts.allSatisfy{!$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\\") && !$0.contains("\0") && !$0.hasPrefix(".")} && extensions.contains((path as NSString).pathExtension.lowercased())
}
private func blobHash(_ data:Data)->String {
    var payload=Data("blob \(data.count)\0".utf8);payload.append(data)
    return Insecure.SHA1.hash(data:payload).map{String(format:"%02x",$0)}.joined()
}
private func uniqueReplace(_ source:String,_ old:String,_ new:String)throws->String {
    guard source.components(separatedBy:old).count==2 else{throw AppError.incompatible}
    return source.replacingOccurrences(of:old,with:new)
}
// Keep the published web files byte-for-byte in storage. Adapt only the served
// JS update path and safe-area values, without changing training or audio logic.
private func nativeAppJS(_ input:String)throws->String {
    var s=try uniqueReplace(input,"if(requestedVersion!==remoteVersion)updateApp();","if(requestedVersion!==remoteVersion && !window.__quintaInteracted)updateApp(true);")
    s=try uniqueReplace(s,"function updateApp() {","function updateApp(auto=false) {")
    s=try uniqueReplace(s,"window.location.replace(url.href);", """
    if(window.__quintaUpdate) {
      window.__quintaUpdate(remoteVersion,auto===true).then(result=>{
        updateReloading=false;
        if(result==="activated")return;
        updateVersionUI(result==="deferred"?null:"checkFailed");
      }).catch(()=>{updateReloading=false;updateVersionUI("checkFailed");});
      return;
    }
    window.location.replace(url.href);
    """)
    return s
}
private func nativeCSS(_ input:String)->String {
    var s=input
    for edge in ["top","bottom","left","right"] {
        s=s.replacingOccurrences(of:"env\\(safe-area-inset-\(edge)(?:,\\s*0px)?\\)",with:"var(--quinta-safe-\(edge),env(safe-area-inset-\(edge),0px))",options:.regularExpression)
    }
    return s
}
private func nativeAudioJS(_ input:String)throws->String {
    var s=try uniqueReplace(input,"const db=await openDatabase();\n      try {", """
    if(window.__quintaAudio){
          initialized=true;return window.__quintaAudio.count();
        }
        const db=await openDatabase();
        try {
    """)
    s=try uniqueReplace(s,"const clips=unzipMp3(buffer);", """
    const clips=unzipMp3(buffer);
        if(window.__quintaAudio){
          await window.__quintaAudio.save(clips);
          initialized=true;return clips.length;
        }
    """)
    s=try uniqueReplace(s,"async function clear() {\n    const db=await openDatabase();", """
    async function clear() {
        if(window.__quintaAudio){
          await window.__quintaAudio.clear();
          decodeGeneration++;stop();releaseUrls();clipBlobs.clear();decoded.clear();trims.clear();initialized=true;return;
        }
        const db=await openDatabase();
    """)
    s=try uniqueReplace(s,"function play(name,onDone) {", """
    function play(name,onDone) {
        if(window.__quintaAudio)return window.__quintaAudio.play(name,onDone);
    """)
    s=try uniqueReplace(s,"function stop() {", """
    function stop() {
        if(window.__quintaAudio)window.__quintaAudio.stop();
    """)
    s=try uniqueReplace(s,"function unlock() {", """
    function unlock() {
        if(window.__quintaAudio)return true;
    """)
    s=try uniqueReplace(s,"if(initialized)return urls.size;", "if(initialized)return window.__quintaAudio?window.__quintaAudio.count():urls.size;")
    s=try uniqueReplace(s,"count:()=>urls.size,", "count:()=>window.__quintaAudio?window.__quintaAudio.count():urls.size,")
    s=try uniqueReplace(s,"readyCount:()=>decoded.size,", "readyCount:()=>window.__quintaAudio?window.__quintaAudio.count():decoded.size,")
    return s
}
private func validateRelease(_ root:URL,version:String)throws {
    guard validVersion(version),readVersion(root)==version else{throw AppError.invalid}
    for f in essential {
        let u=root.appendingPathComponent(f)
        guard let d=try? Data(contentsOf:u),!d.isEmpty else{throw AppError.invalid}
    }
    let h=try String(contentsOf:root.appendingPathComponent("index.html"),encoding:.utf8)
    let j=try String(contentsOf:root.appendingPathComponent("app.js"),encoding:.utf8)
    guard h.contains("</html>"),h.contains("app.js?v=\(version)"),h.contains("styles.css?v=\(version)"),h.contains("audioPack.js?v=\(version)"),j.contains("const VERSION = \"\(version)\";") else{throw AppError.invalid}
    _=try nativeAppJS(j)
    _=try nativeAudioJS(String(contentsOf:root.appendingPathComponent("audioPack.js"),encoding:.utf8))
}
private func fetch(_ url:URL,limit:Int=12*1024*1024) async throws -> Data {
    var r=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:9)
    r.setValue("QUINTA-iOS/1.0",forHTTPHeaderField:"User-Agent")
    r.setValue("no-cache",forHTTPHeaderField:"Cache-Control")
    let (d,resp)=try await URLSession.shared.data(for:r)
    guard let http=resp as? HTTPURLResponse,http.statusCode==200,d.count<=limit,!d.isEmpty,let host=http.url?.host,["api.github.com","raw.githubusercontent.com","100ratings.github.io"].contains(host),http.url?.scheme=="https" else{throw AppError.network}
    return d
}

private final class ReleaseStore {
    let bundled:URL
    let parent:URL
    let current:URL
    let previous:URL
    let staging:URL
    private let lock=NSLock()
    private var selected:URL
    init() {
        bundled=Bundle.main.resourceURL!.appendingPathComponent("web",isDirectory:true)
        let support=fm.urls(for:.applicationSupportDirectory,in:.userDomainMask).first!
        parent=support.appendingPathComponent("QuintaWeb",isDirectory:true)
        current=parent.appendingPathComponent("current",isDirectory:true)
        previous=parent.appendingPathComponent("previous",isDirectory:true)
        staging=parent.appendingPathComponent("staging",isDirectory:true)
        selected=bundled
        try? fm.createDirectory(at:parent,withIntermediateDirectories:true)
        let bv=readVersion(bundled) ?? "0.0.0"
        func usable(_ url:URL)->String? {
            guard let v=readVersion(url),(try? validateRelease(url,version:v)) != nil else{return nil}
            return v
        }
        if usable(current)==nil,usable(previous) != nil {
            try? fm.removeItem(at:current);try? fm.moveItem(at:previous,to:current)
        }
        if let cv=usable(current),newer(cv,bv) {selected=current}
        try? fm.removeItem(at:staging)
    }
    func version()->String {lock.lock();defer{lock.unlock()};return readVersion(selected) ?? "0.0.0"}
    func webRoot()throws->URL {
        lock.lock();defer{lock.unlock()}
        let render=parent.appendingPathComponent("rendered-v2",isDirectory:true)
        let temp=parent.appendingPathComponent("render-temp",isDirectory:true)
        try? fm.removeItem(at:temp)
        try fm.copyItem(at:selected,to:temp)
        do {
            for (file,adapt) in [("app.js",nativeAppJS),("audioPack.js",nativeAudioJS),("styles.css",{ (a:String)throws->String in nativeCSS(a) })] {
                let u=temp.appendingPathComponent(file)
                let src=try String(contentsOf:u,encoding:.utf8)
                try adapt(src).write(to:u,atomically:true,encoding:.utf8)
            }
            try? fm.removeItem(at:render)
            try fm.moveItem(at:temp,to:render)
            return render
        }catch{try? fm.removeItem(at:temp);throw error}
    }
    func remoteVersion() async throws -> String {
        let url=URL(string:pages+"version.json?check=\(Int(Date().timeIntervalSince1970*1000))")!
        let object=try json(await fetch(url,limit:16384))
        guard let v=object["version"] as? String,validVersion(v) else{throw AppError.invalid}
        return v
    }
    func stage(_ version:String) async throws {
        guard validVersion(version),newer(version,self.version()) else{throw AppError.invalid}
        if (try? validateRelease(staging,version:version)) != nil {return}
        try? fm.removeItem(at:staging)
        try fm.createDirectory(at:staging,withIntermediateDirectories:true)
        do {
            let branch=try json(await fetch(URL(string:github+"branches/main")!,limit:1024*1024))
            guard let commit=branch["commit"] as? [String:Any],let sha=commit["sha"] as? String,sha.range(of:"^[0-9a-f]{40}$",options:.regularExpression) != nil else{throw AppError.invalid}
            let tree=try json(await fetch(URL(string:github+"git/trees/"+sha+"?recursive=1")!,limit:8*1024*1024))
            guard (tree["truncated"] as? Bool)==false,let entries=tree["tree"] as? [[String:Any]] else{throw AppError.invalid}
            var total=0,seen=Set<String>()
            for e in entries {
                guard e["type"] as? String=="blob",let full=e["path"] as? String,full.hasPrefix("quinta2/") else{continue}
                let path=String(full.dropFirst("quinta2/".count))
                if !allowed(path) || path=="README.md" {continue}
                guard let size=e["size"] as? Int,size>0,size<=12*1024*1024,let digest=e["sha"] as? String,digest.count==40,seen.insert(path).inserted else{throw AppError.invalid}
                total += size
                guard total<=40*1024*1024,seen.count<=250 else{throw AppError.invalid}
                let url=URL(string:raw+sha+"/quinta2/")!.appendingPathComponent(path)
                let d=try await fetch(url,limit:12*1024*1024)
                guard d.count==size,blobHash(d)==digest else{throw AppError.invalid}
                let output=staging.appendingPathComponent(path)
                try fm.createDirectory(at:output.deletingLastPathComponent(),withIntermediateDirectories:true)
                try d.write(to:output,options:.atomic)
            }
            try validateRelease(staging,version:version)
        }catch {
            try? fm.removeItem(at:staging);throw error
        }
    }
    func activate(_ version:String)throws {
        lock.lock();defer{lock.unlock()}
        guard newer(version,readVersion(selected) ?? "0.0.0") else{throw AppError.invalid}
        try validateRelease(staging,version:version)
        try? fm.removeItem(at:previous)
        let existed=fm.fileExists(atPath:current.path)
        if existed {try fm.moveItem(at:current,to:previous)}
        do {try fm.moveItem(at:staging,to:current);selected=current}
        catch {
            if existed {try? fm.moveItem(at:previous,to:current)}
            throw error
        }
    }
    func rollbackToPrevious()->Bool {
        lock.lock();defer{lock.unlock()}
        guard selected==current else{return false}
        if let pv=readVersion(previous),(try? validateRelease(previous,version:pv)) != nil {
            try? fm.removeItem(at:current);if (try? fm.moveItem(at:previous,to:current)) != nil {selected=current;return true}
        }
        try? fm.removeItem(at:current);selected=bundled;return true
    }
}

private final class AudioStore {
    private let root:URL
    private let current:URL
    private let stage:URL
    private let previous:URL
    private var expected=Set<String>()
    private var received=Set<String>()
    private var total=0
    init(){
        root=fm.urls(for:.applicationSupportDirectory,in:.userDomainMask).first!.appendingPathComponent("QuintaAudio",isDirectory:true)
        current=root.appendingPathComponent("current",isDirectory:true)
        stage=root.appendingPathComponent("staging",isDirectory:true)
        previous=root.appendingPathComponent("previous",isDirectory:true)
        try? fm.createDirectory(at:root,withIntermediateDirectories:true)
        if !fm.fileExists(atPath:current.path),fm.fileExists(atPath:previous.path){try? fm.moveItem(at:previous,to:current)}
        try? fm.removeItem(at:stage)
    }
    private func safe(_ name:String)->Bool{name.range(of:"^(?:[1-9][0-9]?|100|errou|mensagem_100_acertos)\\.mp3$",options:.regularExpression) != nil}
    func list()->[String]{((try? fm.contentsOfDirectory(atPath:current.path)) ?? []).filter(safe).sorted()}
    func url(_ name:String)throws->URL{
        guard safe(name) else{throw AppError.invalid}
        let u=current.appendingPathComponent(name)
        guard fm.fileExists(atPath:u.path) else{throw AppError.invalid}
        return u
    }
    func read(_ name:String)throws->String{
        let d=try Data(contentsOf:url(name))
        guard d.count<=1024*1024 else{throw AppError.invalid}
        return d.base64EncodedString()
    }
    func begin(_ names:[String])throws{
        let set=Set(names)
        guard names.count==set.count,names.count<=102, names.allSatisfy(safe),(1...100).allSatisfy({set.contains("\($0).mp3")}) else{throw AppError.invalid}
        try? fm.removeItem(at:stage)
        try fm.createDirectory(at:stage,withIntermediateDirectories:true)
        expected=set;received=[];total=0
    }
    func put(_ name:String,_ encoded:String)throws{
        guard safe(name),expected.contains(name),!received.contains(name),encoded.utf8.count<=1400000,let data=Data(base64Encoded:encoded),data.count>=2,data.count<=1024*1024 else{throw AppError.invalid}
        let bytes=[UInt8](data.prefix(3))
        guard (bytes.count>=3 && bytes[0]==0x49 && bytes[1]==0x44 && bytes[2]==0x33)||(bytes[0]==0xff && (bytes[1]&0xe0)==0xe0) else{throw AppError.invalid}
        guard total+data.count<=50*1024*1024 else{throw AppError.invalid}
        try data.write(to:stage.appendingPathComponent(name),options:.atomic)
        received.insert(name);total+=data.count
    }
    func commit()throws{
        guard !expected.isEmpty,expected==received else{throw AppError.invalid}
        try? fm.removeItem(at:previous)
        let existed=fm.fileExists(atPath:current.path)
        if existed{try fm.moveItem(at:current,to:previous)}
        do{try fm.moveItem(at:stage,to:current)}catch{if existed{try? fm.moveItem(at:previous,to:current)};throw error}
        try? fm.removeItem(at:previous);expected=[];received=[];total=0
    }
    func abort(){try? fm.removeItem(at:stage);expected=[];received=[];total=0}
    func clear(){abort();try? fm.removeItem(at:current);try? fm.removeItem(at:previous)}
}
private final class NativeVoicePlayer:NSObject,AVAudioPlayerDelegate {
    private var player:AVAudioPlayer?
    private var timer:Timer?
    private var completion:((Bool)->Void)?
    private var trims:[String:(TimeInterval,TimeInterval)]=[:]
    func reset(){stop();trims.removeAll()}
    func stop(){finish(false)}
    private func finish(_ completed:Bool){
        timer?.invalidate();timer=nil
        let old=player;player=nil;old?.delegate=nil;old?.stop()
        let reply=completion;completion=nil;reply?(completed)
    }
    // Same 10 ms RMS detector and lead/tail allowance as the web player.
    private func bounds(_ url:URL,_ duration:TimeInterval)->(TimeInterval,TimeInterval) {
        if let b=trims[url.path]{return b}
        let full:(TimeInterval,TimeInterval)=(0,duration)
        guard let file=try? AVAudioFile(forReading:url),file.length>0,
              file.length<=AVAudioFramePosition(file.processingFormat.sampleRate*45),
              let buffer=AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:AVAudioFrameCount(file.length)),
              (try? file.read(into:buffer)) != nil,let channels=buffer.floatChannelData else{return full}
        let count=Int(buffer.frameLength),sr=buffer.format.sampleRate
        let window=max(1,Int((sr*0.01).rounded())),n=(count+window-1)/window
        guard n>0 else{return full}
        let ch=min(2,Int(buffer.format.channelCount));guard ch>0 else{return full}
        var levels=[Double](repeating:0,count:n)
        for c in 0..<ch{
            for i in 0..<n{
                let first=i*window,last=min(count,first+window)
                var energy=0.0
                for j in first..<last {let x=Double(channels[c][j]);energy+=x*x}
                if last>first{levels[i]+=energy/Double(last-first)/Double(ch)}
            }
        }
        levels=levels.map{sqrt($0)}
        guard let peak=levels.max(),peak>=0.003 else{return full}
        let threshold=max(0.0015,peak*0.02)
        guard let first=levels.firstIndex(where:{$0>=threshold}),let last=levels.lastIndex(where:{$0>=threshold}) else{return full}
        let offset=max(0,Double(first*window)/sr-0.03),end=min(duration,Double((last+1)*window)/sr+0.08)
        guard end-offset>=0.07 else{return full}
        let result=(offset,end-offset);trims[url.path]=result;return result
    }
    func play(_ url:URL,completion:@escaping(Bool)->Void){
        stop()
        do{
            let session=AVAudioSession.sharedInstance()
            try session.setCategory(.playback,mode:.default,options:[.mixWithOthers])
            try session.setActive(true)
            let p=try AVAudioPlayer(contentsOf:url)
            let trim=bounds(url,p.duration)
            p.delegate=self;p.currentTime=trim.0;p.prepareToPlay()
            self.player=p;self.completion=completion
            guard p.play() else{finish(false);return}
            if trim.1>0 && trim.1<p.duration-trim.0-0.01 {
                timer=Timer.scheduledTimer(withTimeInterval:trim.1,repeats:false){[weak self,weak p] _ in
                    guard let self=self,self.player===p else{return};self.finish(true)
                }
            }
        }catch{finish(false);completion(false)}
    }
    func audioPlayerDidFinishPlaying(_ player:AVAudioPlayer,successfully flag:Bool){if self.player===player{finish(flag)}}
    func audioPlayerDecodeErrorDidOccur(_ player:AVAudioPlayer,error:Error?){if self.player===player{finish(false)}}
}
private final class Controller:UIViewController,WKNavigationDelegate,WKUIDelegate,WKScriptMessageHandlerWithReply {
    private let store=ReleaseStore()
    private let audio=AudioStore()
    private let voicePlayer=NativeVoicePlayer()
    private var localRoot:URL?
    private let errorLabel=UILabel()
    private let retryButton=UIButton(type:.system)
    private var loadToken=0
    private var web:WKWebView!
    private let cover=UIView()
    private var ready=false
    private var busy=false
    private var loading=false
    private var attempts=0
    private var lastInsets:[String:Double]=[:]
    override var preferredStatusBarStyle:UIStatusBarStyle{.lightContent}
    override var supportedInterfaceOrientations:UIInterfaceOrientationMask{.portrait}
    override var shouldAutorotate:Bool{false}
    override func viewDidLoad(){
        super.viewDidLoad()
        view.backgroundColor=background
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback=true
        config.mediaTypesRequiringUserActionForPlayback=[]
        config.userContentController.addScriptMessageHandler(self,contentWorld:.page,name:"quinta")
        web=WKWebView(frame:view.bounds,configuration:config)
        web.autoresizingMask=[.flexibleWidth,.flexibleHeight]
        web.navigationDelegate=self;web.uiDelegate=self
        web.isOpaque=false;web.backgroundColor=background;web.scrollView.backgroundColor=background
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.contentInset = .zero
        web.scrollView.alwaysBounceHorizontal=false
        web.scrollView.bounces=false
        web.allowsBackForwardNavigationGestures=false
        view.addSubview(web)
        cover.backgroundColor=background;cover.frame=view.bounds;cover.autoresizingMask=[.flexibleWidth,.flexibleHeight]
        view.addSubview(cover)
        errorLabel.text="Não foi possível carregar o QUINTA"
        errorLabel.textColor = .white
        errorLabel.font = .systemFont(ofSize:17,weight:.medium)
        errorLabel.textAlignment = .center;errorLabel.numberOfLines=0
        retryButton.setTitle("Tentar novamente",for:.normal)
        retryButton.addTarget(self,action:#selector(retry),for:.touchUpInside)
        let errorStack=UIStackView(arrangedSubviews:[errorLabel,retryButton])
        errorStack.axis = .vertical;errorStack.spacing=16;errorStack.alignment = .center
        errorStack.translatesAutoresizingMaskIntoConstraints=false
        cover.addSubview(errorStack)
        NSLayoutConstraint.activate([errorStack.centerXAnchor.constraint(equalTo:cover.centerXAnchor),errorStack.centerYAnchor.constraint(equalTo:cover.centerYAnchor),errorStack.leadingAnchor.constraint(greaterThanOrEqualTo:cover.leadingAnchor,constant:24),errorStack.trailingAnchor.constraint(lessThanOrEqualTo:cover.trailingAnchor,constant:-24)])
        errorLabel.isHidden=true;retryButton.isHidden=true
        load()
    }
    @objc private func retry(){attempts=0;load()}
    private func layout()->[String:Double] {
        let a=view.safeAreaInsets,b=view.window?.safeAreaInsets ?? .zero
        return ["top":Double(max(a.top,b.top)),"bottom":Double(max(a.bottom,b.bottom)),"left":Double(max(a.left,b.left)),"right":Double(max(a.right,b.right)),"width":Double(view.bounds.width),"height":Double(view.bounds.height)]
    }
    override func viewSafeAreaInsetsDidChange(){super.viewSafeAreaInsetsDidChange();publishInsets()}
    override func viewDidLayoutSubviews(){super.viewDidLayoutSubviews();publishInsets()}
    private func publishInsets(){
        guard web != nil else{return}
        let i=layout()
        guard i != lastInsets else{return}
        lastInsets=i
        if let d=try? JSONSerialization.data(withJSONObject:i),let s=string(d){web.evaluateJavaScript("window.__quintaInsets && window.__quintaInsets(\(s))",completionHandler:nil)}
    }
    private func load(){
        loadToken+=1;let token=loadToken
        voicePlayer.stop()
        ready=false;loading=true;cover.isHidden=false;web.isUserInteractionEnabled=false
        errorLabel.isHidden=true;retryButton.isHidden=true
        do{
            let root=try store.webRoot()
            localRoot=root
            let saved=UserDefaults.standard.dictionary(forKey:preferenceKey) ?? [:]
            let data=try JSONSerialization.data(withJSONObject:saved)
            let savedJSON=string(data) ?? "{}"
            let audioJSON=string(try JSONSerialization.data(withJSONObject:audio.list())) ?? "[]"
            let bridge=try String(contentsOf:Bundle.main.resourceURL!.appendingPathComponent("NativeBridge.js"),encoding:.utf8)
            let c=web.configuration.userContentController
            c.removeAllUserScripts()
            c.addUserScript(WKUserScript(source:"window.__quintaSaved = "+savedJSON+";window.__quintaAudioNames = "+audioJSON+";\n"+bridge,injectionTime:.atDocumentStart,forMainFrameOnly:true))
            web.loadFileURL(root.appendingPathComponent("index.html"),allowingReadAccessTo:root)
            // A cold WebKit process, especially on a loaded/older iPhone, may
            // need more than four seconds. Keep probing rather than masking valid content.
            DispatchQueue.main.asyncAfter(deadline:.now()+1.0){[weak self] in self?.probeReady(token:token,remaining:45)}
        }catch{fallback()}
    }
    private func showFailure(){
        loading=false;cover.isHidden=false;web.isUserInteractionEnabled=false
        errorLabel.isHidden=false;retryButton.isHidden=false
    }
    private func fallback(){
        if attempts==0,store.rollbackToPrevious(){attempts+=1;load()}
        else{showFailure()}
    }
    private func probeReady(token:Int,remaining:Int){
        DispatchQueue.main.asyncAfter(deadline:.now()+0.4){[weak self] in
            guard let self=self,self.loadToken==token,self.loading,!self.ready else{return}
            self.web.evaluateJavaScript("Boolean(document.readyState !== 'loading' && document.getElementById('number')?.getBoundingClientRect().width > 0 && document.getElementById('settingsBtn'))"){[weak self] result,error in
                guard let self=self,self.loadToken==token,self.loading,!self.ready else{return}
                if error==nil,(result as? Bool)==true {self.revealAfterInsets(token:token)}
                else if remaining>0{self.probeReady(token:token,remaining:remaining-1)}
                else{self.fallback()}
            }
        }
    }
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!){
        guard !ready else{return}
        web.evaluateJavaScript("window.__quintaBegin && window.__quintaBegin()",completionHandler:nil)
        let token=loadToken
        web.evaluateJavaScript("Boolean(document.getElementById('number')?.getBoundingClientRect().width > 0 && document.getElementById('settingsBtn'))"){[weak self] result,error in
            guard let self=self,self.loadToken==token,!self.ready else{return}
            if error==nil,(result as? Bool)==true {self.revealAfterInsets(token:token)}
        }
    }
    private func revealAfterInsets(token:Int){
        let i=layout()
        if let d=try? JSONSerialization.data(withJSONObject:i),let js=string(d){
            web.evaluateJavaScript("window.__quintaInsets && window.__quintaInsets(\(js))"){[weak self] _,_ in
                DispatchQueue.main.asyncAfter(deadline:.now()+0.10){
                    guard let self=self,self.loadToken==token,!self.ready else{return};self.reveal()
                }
            }
        }else{reveal()}
    }
    func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error){if loading,(error as NSError).code != NSURLErrorCancelled{fallback()}}
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error){if loading,(error as NSError).code != NSURLErrorCancelled{fallback()}}
    func webViewWebContentProcessDidTerminate(_ webView:WKWebView){attempts=0;load()}
    private func reveal(){
        guard !ready else{return}
        ready=true;loading=false;cover.isHidden=true;web.isUserInteractionEnabled=true;attempts=0
#if SIMULATOR_TEST
        runTest()
#endif
    }
    private func trusted(_ url:URL?)->Bool{
        guard let u=url,u.isFileURL,let root=localRoot else{return false}
        return u.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(root.resolvingSymlinksInPath().standardizedFileURL.path+"/")
    }
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void){
        if trusted(action.request.url){decisionHandler(.allow);return}
        decisionHandler(.cancel)
        if let url=action.request.url,url.scheme=="https",action.navigationType == .linkActivated{UIApplication.shared.open(url)}
    }
    func webView(_ webView:WKWebView,runJavaScriptConfirmPanelWithMessage message:String,initiatedByFrame frame:WKFrameInfo,completionHandler:@escaping(Bool)->Void){
        let a=UIAlertController(title:nil,message:message,preferredStyle:.alert)
        a.addAction(UIAlertAction(title:"Cancelar",style:.cancel){_ in completionHandler(false)})
        a.addAction(UIAlertAction(title:"OK",style:.default){_ in completionHandler(true)})
        present(a,animated:true)
    }
    func webView(_ webView:WKWebView,runJavaScriptAlertPanelWithMessage message:String,initiatedByFrame frame:WKFrameInfo,completionHandler:@escaping()->Void){
        let a=UIAlertController(title:nil,message:message,preferredStyle:.alert)
        a.addAction(UIAlertAction(title:"OK",style:.default){_ in completionHandler()});present(a,animated:true)
    }
    func userContentController(_ userContentController:WKUserContentController,didReceive message:WKScriptMessage,replyHandler:@escaping(Any?,String?)->Void) {
        guard message.frameInfo.isMainFrame,let p=message.body as? [String:Any],let op=p["op"] as? String else{replyHandler(nil,"Invalid request");return}
        switch op {
        case "insets":replyHandler(layout(),nil)
        case "ready":
            let i=layout(),r=p["insets"] as? [String:Double] ?? [:]
            let stable=view.window != nil && (i["width"] ?? 0)>0 && (i["height"] ?? 0)>0 && (i["top"] ?? 0)>0 && ["top","bottom","left","right","width","height"].allSatisfy{abs((i[$0] ?? 0)-(r[$0] ?? -100))<0.6}
            if stable {reveal()}
            replyHandler(["accepted":stable,"insets":i],nil)
        case "save":
            guard let key=p["key"] as? String,["quinta2_settings_v1","quinta2_last_number_v1"].contains(key) else{replyHandler(nil,"Invalid key");return}
            var saved=UserDefaults.standard.dictionary(forKey:preferenceKey) ?? [:]
            if let value=p["value"] as? String,value.utf8.count<=2*1024*1024{saved[key]=value}
            else if p["value"] is NSNull{saved.removeValue(forKey:key)}
            else{replyHandler(nil,"Invalid value");return}
            UserDefaults.standard.set(saved,forKey:preferenceKey);replyHandler([:],nil)
        case "audioList":replyHandler(["names":audio.list()],nil)
        case "audioPlay":
            do{
                guard let name=p["name"] as? String else{throw AppError.invalid}
                let url=try audio.url(name)
                voicePlayer.play(url){ok in replyHandler(["completed":ok],nil)}
            }catch{replyHandler(["completed":false],nil)}
        case "audioStop":voicePlayer.stop();replyHandler([:],nil)
        case "audioRead":
            do{guard let name=p["name"] as? String else{throw AppError.invalid};replyHandler(["data":try audio.read(name)],nil)}catch{replyHandler(nil,"Audio unavailable")}
        case "audioBegin":
            do{guard let names=p["names"] as? [String] else{throw AppError.invalid};try audio.begin(names);replyHandler([:],nil)}catch{replyHandler(nil,"Invalid audio pack")}
        case "audioPut":
            do{guard let name=p["name"] as? String,let data=p["data"] as? String else{throw AppError.invalid};try audio.put(name,data);replyHandler([:],nil)}catch{replyHandler(nil,"Audio write failed")}
        case "audioCommit":
            do{voicePlayer.reset();try audio.commit();replyHandler(["names":audio.list()],nil)}catch{replyHandler(nil,"Audio import incomplete")}
        case "audioAbort":audio.abort();replyHandler([:],nil)
        case "audioClear":voicePlayer.reset();audio.clear();replyHandler([:],nil)
        case "version":
            Task{do{let v=try await store.remoteVersion();replyHandler(["version":v],nil)}catch{replyHandler(nil,"Offline")}}
        case "stage":
            guard !busy,let v=p["version"] as? String,validVersion(v) else{replyHandler(nil,"Invalid update");return}
            busy=true
            Task{do{try await store.stage(v);busy=false;replyHandler(["staged":true],nil)}catch{busy=false;replyHandler(nil,"Update unavailable")}}
        case "activate":
            guard !busy,let v=p["version"] as? String,validVersion(v),UIApplication.shared.applicationState == .active else{replyHandler(nil,"Update not ready");return}
            let auto=p["auto"] as? Bool ?? false
            if auto{
                web.evaluateJavaScript("Boolean(window.__quintaInteracted)"){[weak self] value,error in
                    guard let self=self,error==nil,(value as? Bool)==false else{replyHandler(["activated":false],nil);return}
                    self.activate(v,reply:replyHandler)
                }
            }else{activate(v,reply:replyHandler)}
        default:replyHandler(nil,"Unknown request")
        }
    }
    private func activate(_ v:String,reply:@escaping(Any?,String?)->Void){
        guard !busy else{reply(nil,"Update running");return}
        do{try store.activate(v);reply(["activated":true],nil);attempts=0;load()}
        catch{reply(nil,"Could not activate release")}
    }
#if SIMULATOR_TEST
    private var testRan=false
    private func runTest(){
        guard ProcessInfo.processInfo.arguments.contains("--quinta-self-test"),!testRan else{return};testRan=true
        web.callAsyncJavaScript("""
            const version=document.querySelector('#versionText')?.textContent;
            const elems=['number','leftBtn','rightBtn','settingsBtn','nextBtn'];
            const bounds=elems.map(id=>{const e=document.getElementById(id);if(!e)return {id,missing:true};let r=e.getBoundingClientRect();return {id,x:r.x,y:r.y,w:r.width,h:r.height,inside:r.left>=-1&&r.right<=innerWidth+1};});
            let storage=false,previous=false,audioStore=false,previousAudio=false,stable=false,played=false,imported=false,audioError="";
            try {
              const old=localStorage.getItem('quinta2_last_number_v1');previous=!!window.__quintaSaved?.quinta2_last_number_v1;
              localStorage.setItem('quinta2_last_number_v1',old||'33');storage=!!localStorage.getItem('quinta2_last_number_v1');
            }catch(e){}
            try {
               const ask=(op,extra={})=>window.webkit.messageHandlers.quinta.postMessage({op,...extra});
               const list=await ask('audioList');previousAudio=list.names.length===100;
               const initialCount=window.QuintaAudioPack.count();
               if(!previousAudio){
                  const bytes=Uint8Array.from(atob(clip),c=>c.charCodeAt(0)),enc=new TextEncoder();
                  const chunks=[],headers=[];let offset=0;
                  const buf=n=>new Uint8Array(n),v=b=>new DataView(b.buffer);
                  let crc=0xffffffff;for(const x of bytes){crc^=x;for(let i=0;i<8;i++)crc=(crc>>>1)^((crc&1)?0xedb88320:0);}
                  crc=(crc^0xffffffff)>>>0;
                  for(let i=1;i<=100;i++){
                     const name=enc.encode(i+'.mp3'),l=buf(30+name.length),h=buf(46+name.length);
                     v(l).setUint32(0,0x04034b50,true);v(l).setUint16(4,20,true);v(l).setUint32(14,crc,true);v(l).setUint32(18,bytes.length,true);v(l).setUint32(22,bytes.length,true);v(l).setUint16(26,name.length,true);l.set(name,30);
                     v(h).setUint32(0,0x02014b50,true);v(h).setUint16(4,20,true);v(h).setUint16(6,20,true);v(h).setUint32(16,crc,true);v(h).setUint32(20,bytes.length,true);v(h).setUint32(24,bytes.length,true);v(h).setUint16(28,name.length,true);v(h).setUint32(42,offset,true);h.set(name,46);
                     chunks.push(l,bytes);headers.push(h);offset+=l.length+bytes.length;
                  }
                  const end=buf(22);v(end).setUint32(0,0x06054b50,true);v(end).setUint16(8,100,true);v(end).setUint16(10,100,true);v(end).setUint32(12,headers.reduce((n,h)=>n+h.length,0),true);v(end).setUint32(16,offset,true);
                  imported=(await window.QuintaAudioPack.importZip(new Blob([...chunks,...headers,end],{type:"application/zip"})))===100;
               }else{imported=initialCount===100;}
               audioStore=(await ask('audioList')).names.length===100 && (await ask('audioRead',{name:'33.mp3'})).data===clip && window.QuintaAudioPack.count()===100 && (await window.QuintaAudioPack.init())===100;
               played=await new Promise(resolve=>{
                 const t=setTimeout(()=>resolve(false),10000);if(!window.QuintaAudioPack.play('33.mp3',ok=>{clearTimeout(t);resolve(ok===true);})) {clearTimeout(t);resolve(false);}
               });
            }catch(e){audioError=String(e);}
            const rect=()=>elems.map(id=>{let r=document.getElementById(id)?.getBoundingClientRect();return r?[r.x,r.y,r.width,r.height]:[]});
            let one=rect();await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));let two=rect();
            stable=one.every((a,i)=>a.every((v,j)=>Math.abs(v-two[i][j])<.5));
            return {version,bounds,storage,previous,audioStore,previousAudio,imported,played,audioError,stable,width:innerWidth,height:innerHeight,number:document.querySelector('#number')?.textContent};
            """,arguments:["clip":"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A0gBwAAAVVVVVVVVVVVVVVVVVVVVVVVVVVVMQU1FMy4xMDBVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVX/80DEZQAAA0gAAAAAVVVVVVVVVVVVVVVVVVVVVVVVVUxBTUUzLjEwMFVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVf/zQsSjAAADSAAAAABVVVVVVVVVVVVVVVVVVVVVVVVVVUxBTUUzLjEwMFVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVf/zQMSkAAADSAAAAABVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV//NCxKMAAANIAAAAAFVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV"],in:nil,in:.page){result in
            let report:[String:Any]
            switch result{case .success(let obj):report=(obj as? [String:Any]) ?? ["error":"invalid result"];case .failure(let e):report=["error":e.localizedDescription]}
            if let d=try? JSONSerialization.data(withJSONObject:report,options:.prettyPrinted),let dir=fm.urls(for:.documentDirectory,in:.userDomainMask).first{try? d.write(to:dir.appendingPathComponent("qa.json"),options:.atomic)}
        }
    }
#endif
}

@main final class AppDelegate:UIResponder,UIApplicationDelegate {
    var window:UIWindow?
    func application(_ application:UIApplication,didFinishLaunchingWithOptions launchOptions:[UIApplication.LaunchOptionsKey:Any]?=nil)->Bool{
        let w=UIWindow(frame:UIScreen.main.bounds)
        w.backgroundColor=background;w.rootViewController=Controller();w.makeKeyAndVisible();window=w
        return true
    }
    func application(_ application:UIApplication,supportedInterfaceOrientationsFor window:UIWindow?)->UIInterfaceOrientationMask{.portrait}
}
