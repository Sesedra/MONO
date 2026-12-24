# MONO API compatibility register

Date of analysis: 2026-12-22

This register lists the macOS APIs relevant to MONO's modules, whether each is public or private, what it requires, which benchmarked project uses it (with the file where that was read), how risky it is, and what MONO intends to do with it.

## 1. Reading this register

- Evidence paths are relative to each project's repository as it was in December 2026.
- "Public" means declared in Apple's SDK headers. "Private" means not declared there and reached through `@_silgen_name`, `dlopen` and `dlsym`, `NSClassFromString`, a private framework path, or a hand-written header. "Undocumented" means reachable through public calls but relying on keys, names or structures Apple does not document.
- Minimum macOS values marked with an asterisk come from prior knowledge of the SDK and were not re-verified against Apple documentation in this pass. Unmarked values are supported by an availability annotation read in a benchmarked project, cited in the notes.
- Permission statements marked with an asterisk are likewise prior knowledge. Others are supported by a source comment, an entitlement file or a permission check read in a benchmarked project.
- Risk: Low means public, stable and permission-free or with a well-understood permission. Medium means public but permission-gated, deprecated, or changing across recent releases. High means private or undocumented, with breakage observed or likely.
- MONO stance: "use", "use with fallback" (the feature must degrade cleanly when the API or permission is unavailable), or "avoid".
- MONO's rule: public APIs only wherever possible. Any private API must be recorded here with a justification, isolated in its own target, resolved at run time and fail safe.

## 2. Notch geometry and overlay windows

| API / framework | Public or private | Minimum macOS | Permission | Used by (evidence) | Risk | MONO stance |
|---|---|---|---|---|---|---|
| `NSScreen.safeAreaInsets` (AppKit) | Public | 12.0 | None | boring.notch (`boringNotch/sizing/matters.swift`, guarded by `#available(macOS 12.0, *)` in `boringNotch/boringNotchApp.swift`); Rectangle (`Rectangle/General/ScreenDetection.swift`) | Low | Use. Primary test for "this screen has a notch" (`top > 0`). |
| `NSScreen.auxiliaryTopLeftArea`, `auxiliaryTopRightArea` (AppKit) | Public | 12.0* | None | boring.notch (`boringNotch/sizing/matters.swift`); Ice (`Ice/MenuBar/MenuBarManager.swift`, `Ice/MenuBar/MenuBarItems/MenuBarItemManager.swift`) | Low | Use. Notch width is the screen width minus both areas. Both are optional, so a fallback width is required on screens without a notch. |
| `NSApplication.didChangeScreenParametersNotification` | Public | Long-standing* | None | boring.notch (`boringNotch/boringNotchApp.swift`, `boringNotch/extensions/NSScreen+UUID.swift`) | Low | Use. Recompute geometry on display changes. |
| `NSPanel` with `.borderless` and `.nonactivatingPanel`, `canBecomeKey` false | Public | Long-standing* | None | boring.notch (`boringNotch/components/Notch/BoringNotchWindow.swift`, `boringNotch/boringNotchApp.swift`); Maccy (`Maccy/FloatingPanel.swift`) | Low | Use. This is the Island window in iteration 01. |
| Window level above the menu bar (`.mainMenu + n`, `.statusBar`, `.popUpMenu`) | Public | Long-standing* | None | boring.notch `.mainMenu + 3` (`BoringNotchWindow.swift`); Ice `.mainMenu + 1` (`Ice/UI/IceBar/IceBar.swift`) and `.statusBar` (`Ice/MenuBar/Appearance/MenuBarOverlayPanel.swift`); Maccy `.statusBar` (`Maccy/FloatingPanel.swift`); Pika `.popUpMenu` (`Pika/Services/ColorPickOverlayWindow.swift`) | Low | Use. Keep the Island at the lowest level that stays above the menu bar; do not use the maximum level. |
| `NSWindow.CollectionBehavior` `.canJoinAllSpaces`, `.stationary`, `.fullScreenAuxiliary`, `.ignoresCycle` | Public | Long-standing* | None | boring.notch (`BoringNotchWindow.swift`); Pika (`Pika/Services/PickerLoupePanel.swift`) | Low | Use for the Island. |
| `NSWindow.CollectionBehavior` `.moveToActiveSpace`, `.auxiliary` | Public | Long-standing* (`.auxiliary` newer*) | None | Maccy (`Maccy/FloatingPanel.swift`); Ice (`Ice/UI/IceBar/IceBar.swift`) | Low | Use for transient panels (Command, Clipboard popups) that should appear on the current Space only. |
| `NSWindow.sharingType = .none` | Public | Long-standing* | None | boring.notch (`boringNotch/components/Notch/BoringNotchSkyLightWindow.swift`) | Low | Use as an optional "hide from screen capture" setting. |
| Private Spaces API: `CGSSpaceCreate`, `CGSSpaceSetAbsoluteLevel`, `CGSAddWindowsToSpaces`, `CGSShowSpaces` and related | Private (CoreGraphics Services) | n/a | None | boring.notch (`boringNotch/private/CGSSpace.swift`, `boringNotch/managers/NotchSpaceManager.swift`) | High | Avoid. Public levels and collection behaviours cover the Island's needs. |
| SkyLight window delegation for lock screen display, `SLSRemoveWindowsFromSpaces` | Private (SkyLight) | n/a | None | boring.notch (`boringNotch/components/Notch/BoringNotchSkyLightWindow.swift`, SkyLightWindow package) | High | Avoid. Lock screen presence is out of scope. |
| Distributed notifications `com.apple.screenIsLocked`, `com.apple.screenIsUnlocked`; session dictionary key `CGSSessionScreenIsLocked` | Undocumented | n/a | None | boring.notch (`boringNotch/boringNotchApp.swift`); Stats (`Kit/helpers.swift`) | Medium | Use with fallback, only if a module needs lock state. Prefer `NSWorkspace` session and screen sleep notifications first. |

