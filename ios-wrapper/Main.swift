import UIKit
import WebKit
import Network
import CryptoKit

private let port:UInt16 = 28361
private let base = "http://127.0.0.1:\(port)"
private let github = "https://api.github.com/repos/100ratings/quinta/"
private let raw = "https://raw.githubusercontent.com/100ratings/quinta/"
private let pages = "https://100ratings.github.io/quinta/quinta2/"
private let background = UIColor(red:10/255,green:11/255,blue:13/255,alpha:1)
private let essential = ["index.html","app.js","audioPack.js","styles.css","version.json","site.webmanifest","apple-touch-icon.png","icon-192.png","icon-512.png","favicon-16x16.png","favicon-32x32.png"]
private let extensions = Set(["html","js","css","json","webmanifest","png","jpg","jpeg","webp","svg","ico","woff","woff2","mp3","wav","ogg","m4a","txt"])
private let fm = FileManager.default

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
    func data(_ path:String)throws->Data {
        lock.lock();defer{lock.unlock()}
        let data=try Data(contentsOf:selected.appendingPathComponent(path))
        if path=="app.js" {
            guard let js=string(data) else{throw AppError.invalid}
            return Data(try nativeAppJS(js).utf8)
        }
        if path=="styles.css" {
            guard let css=string(data) else{throw AppError.invalid}
            return Data(nativeCSS(css).utf8)
        }
        return data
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

private final class LoopbackServer {
    let store:ReleaseStore
    let queue=DispatchQueue(label:"com.demianmax.quinta.local-http",qos:.userInitiated)
    private var listener:NWListener?
    init(store:ReleaseStore){self.store=store}
    func start(_ completion:@escaping(Bool)->Void) {
        do {
            let p=NWParameters.tcp
            p.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:NWEndpoint.Port(rawValue:port)!)
            p.requiredInterfaceType = .loopback
            let l=try NWListener(using:p,on:NWEndpoint.Port(rawValue:port)!)
            listener=l
            l.newConnectionHandler={[weak self] conn in self?.accept(conn)}
            l.stateUpdateHandler={state in
                switch state {case .ready:DispatchQueue.main.async{completion(true)}
                case .failed:DispatchQueue.main.async{completion(false)}
                default:break}
            }
            l.start(queue:queue)
        }catch{completion(false)}
    }
    private func accept(_ c:NWConnection) {
        c.start(queue:queue); read(c,buffer:Data())
        queue.asyncAfter(deadline:.now()+10){c.cancel()}
    }
    private func read(_ c:NWConnection,buffer:Data) {
        c.receive(minimumIncompleteLength:1,maximumLength:16384){[weak self] data,_,complete,error in
            guard let self=self,error==nil else{c.cancel();return}
            var all=buffer;if let data=data{all.append(data)}
            guard all.count<=16384 else{self.respond(c,code:400,mime:"text/plain",body:Data());return}
            if let range=all.range(of:Data("\r\n\r\n".utf8)),let header=String(data:all[..<range.lowerBound],encoding:.utf8){self.handle(c,header:header)}
            else if complete{c.cancel()}else{self.read(c,buffer:all)}
        }
    }
    private func handle(_ c:NWConnection,header:String) {
        let lines=header.components(separatedBy:"\r\n")
        let first=lines.first?.split(separator:" ") ?? []
        let host=lines.dropFirst().first{$0.lowercased().hasPrefix("host:")}?.dropFirst(5).trimmingCharacters(in:.whitespaces)
        guard first.count==3,["GET","HEAD"].contains(String(first[0])),host=="127.0.0.1:\(port)",first[1].hasPrefix("/"),!first[1].hasPrefix("//"),
              let u=URLComponents(string:base+String(first[1])),let path=u.percentEncodedPath.removingPercentEncoding else{respond(c,code:400,mime:"text/plain",body:Data());return}
        let file=path=="/" ? "index.html":String(path.dropFirst())
        guard allowed(file) else{respond(c,code:404,mime:"text/plain",body:Data());return}
        do {
            let data=try store.data(file)
            let ext=(file as NSString).pathExtension.lowercased()
            let mime=["html":"text/html; charset=utf-8","css":"text/css; charset=utf-8","js":"text/javascript; charset=utf-8","json":"application/json","webmanifest":"application/manifest+json","png":"image/png","jpg":"image/jpeg","jpeg":"image/jpeg","webp":"image/webp","svg":"image/svg+xml","ico":"image/x-icon","woff":"font/woff","woff2":"font/woff2","mp3":"audio/mpeg","wav":"audio/wav","m4a":"audio/mp4","ogg":"audio/ogg","txt":"text/plain; charset=utf-8"][ext] ?? "application/octet-stream"
            respond(c,code:200,mime:mime,body:data,head:first[0]=="HEAD")
        }catch{respond(c,code:404,mime:"text/plain",body:Data())}
    }
    private func respond(_ c:NWConnection,code:Int,mime:String,body:Data,head:Bool=false) {
        let reason=code==200 ? "OK":code==404 ? "Not Found":"Bad Request"
        var response=Data("HTTP/1.1 \(code) \(reason)\r\nContent-Type: \(mime)\r\nContent-Length: \(body.count)\r\nConnection: close\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n\r\n".utf8)
        if !head{response.append(body)}
        c.send(content:response,completion:.contentProcessed{_ in c.cancel()})
    }
}

