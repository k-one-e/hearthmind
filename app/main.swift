// Hearthmind: native window around the local Open WebUI started by the installer's launchd agents.
// Build with ./build.sh in this folder.
import AppKit
import WebKit

let supportDir = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/Hearthmind")

/// A value from config.env, if set.
func configValue(_ key: String) -> String? {
    guard let text = try? String(contentsOf: supportDir.appendingPathComponent("config.env"), encoding: .utf8) else { return nil }
    var value: String?
    for line in text.split(separator: "\n") where line.hasPrefix(key + "=") {
        let v = line.dropFirst(key.count + 1).trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        if !v.isEmpty { value = v }
    }
    return value
}

/// Chat server port from config.env (HM_WEBUI_PORT), defaulting to the installer's 8765.
let chatURL = URL(string: "http://127.0.0.1:\(Int(configValue("HM_WEBUI_PORT") ?? "") ?? 8765)")!
let editorBase = URL(string: "http://127.0.0.1:\(Int(configValue("HM_EDITOR_PORT") ?? "") ?? 11438)")!
let editorPasswordFile = supportDir.appendingPathComponent("data/.editor_password")

final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    var window: NSWindow!
    var webView: WKWebView!          // the chat
    var editorView: WKWebView!       // VS Code (code-server), left of the chat
    var splitView: NSSplitView!
    var pendingEditorURL: URL?
    var editorLoginAttempts = 0
    var editorRetries = 0

    /// The editor is available when it's installed and not switched off in config.env.
    var editorEnabled: Bool {
        configValue("HM_EDITOR") != "off" && FileManager.default.fileExists(atPath: editorPasswordFile.path)
    }

    func makeWebView(editor: Bool = false) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        // Voice mode plays spoken replies without a click on each one.
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        if editor {
            // WebKit clips VS Code's menu bar dropdowns to the 35 px title bar, so they open but stay
            // invisible. Letting the title bar overflow makes them draw normally.
            let css = """
            .monaco-workbench .part.titlebar, .monaco-workbench .part.titlebar > .titlebar-container,
            .monaco-workbench .part.titlebar .menubar,
            .monaco-workbench .split-view-view:has(> .part.titlebar) { overflow: visible !important; }
            .monaco-workbench .split-view-view:has(> .part.titlebar) { z-index: 2550 !important; }
            """
            let js = "(() => { const s = document.createElement('style'); s.textContent = `\(css)`; (document.head || document.documentElement).appendChild(s); })();"
            config.userContentController.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.setValue(false, forKey: "drawsBackground")
        return view
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()

        webView = makeWebView()
        webView.allowsBackForwardNavigationGestures = true
        editorView = makeWebView(editor: true)

        splitView = NSSplitView()
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.addArrangedSubview(editorView)
        splitView.addArrangedSubview(webView)
        splitView.autosaveName = "HearthmindEditorChatSplit"

        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1500, height: 900),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        window.title = "Hearthmind"
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(red: 0.09, green: 0.09, blue: 0.09, alpha: 1)
        window.contentView = splitView
        window.center()
        window.setFrameAutosaveName("HearthmindMainWindow")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        let showEditor = editorEnabled && (UserDefaults.standard.object(forKey: "editorVisible") as? Bool ?? true)
        setEditorVisible(showEditor, remember: false)
        if showEditor && splitView.subviews[0].frame.width < 50 {
            splitView.setPosition(window.frame.width * 0.6, ofDividerAt: 0)  // first launch: 60 % editor
        }

        showStatus("Starting Hearthmind…")
        startServices()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    // MARK: Services

    /// Runs start-services.sh (ensures Ollama + Open WebUI are up), then loads the chat.
    func startServices() {
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = [supportDir.appendingPathComponent("bin/start-services.sh").path]
            var ok = false
            do { try p.run(); p.waitUntilExit(); ok = p.terminationStatus == 0 } catch {}
            DispatchQueue.main.async {
                if ok {
                    self.webView.load(URLRequest(url: chatURL))
                    if self.editorEnabled && !self.editorView.isHidden {
                        self.openInEditor(UserDefaults.standard.string(forKey: "editorFolder") ?? self.workspace)
                    }
                } else {
                    self.showStatus("Hearthmind could not start its chat server.<br><small>Logs: ~/Library/Logs/Hearthmind — press ⌘R to retry.</small>")
                }
            }
        }
    }

    // MARK: Editor (code-server)

    /// Opens a folder in the editor, signing in first if needed (see webView(_:didFinish:)).
    func openInEditor(_ folder: String) {
        guard editorEnabled else { return }
        setEditorVisible(true)
        UserDefaults.standard.set(folder, forKey: "editorFolder")
        var c = URLComponents(url: editorBase, resolvingAgainstBaseURL: false)!
        c.path = "/"
        c.queryItems = [URLQueryItem(name: "folder", value: folder)]
        pendingEditorURL = c.url
        editorLoginAttempts = 0
        editorRetries = 0
        editorView.load(URLRequest(url: c.url!))
    }

    func signInToEditor() {
        guard let password = try? String(contentsOf: editorPasswordFile, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        var form = URLComponents()
        form.queryItems = [URLQueryItem(name: "password", value: password), URLQueryItem(name: "base", value: ".")]
        var req = URLRequest(url: editorBase.appendingPathComponent("login"))
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        editorView.load(req)
    }

    func setEditorVisible(_ visible: Bool, remember: Bool = true) {
        editorView.isHidden = !visible
        splitView.adjustSubviews()
        if remember { UserDefaults.standard.set(visible, forKey: "editorVisible") }
    }

    @objc func toggleEditor(_ sender: Any?) {
        guard editorEnabled else {
            let a = NSAlert()
            a.messageText = "The editor isn't installed"
            a.informativeText = "Run the Hearthmind installer again (with HM_EDITOR=\"on\" in config.env) to add it."
            a.beginSheetModal(for: window)
            return
        }
        if editorView.isHidden {
            openInEditor(UserDefaults.standard.string(forKey: "editorFolder") ?? workspace)
        } else {
            setEditorVisible(false)
        }
    }

    func showEditorStatus(_ text: String) {
        editorView.loadHTMLString("""
        <html><body style="margin:0;height:100vh;display:flex;align-items:center;justify-content:center;
        background:#1f1f1f;color:#bbb;font:14px -apple-system;text-align:center">\(text)</body></html>
        """, baseURL: nil)
    }

    func showStatus(_ text: String) {
        let html = """
        <html><body style="margin:0;height:100vh;display:flex;align-items:center;justify-content:center;
        background:#171717;color:#bbb;font:15px -apple-system;text-align:center">\(text)</body></html>
        """
        webView.loadHTMLString(html, baseURL: nil)
    }

    @objc func reload(_ sender: Any?) {
        if webView.url?.host == chatURL.host { webView.reload() } else { showStatus("Starting Hearthmind…"); startServices() }
    }

    // MARK: Menu

    func buildMenu() {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let m = NSMenu(title: title)
            items.forEach { m.addItem($0) }
            let top = NSMenuItem(); top.submenu = m; main.addItem(top)
        }
        func item(_ t: String, _ a: Selector?, _ k: String, _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k); i.keyEquivalentModifierMask = mods; return i
        }
        add("Hearthmind", [
            item("About Hearthmind", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""),
            .separator(),
            item("Hide Hearthmind", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            .separator(),
            item("Quit Hearthmind", #selector(NSApplication.terminate(_:)), "q"),
        ])
        add("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        add("View", [
            item("Reload Chat", #selector(reload(_:)), "r"),
            item("Show/Hide Editor", #selector(toggleEditor(_:)), "e", [.command, .option]),
            .separator(),
            item("Back", #selector(WKWebView.goBack(_:)), ""),
            item("Forward", #selector(WKWebView.goForward(_:)), ""),
            .separator(),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])
        // ⌘W stays free for closing editor tabs, as in VS Code.
        add("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Close Window", #selector(NSWindow.performClose(_:)), "w", [.command, .shift]),
        ])
        // Projects: folders the coding agent may change. Rebuilt each time it opens.
        let projects = NSMenuItem()
        projects.submenu = NSMenu(title: "Projects")
        projects.submenu?.delegate = self
        main.insertItem(projects, at: 3)
        NSApp.mainMenu = main
    }

    // MARK: Project folders (writable for the coding agent; see runtime/run-terminal.sh)

    let projectsFile = supportDir.appendingPathComponent("project-folders")
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    var workspace: String {
        var path = home + "/Hearthmind"
        if let text = try? String(contentsOf: supportDir.appendingPathComponent("config.env"), encoding: .utf8) {
            for line in text.split(separator: "\n") where line.hasPrefix("HM_WORKSPACE=") {
                let v = line.dropFirst("HM_WORKSPACE=".count).trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
                if !v.isEmpty { path = v }
            }
        }
        return path
    }

    func loadProjects() -> [String] {
        let text = (try? String(contentsOf: projectsFile, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    func saveProjects(_ list: [String]) {
        try? (list.joined(separator: "\n") + "\n").write(to: projectsFile, atomically: true, encoding: .utf8)
        // Restart the agent's terminal so its sandbox picks up the new folder list.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = ["kickstart", "-k", "gui/\(getuid())/io.github.k-one-e.hearthmind.terminal"]
        try? p.run()
    }

    /// Why a folder can't be a project folder, or nil if it can.
    func projectRejection(_ path: String) -> String? {
        if path == home { return "Your whole home folder can't be opened; choose a project folder inside it." }
        if !path.hasPrefix(home + "/") { return "Choose a folder inside your home folder." }
        if path == home + "/Library" || path.hasPrefix(home + "/Library/") { return "Folders in Library can't be opened." }
        if path.contains("\"") || path.contains("\\") { return "Folder names with quotes or backslashes aren't supported." }
        return nil
    }

    @objc func openProjectFolder(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Open"
        panel.message = "Choose a project folder. The AI coding agent will be able to create, change and delete files in it."
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            let path = url.standardizedFileURL.path
            let alert = NSAlert()
            if let reason = self.projectRejection(path) {
                alert.messageText = "Can't open this folder"
                alert.informativeText = reason
                alert.beginSheetModal(for: self.window)
                return
            }
            var list = self.loadProjects()
            if !list.contains(path) && path != self.workspace {
                list.append(path)
                self.saveProjects(list)
            }
            self.openInEditor(path)
            alert.messageText = "“\(url.lastPathComponent)” is now a project folder"
            alert.informativeText = "It's open in the editor. To let the AI work on it, select the Hearthmind machine in a chat and choose this folder with the folder button next to it."
            alert.beginSheetModal(for: self.window)
        }
    }

    @objc func openProjectInEditor(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        openInEditor(path)
    }

    @objc func showProjectInFinder(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
    }

    @objc func removeProject(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        saveProjects(loadProjects().filter { $0 != path })
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu.title == "Projects" else { return }
        menu.removeAllItems()
        let open = NSMenuItem(title: "Open Project Folder…", action: #selector(openProjectFolder(_:)), keyEquivalent: "o")
        menu.addItem(open)
        menu.addItem(.separator())
        let header = NSMenuItem(title: "Folders the agent can change", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        for path in [workspace] + loadProjects() {
            let name = path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
            let entry = NSMenuItem(title: name, action: nil, keyEquivalent: "")
            let sub = NSMenu()
            if editorEnabled {
                let edit = NSMenuItem(title: "Open in Editor", action: #selector(openProjectInEditor(_:)), keyEquivalent: "")
                edit.representedObject = path
                sub.addItem(edit)
            }
            let show = NSMenuItem(title: "Show in Finder", action: #selector(showProjectInFinder(_:)), keyEquivalent: "")
            show.representedObject = path
            sub.addItem(show)
            if path != workspace {
                let remove = NSMenuItem(title: "Remove from Hearthmind", action: #selector(removeProject(_:)), keyEquivalent: "")
                remove.representedObject = path
                sub.addItem(remove)
            }
            entry.submenu = sub
            menu.addItem(entry)
        }
    }

    // MARK: Navigation: keep the chat inside, open everything else in the default browser

    func isLocal(_ url: URL?) -> Bool {
        guard let url else { return false }
        if ["about", "blob", "data"].contains(url.scheme ?? "") { return true }
        return url.host == "127.0.0.1" || url.host == "localhost"
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.shouldPerformDownload { return decisionHandler(.download) }
        if !isLocal(action.request.url), let url = action.request.url {
            NSWorkspace.shared.open(url); return decisionHandler(.cancel)
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(response.canShowMIMEType ? .allow : .download)
    }

    // Editor: sign in automatically, then open the requested folder.
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === editorView, let url = webView.url, url.port == editorBase.port else { return }
        if url.path == "/login" {
            if editorLoginAttempts < 2 {
                editorLoginAttempts += 1
                signInToEditor()
            } else {
                showEditorStatus("The editor didn't accept its password.<br><small>Run the Hearthmind installer again.</small>")
            }
        } else if let pending = pendingEditorURL {
            pendingEditorURL = nil
            if url.query != pending.query { webView.load(URLRequest(url: pending)) }
        }
    }

    // Editor still starting (e.g. right after login): retry for a while.
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard webView === editorView, let pending = pendingEditorURL ?? webView.url, editorRetries < 30 else {
            if webView === editorView { showEditorStatus("The editor isn't running.<br><small>Logs: ~/Library/Logs/Hearthmind/editor.log</small>") }
            return
        }
        editorRetries += 1
        if editorRetries == 1 { showEditorStatus("Starting the editor…") }
        pendingEditorURL = pending
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { webView.load(URLRequest(url: pending)) }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }

    // target=_blank links
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            if isLocal(url) { webView.load(action.request) } else { NSWorkspace.shared.open(url) }
        }
        return nil
    }

    // MARK: Downloads → ~/Downloads

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let name = (suggestedFilename as NSString).deletingPathExtension
        let ext = (suggestedFilename as NSString).pathExtension
        var dest = dir.appendingPathComponent(suggestedFilename)
        var n = 1
        while FileManager.default.fileExists(atPath: dest.path) {
            dest = dir.appendingPathComponent(ext.isEmpty ? "\(name) \(n)" : "\(name) \(n).\(ext)"); n += 1
        }
        completionHandler(dest)
    }

    func downloadDidFinish(_ download: WKDownload) { NSSound(named: "Glass")?.play() }

    // MARK: File upload, JS dialogs, microphone

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.beginSheetModal(for: window) { completionHandler($0 == .OK ? panel.urls : nil) }
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = NSAlert(); a.messageText = message
        a.beginSheetModal(for: window) { _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = NSAlert(); a.messageText = message
        a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        a.beginSheetModal(for: window) { completionHandler($0 == .alertFirstButtonReturn) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let a = NSAlert(); a.messageText = prompt
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = defaultText ?? ""; a.accessoryView = field
        a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        a.beginSheetModal(for: window) { completionHandler($0 == .alertFirstButtonReturn ? field.stringValue : nil) }
    }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(origin.host == "127.0.0.1" || origin.host == "localhost" ? .grant : .deny)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