## 3. Power, battery and sensors

| API / framework | Public or private | Minimum macOS | Permission | Used by (evidence) | Risk | MONO stance |
|---|---|---|---|---|---|---|
| IOKit power sources: `IOPSCopyPowerSourcesInfo`, `IOPSCopyPowerSourcesList`, `IOPSGetPowerSourceDescription`, `IOPSNotificationCreateRunLoopSource` | Public | Long-standing* | None; used inside a sandboxed app without a related entitlement (`boringNotch/boringNotch.entitlements`) | boring.notch (`boringNotch/managers/BatteryActivityManager.swift`); Stats (`Modules/Battery/readers.swift`, `Modules/Battery/main.swift`); Hammerspoon (`extensions/battery`) | Low | Use. This is the battery source in iteration 01. Use the run loop notification source instead of polling. |
| `IOPSCopyExternalPowerAdapterDetails` | Public | Long-standing* | None | Stats (`Modules/Battery/readers.swift`); Hammerspoon (`extensions/battery`) | Low | Use for charger wattage if displayed. |
| IORegistry service `AppleSmartBattery` properties (cycle count, health, temperature) | Undocumented keys through public IOKit | n/a | None | Stats (`Modules/Battery/readers.swift`) | Medium | Use with fallback. Treat every key as optional. |
| Mach host statistics: `host_processor_info`, `host_statistics64`, `proc_pid_rusage`, `proc_pidpath` | Public | Long-standing* | None | Stats (`Modules/CPU/readers.swift`, `Modules/RAM/readers.swift`, `Modules/Disk/readers.swift`, `Modules/GPU/reader.swift`) | Low | Use for the Monitor module's CPU, memory, disk and process data. |
| SMC access: `IOServiceMatching("AppleSMC")`, `IOServiceOpen`, `IOConnectCallStructMethod` with SMC keys | Public IOKit calls, undocumented protocol and keys | n/a | None for reads; a privileged helper for fan writes (`SMC/Helper/protocol.swift`) | Stats (`SMC/smc.swift`) | High | Avoid in the core. If temperatures and fans are added, isolate them in an optional sensor provider, read-only, with every key treated as optional. The Stats README notes sensor keys change with each new SoC. |
| IOReport: `IOReportCreateSubscription`, `IOReportCreateSamples` and related | Private | n/a | None | Stats (`Modules/CPU/bridge.h`, `Modules/GPU/bridge.h`, `Modules/Sensors/bridge.h`, matching readers) | High | Avoid. |
| IOHID event system client for thermal sensors: `IOHIDEventSystemClientCreate`, `IOHIDServiceClientCopyEvent` | Private | n/a | None | Stats (`Modules/Sensors/bridge.h`, `Modules/Sensors/reader.m`) | High | Avoid. |
| Shelling out to `top`, `ps`, `pmset`, `nettop` | Public tools, unstable output formats | n/a | None; not available to a sandboxed app* | Stats (`Modules/CPU/readers.swift`, `Modules/RAM/readers.swift`, `Modules/Net/readers.swift`, `Kit/plugins/SystemStats.swift`) | Medium | Avoid. Use `libproc` and Mach calls directly. |
| Display brightness: `DisplayServicesGetBrightness`, `DisplayServicesSetBrightness`; `CoreDisplay_Display_SetUserBrightness`; keyboard backlight through `KeyboardBrightnessClient` | Private (DisplayServices, CoreDisplay, CoreBrightness) | n/a | None | boring.notch (`BoringNotchXPCHelper/BoringNotchXPCHelper.swift`); Hammerspoon (`extensions/brightness/libbrightness.m`, `extensions/screen/libscreen.m`) | High | Avoid. No system HUD replacement in the MVP. |

## 4. Global shortcuts and input