private final class Controller:UIViewController,WKNavigationDelegate,WKUIDelegate,WKScriptMessageHandlerWithReply {
    private let store=ReleaseStore()
    private var server:LoopbackServer!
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
        let bridge=(try? String(contentsOf:Bundle.main.resourceURL!.appendingPathComponent("NativeBridge.js"),encoding:.utf8)) ?? ""
        config.userContentController.addUserScript(WKUserScript(source:bridge,injectionTime:.atDocumentStart,forMainFrameOnly:true))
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
        server=LoopbackServer(store:store)
        server.start{[weak self] ok in
            guard let self=self else{return}
            if ok{self.load()}else{self.showFailure()}
        }
    }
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
        ready=false;loading=true;cover.isHidden=false;web.isUserInteractionEnabled=false
        let req=URLRequest(url:URL(string:base+"/index.html?v="+store.version())!,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:10)
        web.load(req)
    }
    private func showFailure(){
        loading=false;cover.isHidden=true;web.isUserInteractionEnabled=true
        let alert=UIAlertController(title:"QUINTA",message:"Não foi possível abrir o conteúdo local. Feche e abra o aplicativo novamente.",preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:"OK",style:.default))
        if presentedViewController==nil{present(alert,animated:true)}
    }
    private func fallback(){
        if attempts==0,store.rollbackToPrevious(){attempts+=1;load()}
        else{showFailure()}
    }
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!){
        if !ready{
            // JS measures its own critical controls and confirms the native safe areas.
            web.evaluateJavaScript("window.__quintaBegin && window.__quintaBegin()",completionHandler:nil)
            let current=web.url
            DispatchQueue.main.asyncAfter(deadline:.now()+2.5){[weak self] in
                guard let self=self,!self.ready,self.loading,self.web.url==current else{return}
                self.web.evaluateJavaScript("Boolean(document.getElementById('number') && document.getElementById('settingsBtn'))"){result,error in
                    if error==nil,(result as? Bool)==true{self.reveal()}else{self.fallback()}
                }
            }
        }
    }
    func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error){if loading{fallback()}}
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error){if loading{fallback()}}
    func webViewWebContentProcessDidTerminate(_ webView:WKWebView){attempts=0;load()}
    private func reveal(){
        guard !ready else{return}
        ready=true;loading=false;cover.isHidden=true;web.isUserInteractionEnabled=true;attempts=0
#if SIMULATOR_TEST
        runTest()
#endif
    }
    private func trusted(_ url:URL?)->Bool{url?.scheme=="http" && url?.host=="127.0.0.1" && url?.port==Int(port)}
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
        guard message.frameInfo.isMainFrame,trusted(message.frameInfo.request.url),let p=message.body as? [String:Any],let op=p["op"] as? String else{replyHandler(nil,"Invalid request");return}
        switch op {
        case "insets":replyHandler(layout(),nil)
        case "ready":
            let i=layout(),r=p["insets"] as? [String:Double] ?? [:]
            let stable=view.window != nil && (i["width"] ?? 0)>0 && (i["height"] ?? 0)>0 && (i["top"] ?? 0)>0 && ["top","bottom","left","right","width","height"].allSatisfy{abs((i[$0] ?? 0)-(r[$0] ?? -100))<0.6}
            if stable {reveal()}
            replyHandler(["accepted":stable,"insets":i],nil)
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
            let storage=false,previous=false,idb=false,previousIDB=false,stable=false;
            try {previous=localStorage.getItem('__quinta_test')==='ok';localStorage.setItem('__quinta_test','ok');storage=localStorage.getItem('__quinta_test')==='ok';}catch(e){}
            try {const db=await new Promise((resolve,reject)=>{let r=indexedDB.open('__quinta_test_db',1);r.onupgradeneeded=()=>r.result.createObjectStore('test');r.onsuccess=()=>resolve(r.result);r.onerror=reject;});
              previousIDB=await new Promise((resolve,reject)=>{let r=db.transaction('test').objectStore('test').get('persist');r.onsuccess=()=>resolve(r.result==='ok');r.onerror=reject;});
              await new Promise((resolve,reject)=>{let t=db.transaction('test','readwrite');t.objectStore('test').put('ok','persist');t.oncomplete=resolve;t.onerror=reject;});
              db.close();idb=true;}catch(e){}
            const rect=()=>elems.map(id=>{let r=document.getElementById(id)?.getBoundingClientRect();return r?[r.x,r.y,r.width,r.height]:[]});
            let one=rect();await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));let two=rect();
            stable=one.every((a,i)=>a.every((v,j)=>Math.abs(v-two[i][j])<.5));
            return {version,bounds,storage,previous,idb,previousIDB,stable,width:innerWidth,height:innerHeight,number:document.querySelector('#number')?.textContent};
            """,arguments:[:],in:nil,in:.page){result in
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
