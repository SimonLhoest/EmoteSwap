# EmoteSwap

EmoteSwap replaces selected emoji images in the local Teams desktop cache. People without the same library see the original emoji. See [Setup](Setup/README.md) for installers and publishing. The current source targets Mac 2.7.1 and Windows 2.7.

Build both apps from this directory tree. Keep the three sibling directories together.

* SharedUI/assets contains the one HTML template, stylesheet, JavaScript controller, brand image and emoji catalog. Both apps package the assets locally. No web server or external script is used.
* Windows introduces the shared UI through the local Go module and WebView2. Use the Windows README for build requirements. Run `cd Windows && bash build.sh`. The preview test accepts EMOTESWAP_TEST_HTML to export a test page without user data.
* Mac copies the same resources into its bundle. Desktop.swift adapts the Mac model to the UI messages. Run `cd Mac && bash build.sh`. The Mac tools sheet, file dialogs, menu-bar picker and signing remain native.
* For tests run `bash test.sh`, `bash test-ui.sh` and `bash test-sync.sh` from Mac. Use a Mac with a logged-in desktop session for the window tests. The tests use temporary library data. From Windows run `go test ./...` and `bash integration/check.sh` for cross-platform approval checks.

The bridge uses a per-load token and structured messages. Keep untrusted labels in textContent. Never interpolate user data into scripts. Authorize edits in the native model, including ownership checks and matching library revision. The Windows backend does not publish.

The 2.3 checks are retained as historical context. These are experimental builds. The Windows beta still needs a live Teams test on a PC.

The 2.5 prefill uses bundled asset versions for unseen assignments. Refresh slots.json with the Teams catalogue when asset versions change. Both hosts need a public emoji response in the profile. The Windows block layout still requires existing entries. A file check alone does not confirm that Teams will use a generated file.