| API / framework | Public or private | Minimum macOS | Permission | Used by (evidence) | Risk | MONO stance |
|---|---|---|---|---|---|---|
| Carbon `RegisterEventHotKey`, `InstallEventHandler` | Public (legacy Carbon, still shipped) | Long-standing* | None*; Ice lists only Accessibility and Screen Recording as its permissions (`Ice/Permissions/Permission.swift`) | Ice (`Ice/Hotkeys/HotkeyRegistry.swift`); Stats (`Kit/helpers.swift`); Hammerspoon (`extensions/hotkey/libhotkey.m`) | Low to medium. Carbon is legacy with no announced replacement. Maccy's README notes shortcuts that produce a character may be blocked in password fields. | Use. This is the global shortcut mechanism in iteration 01. Wrap it behind a protocol so it can be replaced. |
| `CGEvent.tapCreate` (active tap, `.defaultTap`) | Public | Long-standing* | Accessibility (source comment in `Pika/Services/CustomColorPickSession.swift`; checks in `boringNotch/observers/MediaKeyInterceptor.swift`) | boring.notch (media keys); Rectangle (`Rectangle/Utilities/EventMonitor.swift`); DockDoor (`DockDoor/Utilities/KeybindHelper.swift` and others); Pika; Ice (`Ice/Events/EventTap.swift`); Hammerspoon (`extensions/eventtap`) | Medium | Use with fallback, only for features that must consume or rewrite events (for example drag snapping). Never for plain shortcuts. Must be re-enabled when the system disables the tap. |
| `CGEvent.tapCreate` (listen-only) | Public | Long-standing* | Input Monitoring* | Not identified separately in the files read | Medium | Avoid unless a feature needs passive key observation; prefer Carbon hot keys. |
| `NSEvent.addGlobalMonitorForEvents` | Public | Long-standing* | None for mouse events*; key events need Accessibility or Input Monitoring* | boring.notch for mouse drags (`boringNotch/observers/DragDetector.swift`); Maccy for keys (`Maccy/PasteStack.swift`); Rectangle (`Rectangle/LayoutHelper/LayoutHelperManager.swift`); DockDoor; Pika | Low for mouse, medium for keys | Use for mouse-only observation (for example detecting a drag towards the notch for the Shelf). Cannot consume events. |
| Posting synthetic events: `CGEvent(keyboardEventSource:...)`, `CGEvent.post(tap:)` | Public | Long-standing* | Accessibility (`Maccy/Accessibility.swift`, Maccy `README.md`) | Maccy for Command-V (`Maccy/Clipboard.swift`); Ice for Command-drag of menu bar items (`Ice/MenuBar/MenuBarItems/MenuBarItemManager.swift`) | Medium | Use with fallback for "paste selected item" in the Clipboard module. Without permission, copy to the pasteboard and tell the user to paste. |

## 5. Accessibility and window management

