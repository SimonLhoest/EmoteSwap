#if EMOTESWAP_TEST
  import AppKit
  import WebKit
  import Foundation
  @main struct TestRunner {
    @MainActor static func main() {
      let app = NSApplication.shared
      app.setActivationPolicy(.prohibited)
      let work = Task { @MainActor in
        do {
          try await run()
          print("PASS EmoteSwap interface fixture")
          exit(0)
        } catch {
          print("FAIL Desktop fixture", error)
          exit(1)
        }
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 90) {
        print("FAIL UI test timeout")
        exit(1)
      }
      app.run()
      _ = work
    }
    @MainActor static func run() async throws {
      let base = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
      let m = Model()
      m.timer?.invalidate()
      defer { try? fm.removeItem(at: isolatedTestRoot) }
      let host = DesktopBridge(m) {}
      let view = host.start()
      view.frame = NSRect(x: 0, y: 0, width: 1080, height: 770)
      let window = NSWindow(
        contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
      window.contentView = view
      window.appearance = NSAppearance(named: .aqua)

      let sub = m.objectWillChange.sink { _ in host.schedule() }
      defer { sub.cancel() }
      try await Task.sleep(nanoseconds: 1_500_000_000)
      try await view.evaluateJavaScript(
        "window.issues=[]; window.byId=id=>document.getElementById(id);window.expect=(v,label)=>{if(!v)throw new Error(label)};void 0"
      )
      func js(_ code: String) async throws {
        let result =
          try await view.evaluateJavaScript(
            "(()=>{\(code);return JSON.stringify(window.issues)})()") as? String
        guard result == "[]" else {
          throw NSError(
            domain: "Interface", code: 1,
            userInfo: [NSLocalizedDescriptionKey: result ?? "No test result"])
        }
      }
      func shot(_ name: String) async throws {
        try await Task.sleep(nanoseconds: 360_000_000)
        let options = WKSnapshotConfiguration()
        options.snapshotWidth = NSNumber(value: view.bounds.width / 2)
        let image = try await view.takeSnapshot(configuration: options)
        let bmp = NSBitmapImageRep(data: image.tiffRepresentation!)!
        let output = bmp.representation(using: .png, properties: [:])!
        try output.write(to: base.appendingPathComponent(name + ".png"))
        print("\(name) \(bmp.pixelsWide) × \(bmp.pixelsHigh)")
      }

      try await js(
        "expect(!byId('welcome').hidden && byId('platform').textContent==='macOS','mac onboarding')"
      )
      try await shot("mac-start")
      // Drive the actual WebKit interface without a real folder selection or a Teams process.
      try await js("""
        window.setupState = patch => EmoteReceive({Type:'state',View:{
          Approved:'GitHub',Revision:'g',GitHub:true,Signed:true,Auto:true,CanAuto:true,
          PendingInstall:true,Items:[{Slot:"stone",Alias:"PartyBlob",Moving:true}],...patch}});
        setupState({});
        expect(!byId('setup').hidden && byId('guideNext').textContent==='Connect Cache','cache handoff');
        setupState({Connected:true});
        expect(byId('guideNext').textContent==='Restart Teams','restart offered');
        byId('guideNext').click();
        expect(byId('confirm').open && document.activeElement===byId('cancel'),'safe restart confirmation');
        byId('cancel').click();
        expect(!byId('confirm').open,'dismiss restart');
      """)
      try await shot("mac-setup")
      try await js("""
        setupState({Connected:true,Restarting:true,Busy:true,Progress:50,Status:'Verifying emoji'});
        EmoteReceive({Type:'done',Text:'tick'});
        expect(byId('setup').inert && byId('progress').textContent.includes('50%'),'progress stays visible');
        setupState({Connected:true,Stopped:true,InstallIssue:'Check your cache'});
        expect(!byId('setup').inert && byId('guideDetail').textContent==='Check your cache','recovery');
        setupState({Connected:true,PendingInstall:false,
          Result:{Layout:'Teams cache',Matched:1,Available:1,Current:24,Motion:1,Coverage:{},Incomplete:0}});
        expect(byId('guideStep').textContent==='Setup complete' && !byId('setup').inert,'verified');
      """)
      try await shot("mac-complete")
      try await js("EmoteReceive({Type:'state',View:{Approved:'',Revision:'',Items:[]}})")
      let cloud = isolatedTestRoot.appendingPathComponent("Shared emoji")
      try fm.createDirectory(at: cloud, withIntermediateDirectories: true)
      let id = try SharedLibrary.initialize(cloud)
      let inbox = isolatedTestRoot.appendingPathComponent("Shared emoji Suggestions")
      let lib = SharedLibrary(folder: cloud, id: id, suggestionsFolder: inbox)
      var index = try lib.enableApprovals(expected: ShelfIndex(uuid: id))
      try fm.createDirectory(at: inbox, withIntermediateDirectories: true)
      try lib.createInbox(index)
      let art = try Data(contentsOf: Bundle.main.resourceURL!.appendingPathComponent("wow.gif"))
      for (i, slot) in namesInGroup["Travel and places"]!.prefix(20).enumerated() {
        let entry = try Mapping.store(slot, "sample-\(i)", art, true)
        index = try lib.publish(.artwork(entry), against: index).index
      }
      _ = try lib.submit(.rename("island", "newname"), against: index)
      let session = Subscription(
        location: try SavedFolder(cloud), index: index, autoApply: false, cache: nil,
        trustedSigner: index.seal?.signer, suggestions: try SavedFolder(inbox))
      try Subscription.store(session)
      m.loadSubscription()
      try await Task.sleep(nanoseconds: 2_200_000_000)
      try await js(
        """
          expect(!byId('library').hidden,'library');
          expect(document.querySelectorAll('.emoji').length===20,'tiles');
          expect(document.querySelectorAll('.emoji img[src]').length===20,'previews');
          expect(!byId('reviewNav').hidden,'publisher');
        """)
      try await js("document.querySelector('.emoji').dispatchEvent(new MouseEvent('mouseenter'))")
      try await Task.sleep(nanoseconds: 700_000_000)
      try await js(
        "if(!matchMedia('(prefers-reduced-motion: reduce)').matches)expect(atob(document.querySelector('.emoji img').src.split(',')[1]).includes('acTL'),'hover animation')"
      )
      try await shot("mac-library")
      m.appRelease = AppRelease(tag:"2.10",filename:"fixture.zip",bytes:Data(),hash:"fixture")
      host.schedule()
      try await Task.sleep(nanoseconds:500_000_000)
      try await js("""
        expect(!byId('appUpdate').hidden && byId('updateTitle').textContent.includes('2.10'),'update prompt');
        byId('updateLater').click();
        expect(byId('appUpdate').hidden,'defer update');
      """)
      m.appRelease = nil
      host.schedule()
      window.appearance = NSAppearance(named: .darkAqua)
      try await shot("mac-dark")
      try await js("byId('reviewNav').click()")
      try await Task.sleep(nanoseconds: 700_000_000)
      try await js("expect(byId('queue').textContent.includes('Approve'),'review')")
      try await shot("mac-inbox")
      try await js(
        "byId('editLabel').click();expect(byId('slot').options.length>1600,'form');byId('kind').value='rename';byId('kind').onchange();byId('alias').value='changed';byId('submit').click();expect(byId('confirm').open,'confirmation');byId('yes').click()"
      )
      try await Task.sleep(nanoseconds: 1_500_000_000)
      try await js(
        "expect(!byId('library').hidden && byId('grid').textContent.includes('changed'),'publisher rename')"
      )
      m.publisher = false
      try await Task.sleep(nanoseconds: 300_000_000)
      try await js(
        "expect(byId('reviewNav').hidden,'contributor');byId('editLabel').click();expect(byId('submit').textContent==='Submit for review','suggest')"
      )
      m.suggestionsWritable = false
      try await Task.sleep(nanoseconds: 300_000_000)
      try await js("expect(!byId('needInbox').hidden,'viewer')")
    }
  }
#endif