| API / framework | Public or private | Minimum macOS | Permission | Used by (evidence) | Risk | MONO stance |
|---|---|---|---|---|---|---|
| Accessibility API: `AXUIElementCopyAttributeValue`, `AXUIElementSetAttributeValue` for position and size, `AXObserver` | Public | Long-standing* | Accessibility; not available to sandboxed apps* | Rectangle (`Rectangle/General/AccessibilityElement.swift`, `Rectangle/Managers/NewWindowActionManager.swift`); DockDoor (`DockDoor/Utilities/DockObserver.swift`); Ice (AXSwift dependency); Hammerspoon (`extensions/axuielement`) | Medium | Use. The only supported way to move and resize other apps' windows. |
| `AXIsProcessTrusted`, `AXIsProcessTrustedWithOptions` | Public | Long-standing* | n/a | Rectangle (`Rectangle/AccessibilityAuthorization/AccessibilityAuthorization.swift`); Maccy (`Maccy/Accessibility.swift`); DockDoor; Pika; boring.notch (in its XPC helper) | Low | Use. Poll or re-check on activation; the result can change while running. |
| Per-app Accessibility trust: `kAXTrustedCheckOptionTargetBundleIdentifier`, `kAXTrustedCheckTargetAllApplications` | Described in Rectangle's source as public constants new in macOS 27.3; resolved with `dlsym` there | 27.3 (per `Rectangle/AccessibilityAuthorization/AppControlAccess.swift`; `DockDoor/Utilities/SystemPreferencesHelper.swift` has a matching `#available(macOS 27.3, *)`). Not independently verified. | Accessibility, possibly limited to chosen apps | Rectangle; DockDoor | Medium | Use with fallback. Model three states: not trusted, trusted for all apps, trusted for some apps. Verify against the SDK before implementing. |
| `_AXUIElementGetWindow` | Private (HIServices) | n/a | Accessibility | Rectangle (`Rectangle/Rectangle-Bridging-Header.h`, `Rectangle/Utilities/AXExtension.swift`); DockDoor (`DockDoor/Utilities/PrivateApis.swift`); Hammerspoon (`Hammerspoon/HSuicore.h`) | Medium to high. Widely used and long stable*, still private. | Avoid by default. Match windows by process, title and frame. Reconsider only with a written justification if a feature cannot work otherwise. |
| `_AXUIElementCreateWithRemoteToken` | Private | n/a | Accessibility | DockDoor (`DockDoor/Extensions/AXUIElement.swift`) | High | Avoid. |
| `CGWindowListCopyWindowInfo` | Public | Long-standing* | None for geometry and owner; window titles of other apps require Screen Recording* | Rectangle (`Rectangle/Utilities/WindowUtil.swift`); Ice (`Ice/Utilities/WindowInfo.swift`); DockDoor; Hammerspoon | Low | Use for enumerating on-screen windows. |
| Spaces: `CGSCopyManagedDisplaySpaces`, `CGSCopySpacesForWindows`, `CGSGetActiveSpace`, `SLSMoveWindowsToManagedSpace`, `SLSProcessAssignToSpace` | Private (CGS and SkyLight) | n/a | None | DockDoor (`DockDoor/Utilities/Window Management/WindowDiscoveryShared.swift`, `DockDoor/Utilities/PrivateApis.swift`); Ice (`Ice/Bridging/Shims/Private.swift`); Hammerspoon (`extensions/spaces/private.h`) | High | Avoid. Rectangle's README confirms there is no public API to move windows between Spaces; MONO will not offer it. |
| Focusing a specific window: `_SLPSSetFrontProcessWithOptions`, `SLPSPostEventRecordTo`, `GetProcessForPID` | Private (SkyLight) and deprecated (Process Manager) | n/a | None | DockDoor (`DockDoor/Utilities/PrivateApis.swift`, `DockDoor/Utilities/Window Management/WindowInfo.swift`); Ice and Hammerspoon for `GetProcessForPID` | High | Avoid. Use the Accessibility raise action and `NSRunningApplication.activate`. |
| Reading `com.apple.WindowManager` defaults to detect built-in tiling | Undocumented defaults domain | 15 (guarded by `#available(macOS 15, *)` in `Rectangle/Utilities/MacTilingDefaults.swift`) | None | Rectangle | Medium | Use with fallback, read-only, to warn about conflicts with system tiling. |

## 6. Media and now playing

| API / framework | Public or private | Minimum macOS | Permission | Used by (evidence) | Risk | MONO stance |
|---|---|---|---|---|---|---|
| MediaRemote: `MRMediaRemoteSendCommand`, `MRMediaRemoteSetElapsedTime`, `MRMediaRemoteSetShuffleMode`, `MRMediaRemoteSetRepeatMode` | Private (MediaRemote.framework) | n/a | None | boring.notch (`boringNotch/MediaControllers/NowPlayingController.swift`) | High | Avoid in the MVP. |
| MediaRemote now-playing metadata through an adapter process (`/usr/bin/perl` running `mediaremote-adapter.pl` with `MediaRemoteAdapter.framework`) | Private framework reached through a system-signed interpreter | n/a | None | boring.notch (`boringNotch/MediaControllers/NowPlayingController.swift`, `mediaremote-adapter/`); DockDoor (`DockDoor/Utilities/Media/MediaRemoteService.swift`, mediaremote-adapter package) | High. Both projects moved to the adapter rather than calling the framework directly for metadata. Recent macOS restricts direct MediaRemote access to entitled processes (prior knowledge; the version, believed to be 15.4, is not stated in either repository). The technique depends on `/usr/bin/perl` and on the restriction not tightening further. | Avoid in the MVP. If system-wide now-playing becomes a requirement, record a justification here, isolate it in an optional target behind the media source protocol, and keep it disabled by default. |
| Apple Events to Music and Spotify (`NSAppleScript`) | Public | Long-standing* | Automation consent per target app; `NSAppleEventsUsageDescription`; under the sandbox, an Apple Events entitlement (`boringNotch/boringNotch.entitlements`) | boring.notch (`boringNotch/helpers/AppleScriptHelper.swift`, `boringNotch/MediaControllers/AppleMusicController.swift`, `SpotifyController.swift`) | Medium | Use with fallback as the first public media source: per-app controllers for Music and Spotify, only after the user enables the media feature. |
| Media key interception (system-defined events through an event tap) | Public mechanism, undocumented event subtype | n/a | Accessibility | boring.notch (`boringNotch/observers/MediaKeyInterceptor.swift`) | Medium to high | Avoid in the MVP. |

## 7. Clipboard

| API / framework | Public or private | Minimum macOS | Permission | Used by (evidence) | Risk | MONO stance |
|---|---|---|---|---|---|---|
| `NSPasteboard.general.changeCount` polled on a timer | Public | Long-standing* | None today*. Recent macOS releases added pasteboard privacy controls under which programmatic reads of pasteboard content may prompt the user, together with new `NSPasteboard` access-behaviour and detection APIs (prior knowledge, unverified; no benchmarked project uses those APIs in the files read). Reading `changeCount` alone is not expected to prompt*. | Maccy, every 0.5 s by default (`Maccy/Clipboard.swift`, `Maccy/Extensions/Defaults.Keys+Names.swift`); Hammerspoon, one shared timer (`extensions/pasteboard/libpasteboard_watcher.m`) | Medium, because of the privacy changes | Use with fallback. Poll `changeCount` only; read content once per change; treat a denied or empty read as a normal state with a clear message; check the current SDK for the access-behaviour API before building the module. There is no public change notification. |
| Confidential markers `org.nspasteboard.ConcealedType`, `TransientType`, `AutoGeneratedType` | Community convention (nspasteboard.org), not an Apple API | n/a | None | Maccy (`Maccy/Extensions/NSPasteboard.PasteboardType+Types.swift`, `README.md`) | Low | Use. Never store items carrying these types. |
| Source application from `NSWorkspace.shared.frontmostApplication` at copy time | Public | Long-standing* | None | Maccy (`Maccy/Clipboard.swift`) | Low. Heuristic only. | Use for per-app ignore rules. |
| SwiftData for history storage | Public | 14.0* | None | Maccy (`Maccy/Storage.swift`, `Maccy/Models/HistoryItem.swift`), with behaviour branches for macOS 14 and 15 (`Maccy/Clipboard.swift`, `Maccy/Observables/History.swift`) | Medium | Avoid. MONO uses SQLite directly, as planned in iteration 01. |

## 8. Screen capture and colour

| API / framework | Public or private | Minimum macOS | Permission | Used by (evidence) | Risk | MONO stance |
|---|---|---|---|---|---|---|
| `NSColorSampler` | Public | 10.15* | None; works in a sandboxed app (`Pika/Pika.entitlements`) | Pika (`Pika/Services/ColorPickSession.swift`) | Low. No cancel API and no customisation, per the Pika source comment. | Use. Default colour picker for the Creative module. |
| ScreenCaptureKit: `SCShareableContent`, `SCContentFilter`, `SCStream` | Public | 12.3* | Screen Recording | DockDoor (`DockDoor/Utilities/Window Management/LiveWindowCapture.swift`, with `#available` branches for macOS 14 and 15); Pika (`Pika/Services/PickerLoupeCapture.swift`); Rectangle (`Rectangle/LayoutHelper/LayoutHelperPreviewStore.swift`) | Medium. Permission-gated, and recent macOS periodically re-confirms screen recording access with the user*. | Use with fallback for screenshots and the advanced picker. |
| `SCScreenshotManager.captureImage` | Public | 14.0* | Screen Recording | Pika (`Pika/Services/PickerLoupeCapture.swift`); Rectangle (`Rectangle/LayoutHelper/LayoutHelperPreviewStore.swift`) | Medium | Use. Available unconditionally with a macOS 14 minimum. |
| `CGPreflightScreenCaptureAccess`, `CGRequestScreenCaptureAccess` | Public | 10.15* | n/a | Ice (`Ice/Utilities/ScreenCapture.swift`, whose comment says the request call is broken on macOS 15 and uses `SCShareableContent` to trigger the prompt instead); DockDoor (`DockDoor/Components/PermissionsView/PermissionsChecker.swift`); Pika; Rectangle | Medium | Use with fallback. The Ice source comment says the preflight call "only returns an initial value", so its result can be stale after the user changes the setting; handle that in onboarding. |
| `CGWindowListCreateImage` and `CGImage(windowListFromArrayScreenBounds:...)` | Public, deprecated and unavailable in recent SDKs* | Long-standing* | Screen Recording | Ice (`Ice/Utilities/ScreenCapture.swift`); Hammerspoon (`Hammerspoon/HSuicore.m`) | High for new code | Avoid. Use ScreenCaptureKit. |
| `CGSHWCaptureWindowList` | Private (CGS) | n/a | Screen Recording (source comment in `DockDoor/Utilities/Window Management/WindowUtil.swift`) | DockDoor (`DockDoor/Utilities/PrivateApis.swift`, `WindowUtil.swift`) | High | Avoid. |
| Per-connection property `SetsCursorInBackground` through `_CGSDefaultConnection` and `CGSSetConnectionProperty` | Private (CGS), resolved with `dlsym`, fail-safe | n/a | None | Pika (`Pika/Services/CustomColorPickSession.swift`) | Medium, because of the fallback | Avoid for now. Cited as the model for how an accepted private call must be written. |

## 9. Menu bar and Dock

| API / framework | Public or private | Minimum macOS | Permission | Used by (evidence) | Risk | MONO stance |
|---|---|---|---|---|---|---|
| `NSStatusItem` and `NSStatusBar` for MONO's own menu bar item | Public | Long-standing* | None in code. The Stats README reports that macOS 26 added a setting under System Settings, Menu Bar, that must allow an app before its items appear (not independently verified). | All menu bar apps in the benchmark; Stats (`README.md`) | Low to medium | Use. Onboarding and Settings must explain the Menu Bar setting and detect an invisible status item where possible. |
| Hiding other items by widening a control `NSStatusItem` (`length = 10_000`) | Public API used in an unintended way | Long-standing* | None | Ice (`Ice/MenuBar/ControlItem/ControlItem.swift`) | Medium | Use with fallback, in a later iteration, as the only menu bar management technique that needs no private API. |
| Defaults keys `NSStatusItem Preferred Position <name>`, `NSStatusItem Visible <name>`, `NSStatusItemSpacing`, `NSStatusItemSelectionPadding` | Undocumented AppKit defaults | n/a | None | Ice (`Ice/Utilities/StatusItemDefaults.swift`, `Ice/MenuBar/Spacing/MenuBarItemSpacingManager.swift`) | Medium to high | Avoid writing them. `NSStatusItem.autosaveName` is the public way to persist MONO's own item position. |
| Enumerating other apps' menu bar items: `CGSGetProcessMenuBarWindowList`, `CGSGetWindowList`, `CGSGetScreenRectForWindow`, `CGSCopyConnectionProperty` | Private (CGS) | n/a | None for enumeration; Screen Recording to capture item images | Ice (`Ice/Bridging/Shims/Private.swift`, `Ice/Bridging/Bridging.swift`) | High. Ice keeps macOS 26 work on a separate branch while its default branch and latest release predate that OS. | Avoid. |
| Moving other apps' menu bar items with synthetic Command-drag mouse events | Public event APIs driving undocumented system behaviour | n/a | Accessibility | Ice (`Ice/MenuBar/MenuBarItems/MenuBarItemManager.swift`) | High | Avoid. |
| Dock hover detection: `AXObserver` on the Dock process with `kAXSelectedChildrenChangedNotification` | Public API observing an undocumented accessibility hierarchy | Long-standing* | Accessibility | DockDoor (`DockDoor/Utilities/DockObserver.swift`, `DockDoor/Utilities/DockObserver+CmdTab.swift`) | Medium to high | Not planned for the MVP. If Dock previews are added, this is the acceptable detection technique, with fallback when the hierarchy changes. |
| Dock state: `CoreDockGetOrientationAndPinning`, `CoreDockGetAutoHideEnabled`, `CoreDockIsMagnificationEnabled` | Private (CoreDock) | n/a | None | DockDoor (`DockDoor/Utilities/PrivateApis.swift`, `DockDoor/Utilities/DockUtils.swift`) | High | Avoid. Derive Dock position from `NSScreen.visibleFrame` against `frame`. |

## 10. Lifecycle, updates and materials

| API / framework | Public or private | Minimum macOS | Permission | Used by (evidence) | Risk | MONO stance |
|---|---|---|---|---|---|---|
| `SMAppService.mainApp` (ServiceManagement) | Public | 13.0 (`@available(macOS 13.0, *)` in `Rectangle/General/LaunchOnLogin.swift`; `#available(macOS 13, *)` in `Kit/helpers.swift` of Stats) | None; the user can revoke it in System Settings, Login Items | Rectangle; Stats; Pearcleaner for daemon and agent (`Pearcleaner/Logic/HelperToolManager.swift`, `Pearcleaner/Logic/Logic.swift`); boring.notch, Maccy, Ice and DockDoor through the LaunchAtLogin-Modern package | Low | Use. This is the launch-at-login mechanism in iteration 01. Read `status` rather than caching a preference. |
| Legacy login items: `SMLoginItemSetEnabled` with a helper app, `SMJobBless`, `LSSharedFileList` | Public, deprecated | Long-standing* | None | Stats as fallback for macOS 12 (`Kit/helpers.swift`, `LaunchAtLogin/` target); Pika through LaunchAtLogin 5.0.2, which needs a helper re-signing build phase (`Pika.xcodeproj/project.pbxproj`); Hammerspoon (`Hammerspoon/MJAutoLaunch.m`) | Medium | Avoid. Not needed with a macOS 14 minimum. |
| Privileged helper daemon (`SMAppService.daemon`, privileged `NSXPCConnection`) | Public | 13.0 | Administrator approval | Stats for fan control (`Kit/helpers.swift`, `SMC/Helper`); Pearcleaner (`PearcleanerHelper`, with peer code-signature checks in `PearcleanerHelper/CodesignCheck.swift`) | Medium to high (security surface) | Avoid in the MVP. No MONO feature planned so far needs root. |
| Sparkle 2 (`SPUStandardUpdaterController`, `SPUUpdater`) | Third-party, open source | Per Sparkle | None outside the sandbox; mach-lookup exception entitlements when sandboxed (`Maccy/Maccy.entitlements`, `boringNotch/boringNotch.entitlements`) | Maccy 2.10.0 (`Maccy/SoftwareUpdater.swift`); Pika 2.10.0; boring.notch 2.9.1; DockDoor 2.9.6; Pearcleaner 2.8.0; Ice 2.6.4; Rectangle (2.x, `Rectangle/AppDelegate.swift`); Hammerspoon 2.6.4 (`Podfile`). Stats ships its own updater instead (`Kit/plugins/Updater.swift`). | Low | Use, in the distribution iteration, with EdDSA-signed appcasts over HTTPS. Do not write a custom updater. Read Sparkle's licence file before adoption. |
| `UserDefaults` and SQLite | Public | Long-standing* | None | Used throughout; Maccy stores under Application Support (`Maccy/Storage.swift`) | Low | Use. As in iteration 01. |
| Liquid Glass: `NSGlassEffectView` (AppKit), `glassEffect` (SwiftUI) | Public | 26.0 (`@available(macOS 26.0, *)` in `Maccy/Views/VisualEffectView.swift`; `#available(macOS 26, *)` in `Rectangle/Snapping/BlurSurfaceView.swift` and `DockDoor/Components/BlurView.swift`) | None | Maccy; Rectangle; DockDoor; Pika (`Pika/Views/PickerLoupeView.swift`) | Low | Use with fallback. Glass on macOS 26 and later, `NSVisualEffectView` or SwiftUI materials on macOS 14 and 15. |
| `NSVisualEffectView` materials | Public | Long-standing* | None | Maccy (`Maccy/Views/VisualEffectView.swift`); Rectangle (`Rectangle/Snapping/BlurSurfaceView.swift`); Stats, which picks a different material on macOS 26 (`Kit/module/window.swift`) | Low | Use as the fallback material. |
| Liquid Glass internals: private selector `set_variant:` on `NSGlassEffectView`, private classes `CABackdropLayer` and `CAFilter` | Private (AppKit and QuartzCore) | n/a | None | DockDoor (`DockDoor/Components/BlurView.swift`) | High | Avoid. |
| Replacing methods on private AppKit classes (`NSStatusBarWindow`, selector `_needsTilingConstraintUpdate`) | Private | n/a | None | Stats (`Stats/helpers.swift`), as a workaround for WindowServer log spam on macOS 26 | High | Avoid. |
| Private App Store and installer frameworks: CommerceKit, StoreFoundation, PackageKit; direct reads of `TCC.db` | Private frameworks and an undocumented database | n/a | Full Disk Access for the database | Pearcleaner (`Pearcleaner/Logic/AppsUpdater/PrivateFrameworks/`, `Pearcleaner/Logic/PKG/`, `Pearcleaner/Logic/TCC/TCCQueryHelper.swift`) | High | Avoid. |

## 11. Private API position after this benchmark

- Iteration 01 uses no private API. Everything it relies on appears in the tables above as public with stance "use": notch geometry, a non-activating panel with public levels and collection behaviours, IOKit power sources, Carbon hot keys, `SMAppService`, `UserDefaults` and SQLite.
- No private API is accepted for MONO at this stage.
- Candidates that later iterations may want to argue for, with the benchmark's assessment:
  - System-wide now-playing (MediaRemote through an adapter): highest user value for the Island, highest breakage risk. Requires an explicit decision.
  - `_AXUIElementGetWindow`: moderate value for the Windows module, stable in practice, still private. Requires an explicit decision.
  - Menu bar item enumeration and movement: not recommended.
- Any accepted private call must be isolated in its own target, resolved at run time, fail safe when the symbol is missing, disabled by default where practical, and listed in this file with the reason no public alternative suffices.

## 12. macOS version support

### Deployment targets declared by the benchmarked projects

| Project | Declared minimum | Where it is declared |
|---|---|---|
| boring.notch | 14.0 | `MACOSX_DEPLOYMENT_TARGET = 14.0` in `boringNotch.xcodeproj/project.pbxproj`; README: "macOS 14 Sonoma or later" |
| Maccy | 14.0 | `MACOSX_DEPLOYMENT_TARGET = 14.0` in `Maccy.xcodeproj/project.pbxproj`; README: "macOS Sonoma 14 or higher" |
| Rectangle | Not a fixed number in the project file. Project-level value 10.15; target-level value `$(RECOMMENDED_MACOSX_DEPLOYMENT_TARGET)`, which depends on the Xcode version. | `Rectangle.xcodeproj/project.pbxproj`; README: "Rectangle supports macOS v14+", with older releases offered for 10.15 to 13 |
| Stats | 12.0 for the app, Kit, modules and helper; 14.0 for the widget extension | `Stats.xcodeproj/project.pbxproj`; README: "macOS 12 (Monterey) and newer" |
| Ice | 14.0 | `MACOSX_DEPLOYMENT_TARGET = 14.0` in `Ice.xcodeproj/project.pbxproj`; README: "Ice uses a number of system APIs that are available starting in macOS 14" |
| DockDoor | 13.0 for the app target; 14.5 for the test target and project-level settings | `DockDoor.xcodeproj/project.pbxproj`; README: "macOS 13 Ventura and later" |
| Pika | 14.0 | `MACOSX_DEPLOYMENT_TARGET = 14.0` in `Pika.xcodeproj/project.pbxproj`; README: "macOS Sonoma (Version 14) and newer" |
| Hammerspoon | 13.0 | `MACOSX_DEPLOYMENT_TARGET = 13.0` in `Hammerspoon/Build Configs/Project-Base.xcconfig`; `platform :osx, '13.0'` in `Podfile` |
| Pearcleaner | 13.0 | `MACOSX_DEPLOYMENT_TARGET = 13.0` in `Pearcleaner.xcodeproj/project.pbxproj`; README support table lists 13, 14, 15 and 26 |

Five of the nine sit at macOS 14 (boring.notch, Maccy, Ice and Pika in their project files, Rectangle in its README). Three sit at 13 and one at 12. None requires more than macOS 14 for its application target.

### What a macOS 14 minimum gains

- No legacy launch-at-login code. `SMAppService` is unconditional. Stats, which supports macOS 12, has to keep `SMLoginItemSetEnabled`, `SMJobBless` and a separate helper target alongside it (`Kit/helpers.swift`, `LaunchAtLogin/`).
- Notch geometry APIs are unconditional. boring.notch still carries a `#available(macOS 12.0, *)` guard around them.
- `SCScreenshotManager` is available without a fallback path for single-frame capture*.
- Modern SwiftUI and the Observation framework are available without back-deployment concerns*. Maccy's use of SwiftData and Swift 6 mode shows a macOS 14 code base can adopt current language features.
- A smaller test matrix: macOS 14, 15, 26 and the current release, instead of also covering 12 and 13.
- Alignment with the most directly comparable projects (boring.notch for the Island, Maccy for Clipboard, Ice for menu bar management, Pika for colour picking), which makes their observed behaviour relevant evidence for MONO.

### What a macOS 14 minimum costs

- Users on macOS 12 and 13 are excluded. Stats, DockDoor, Hammerspoon and Pearcleaner still serve some of them.
- For an Island-first product the practical loss is small: every Mac with a notch is an Apple Silicon model, and those can all run macOS 14 or later (prior knowledge). The excluded population is mostly older Intel Macs without a notch.
- A macOS 14 minimum does not remove the need for availability checks. The benchmark shows version-specific branches that MONO will still need:
  - macOS 15: SwiftData behaviour (Maccy), ScreenCaptureKit stream options (DockDoor), the screen capture permission prompt (Ice), system window tiling defaults (Rectangle).
  - macOS 26: Liquid Glass (Maccy, Rectangle, DockDoor, Pika), status bar window behaviour (Stats), the Menu Bar setting reported by Stats.
  - macOS 27 and 27.3: per-app Accessibility trust (Rectangle, DockDoor) and layout constants (DockDoor).

### Would a higher minimum help

- macOS 15 as a minimum would remove a few branches (SwiftData, which MONO does not use, and ScreenCaptureKit options) and exclude one more OS generation. The benchmark gives no strong reason for it.
- macOS 26 as a minimum would allow Liquid Glass without a fallback material, at the cost of excluding macOS 14 and 15. No benchmarked project does this; all four that adopt glass keep a fallback.

### Recommendation

Keep macOS 14.0 as MONO's deployment target, as iteration 01 already assumes. Build with the current SDK, gate Liquid Glass at macOS 26 with an `NSVisualEffectView` or SwiftUI material fallback, and treat the macOS 26 Menu Bar setting and the macOS 27.3 Accessibility change as first-class states in onboarding and in the Windows module. Document the decision in `docs/architecture.md` and revisit it once per major macOS release.

## 13. Open verification items

These points come from prior knowledge or from statements in benchmarked projects and should be checked against the current SDK and Apple documentation before the relevant module is built:

1. The exact pasteboard privacy behaviour on current macOS, and the names and availability of the `NSPasteboard` access-behaviour and detection APIs.
2. The macOS version from which MediaRemote access is restricted, and whether the adapter technique still works on the current release.
3. The macOS 27.3 per-app Accessibility trust constants and the "System & App Protection Override" behaviour described in Rectangle's source.
4. The macOS 26 Menu Bar setting described in the Stats README, and whether an app can detect that its status item is not being shown.
5. Minimum versions marked with an asterisk in the tables.
6. Whether Carbon hot keys remain permission-free on the current release.
7. Sparkle's licence terms and current hardening recommendations.
