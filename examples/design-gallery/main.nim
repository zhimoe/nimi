## Nimi Native UI Design Gallery (docs/design-system/README.md v0.2).
##
## Multi-section desktop showcase inspired by WinUI 3 Gallery, macOS HIG,
## Arc-theme, Linear, and shadcn/ui:
## - 2-pane Desktop Shell (Navigation Sidebar + Top Toolbar + Scrollable Content)
## - Live Theme (Light / Dark / Neutral / High Contrast) & Density (Standard / Compact)
## - All basic controls + reusable composite components (Card, Alert, FormField,
##   Stepper, Segmented, Tabs, Accordion, SelectDropdown, ModalDialog, ToastBanner)
## - Two complex real-world demos: Interactive Data Table & Settings Workspace
##
##   nim c -r --path:src examples/design-gallery/main.nim

import std/[os, strutils]

import nimi
import nimi/ui

type
  GalleryPage = enum
    gpOverview = "overview"
    gpButtons = "buttons"
    gpForms = "forms"
    gpSelection = "selection"
    gpFeedback = "feedback"
    gpTable = "table"
    gpSettings = "settings"

  ThemePreset = enum
    tpLight
    tpDark
    tpNeutral
    tpHighContrast

  ServiceRow = object
    id: string
    name: string
    endpoint: string
    status: string
    tone: BadgeTone
    latencyMs: int
    cpuLoad: float32

const InitialServices = [
  ServiceRow(id: "svc-ipc", name: "IPC Worker Pool", endpoint: "nimi://ipc/pool",
             status: "Running", tone: btSuccess, latencyMs: 4, cpuLoad: 0.24'f32),
  ServiceRow(id: "svc-vfs", name: "VFS FileServer", endpoint: "nimi://app/assets",
             status: "Running", tone: btSuccess, latencyMs: 2, cpuLoad: 0.14'f32),
  ServiceRow(id: "svc-gpu", name: "Metal Presenter", endpoint: "gpu://metal/layer0",
             status: "Running", tone: btSuccess, latencyMs: 6, cpuLoad: 0.38'f32),
  ServiceRow(id: "svc-upd", name: "Ed25519 Updater", endpoint: "https://releases.nimi.dev",
             status: "Warning", tone: btWarning, latencyMs: 142, cpuLoad: 0.08'f32),
  ServiceRow(id: "svc-ime", name: "IME Bridge", endpoint: "platform://text/ime",
             status: "Running", tone: btSuccess, latencyMs: 1, cpuLoad: 0.05'f32),
  ServiceRow(id: "svc-sync", name: "Cloud Sync", endpoint: "wss://sync.example.com",
             status: "Failed", tone: btDanger, latencyMs: 0, cpuLoad: 0.0'f32),
]

var contentRef: UiContent

proc pageTitle(p: GalleryPage): string =
  case p
  of gpOverview:  "Overview"
  of gpButtons:   "Buttons & Actions"
  of gpForms:     "Forms & Inputs"
  of gpSelection: "Selection & Status"
  of gpFeedback:  "Navigation & Feedback"
  of gpTable:     "Data Table & Inspector"
  of gpSettings:  "Settings Workspace"

proc pageSubtitle(p: GalleryPage): string =
  case p
  of gpOverview:  "Curated snapshot of Nimi Native UI v0.2 across all control families"
  of gpButtons:   "5 button variants, IconButton, Segmented, Stepper, and keyboard caps"
  of gpForms:     "TextInput, validation, Read-Only, Password, SearchField, Select, and TextArea"
  of gpSelection: "Checkbox, Radio, Switch, Slider, Progress, Badges, and Avatars"
  of gpFeedback:  "Tabs, Accordion, Alerts, Empty State, Modal Dialog, and Toast overlays"
  of gpTable:     "Searchable, filterable multi-select table with batch actions and inspector"
  of gpSettings:  "Multi-tab desktop preferences combining switches, selects, sliders, and modals"

let content = uiView do ():
  let activePage = newSignal(gpOverview)
  let themePreset = newSignal(tpLight)
  let densitySig = newSignal(tdStandard)
  let modalOpen = newSignal(false)
  let resetModalOpen = newSignal(false)
  let toastVisible = newSignal(false)
  let toastMsg = newSignal("Changes saved")

  proc fireToast(msg: string) =
    toastMsg.set(msg)
    toastVisible.set(true)

  # Apply theme & density reactively from top toolbar controls.
  createEffect(proc() =
    let p = themePreset.get()
    if contentRef == nil: return
    case p
    of tpLight:        contentRef.setTheme(lightTheme())
    of tpDark:         contentRef.setTheme(darkTheme())
    of tpNeutral:      contentRef.setTheme(neutralLightTheme())
    of tpHighContrast: contentRef.setTheme(highContrastTheme(false))
  )
  createEffect(proc() =
    let d = densitySig.get()
    if contentRef != nil:
      contentRef.setDensity(d)
  )

  # Shared interactive demo states
  let clicks = newSignal(0)
  let busyState = newSignal(false)
  let viewMode = newSignal("list")
  let fontSizeStep = newSignal(14)

  let profileName = newSignal("Alex Chen")
  let profileEmail = newSignal("alex@nimi.dev")
  let profileRole = newSignal("engineer")
  let profileRegion = newSignal("ap-east")
  let readOnlyPath = newSignal("/usr/local/bin:/opt/homebrew/bin")
  let secretToken = newSignal("nimi_live_98a7bc32")
  let formSearch = newSignal("PATH")
  let bioText = newSignal("Building fast, lightweight native desktop apps in Nim.\nZero webview bloat when using native UI.")

  let chkA = newSignal(true)
  let chkB = newSignal(false)
  let chkDis = newSignal(true)
  let scopeRadio = newSignal("user")
  let swAutoSave = newSignal(true)
  let swTelemetry = newSignal(false)
  let swDis = newSignal(true)
  let sliderVal = newSignal(0.64'f32)

  let demoTab = newSignal("design")
  let acc1 = newSignal(true)
  let acc2 = newSignal(false)

  # Data Table composite state
  let tableSearch = newSignal("")
  let tableFilter = newSignal("All")
  let selectedSvcId = newSignal("svc-gpu")
  let svcChecked = [
    newSignal(false), newSignal(true), newSignal(false),
    newSignal(true), newSignal(false), newSignal(false)
  ]
  let selectedCount = newMemo(proc(): int =
    var n = 0
    for s in svcChecked:
      if s.get(): inc n
    n)

  # Settings workspace state
  let settingsTab = newSignal("general")
  let setLogin = newSignal(true)
  let setRecovery = newSignal(true)
  let setAutoSec = newSignal(30)
  let setWorkspace = newSignal("~/Projects/nimi")
  let setLang = newSignal("zh-CN")
  let setScale = newSignal(1.0'f32)
  let setReduced = newSignal(false)
  let setAutoUpd = newSignal(true)
  let setProxy = newSignal("system")
  let setAdvOpen = newSignal(false)

  row().style(fill(), background(ptCanvas)).children do ():
    # --- Left Navigation Sidebar (244px) ---
    column().style(
      width(244),
      fillHeight(),
      background(ptSidebar),
      padding(Space12),
      gap(Space8),
    ).children do ():
      row().style(align(saCenter), gap(Space8), padding(Space4, Space4)).children do ():
        avatar("N", 28, btAccent)
        column().style(gap(0)).children do ():
          text("Nimi UI", trAction).style(bold(true))
          caption("Design System v0.2")
        spacer()
        badge("v0.2", btAccent)
      divider()
      caption("COMPONENTS").style(padding(Space8, Space4))
      sidebarItem("Overview", proc(): bool = activePage.get() == gpOverview,
                  icon = "◈", badgeText = "", key = "nav-overview") do ():
        activePage.set(gpOverview)
      sidebarItem("Buttons & Actions", proc(): bool = activePage.get() == gpButtons,
                  icon = "▣", badgeText = "8", key = "nav-buttons") do ():
        activePage.set(gpButtons)
      sidebarItem("Forms & Inputs", proc(): bool = activePage.get() == gpForms,
                  icon = "▤", badgeText = "7", key = "nav-forms") do ():
        activePage.set(gpForms)
      sidebarItem("Selection & Status", proc(): bool = activePage.get() == gpSelection,
                  icon = "◉", badgeText = "7", key = "nav-selection") do ():
        activePage.set(gpSelection)
      sidebarItem("Navigation & Feedback", proc(): bool = activePage.get() == gpFeedback,
                  icon = "◫", badgeText = "6", key = "nav-feedback") do ():
        activePage.set(gpFeedback)
      divider()
      caption("COMPOSITES").style(padding(Space8, Space4))
      sidebarItem("Data Table", proc(): bool = activePage.get() == gpTable,
                  icon = "▦", badgeText = "6", key = "nav-table") do ():
        activePage.set(gpTable)
      sidebarItem("Settings Workspace", proc(): bool = activePage.get() == gpSettings,
                  icon = "⚙", badgeText = "", key = "nav-settings") do ():
        activePage.set(gpSettings)
      spacer()
      divider()
      row().style(align(saCenter), justify(sjSpaceBetween), fillWidth(), padding(Space4, Space2)).children do ():
        caption("Tab / Esc supported")
        kbd("⌘K")

    # Vertical hairline separator
    box().style(width(1), fillHeight(), background(ptLine))

    # --- Main Area: Top Toolbar + Scrollable Page Body ---
    column().style(grow(1), basis(0), fillHeight()).children do ():
      # Top Toolbar (48px)
      row().style(
        height(48),
        fillWidth(),
        background(ptSurface),
        padding(Space20, 0),
        gap(Space12),
        align(saCenter),
      ).children do ():
        column().style(gap(0)).children do ():
          text(proc(): string = pageTitle(activePage.get()), trHeading).style(bold(true))
        spacer()
        segmented(themePreset, [
          (tpLight, "Light"),
          (tpDark, "Dark"),
          (tpNeutral, "Neutral"),
          (tpHighContrast, "HC"),
        ], key = "seg-theme")
        segmented(densitySig, [
          (tdStandard, "Std"),
          (tdCompact, "Cmp"),
        ], key = "seg-density")
        button("Dialog", key = "tb-dialog").onClick do ():
          modalOpen.set(true)
      divider()

      # Scrollable Content Pane
      scrollView(key = "gallery-scroll", height = 0).style(grow(1), basis(0), fillWidth()).children do ():
        column().style(padding(Space24), gap(Space16), fillWidth()).children do ():
          caption(proc(): string = pageSubtitle(activePage.get()))

          # === PAGE 1: OVERVIEW ===
          show(proc(): bool = activePage.get() == gpOverview) do ():
            alert("Neutral Slate + Classic Desktop Blue (v0.2)",
                  "Soft hairline borders, 1px subtle control elevation, 5px crisp desktop radii, SF Pro / Segoe UI typography, and full WCAG AA text contrast across Light, Dark, Neutral, and High Contrast.",
                  btAccent)

            card("Core Actions & Controls", "Default Secondary, Primary, Ghost, Danger, Link, Segmented, and Stepper") do ():
              row().style(gap(Space8), align(saCenter)).children do ():
                primaryButton("Primary Action", key = "ov-pri").onClick do ():
                  fireToast("Primary action triggered")
                button("Secondary", key = "ov-sec").onClick do ():
                  fireToast("Secondary clicked")
                ghostButton("Ghost", key = "ov-gho").onClick do ():
                  discard
                dangerButton("Delete", key = "ov-dng").onClick do ():
                  modalOpen.set(true)
                linkButton("Documentation", key = "ov-lnk").onClick do ():
                  fireToast("Opened docs link")
                spacer()
                segmented(viewMode, [("list", "List"), ("grid", "Grid"), ("split", "Split")], key = "ov-seg")
                stepper(fontSizeStep, 10, 24, 1, key = "ov-step")

            row().style(gap(Space16), fillWidth(), align(saStart)).children do ():
              column().style(grow(1), basis(0)).children do ():
                card("Inputs & Select", "Aligned 32px / 28px single-line height") do ():
                  formField("Display Name") do ():
                    textInput(profileName, key = "ov-name", placeholder = "Your name")
                  formField("Workspace Role") do ():
                    selectDropdown(profileRole, [
                      ("engineer", "Staff Engineer"),
                      ("designer", "Product Designer"),
                      ("maintainer", "Core Maintainer"),
                    ], key = "ov-role", widthPx = 240)
              column().style(grow(1), basis(0)).children do ():
                card("Selection, Slider & Badges", "Consistent geometry & zero CPU fallback") do ():
                  row().style(gap(Space16), align(saCenter)).children do ():
                    checkbox(chkA, "Checked", key = "ov-chk")
                    checkbox(chkB, "Mixed", key = "ov-mix").mixed(true)
                    radioOption(scopeRadio, "user", "User", key = "ov-r1")
                    radioOption(scopeRadio, "sys", "System", key = "ov-r2")
                  row().style(gap(Space12), align(saCenter)).children do ():
                    switch(swAutoSave, "Auto-save", key = "ov-sw")
                    slider(sliderVal, 0'f32, 1'f32, key = "ov-sld")
                    caption(proc(): string = $int(sliderVal.get() * 100.0'f32) & "%")
                  row().style(gap(Space12), align(saCenter), fillWidth()).children do ():
                    progress(sliderVal, 1'f32, key = "ov-prg").style(width(180))
                    caption("Syncing assets · 64%")
                  row().style(gap(Space6), align(saCenter)).children do ():
                    badge("Neutral", btNeutral)
                    badge("Accent", btAccent)
                    badge("Success", btSuccess)
                    badge("Warning", btWarning)
                    badge("Danger", btDanger)

            card("Typography Scale", "7-step scale with macOS SF Pro / PingFang SC CJK & Mono alignment") do ():
              title("Title 20/28 · SemiBold — 桌面原生界面")
              heading("Heading 16/24 · SemiBold — Panel & Dialog Header")
              text("Body 14/22 · Regular — Crisp baseline alignment for 中文 A9 Ågj and English prose.")
              monoText("Mono 13/20 — nimi build --release && ./dist/Nimi.app")
              caption("Caption 12/18 · Muted — Helper text, timestamps, and status metadata.")

          # === PAGE 2: BUTTONS & ACTIONS ===
          show(proc(): bool = activePage.get() == gpButtons) do ():
            card("Button Variants", "One Primary CTA per toolbar; Secondary is the default") do ():
              row().style(gap(Space8), align(saCenter)).children do ():
                primaryButton("Primary", key = "b-pri").onClick do (): clicks.set(clicks.peek() + 1)
                button("Secondary", key = "b-sec").onClick do (): clicks.set(clicks.peek() + 1)
                ghostButton("Ghost", key = "b-gho").onClick do (): clicks.set(clicks.peek() + 1)
                dangerButton("Danger", key = "b-dng").onClick do (): clicks.set(clicks.peek() + 1)
                linkButton("Link Action", key = "b-lnk").onClick do (): clicks.set(clicks.peek() + 1)
                iconButton("+", key = "b-ico1").onClick do (): clicks.set(clicks.peek() + 1)
                iconButton("↻", key = "b-ico2", variant = bvSecondary).onClick do (): clicks.set(0)
              row().style(gap(Space8), align(saCenter)).children do ():
                primaryButton("Disabled Primary", key = "b-d1").disabled(true)
                button("Disabled Secondary", key = "b-d2").disabled(true)
                ghostButton("Disabled Ghost", key = "b-d3").disabled(true)
                primaryButton("Toggle Busy", key = "b-busy").busy(busyState).onClick do ():
                  busyState.set(not busyState.peek())
                button(proc(): string = (if busyState.get(): "Stop Busy" else: "Simulate Busy"),
                       key = "b-busy-ctl").onClick do ():
                  busyState.set(not busyState.peek())
                spacer()
                caption(proc(): string = "Total clicks: " & $clicks.get())

            card("Segmented Control, Stepper & Keyboard Shortcuts", "Toolbar & inspector action primitives") do ():
              row().style(gap(Space20), align(saCenter)).children do ():
                column().style(gap(Space4)).children do ():
                  caption("View Layout")
                  segmented(viewMode, [
                    ("list", "List"),
                    ("grid", "Grid"),
                    ("columns", "Columns"),
                  ], key = "b-seg")
                column().style(gap(Space4)).children do ():
                  caption("Editor Font Size (px)")
                  stepper(fontSizeStep, 10, 28, 1, key = "b-stepper")
                column().style(gap(Space4)).children do ():
                  caption("Shortcut Caps")
                  row().style(gap(Space6), align(saCenter)).children do ():
                    kbd("⌘S")
                    kbd("⇧⌘P")
                    kbd("⌘,")
                    kbd("Esc")

          # === PAGE 3: FORMS & INPUTS ===
          show(proc(): bool = activePage.get() == gpForms) do ():
            card("Account Profile Form", "Live validation, SelectDropdown, Read-Only, Password masking & TextArea") do ():
              row().style(gap(Space16), align(saStart)).children do ():
                formField("Full Name", hint = "Shown in commit logs and team activity") do ():
                  textInput(profileName, key = "f-name", placeholder = "Enter your name")
                formField("Work Email",
                          hint = "Must contain @ and a domain",
                          errorFn = proc(): string =
                            let e = profileEmail.get()
                            if not ("@" in e and "." in e): "Please enter a valid email address"
                            else: "") do ():
                  textInput(profileEmail, key = "f-email", placeholder = "you@company.com")
                    .invalid(proc(): bool =
                      let e = profileEmail.get()
                      not ("@" in e and "." in e))
              row().style(gap(Space16), align(saStart)).children do ():
                formField("Role") do ():
                  selectDropdown(profileRole, [
                    ("engineer", "Staff Engineer"),
                    ("designer", "Product Designer"),
                    ("maintainer", "Core Maintainer"),
                    ("ops", "Release Manager"),
                  ], key = "f-role", widthPx = 240)
                formField("Deployment Region") do ():
                  selectDropdown(profileRegion, [
                    ("ap-east", "Asia Pacific (Tokyo / SG)"),
                    ("us-west", "US West (Oregon)"),
                    ("eu-central", "Europe (Frankfurt)"),
                  ], key = "f-region", widthPx = 240)
              row().style(gap(Space16), align(saStart)).children do ():
                formField("API Token (Masked Password)") do ():
                  textInput(secretToken, key = "f-secret").secret(true)
                formField("System PATH (Read-Only, Selectable & Copyable)") do ():
                  textInput(readOnlyPath, key = "f-ro").readOnly(true)
              row().style(gap(Space16), align(saStart)).children do ():
                formField("SearchField with Clear Button") do ():
                  searchField(formSearch, key = "f-search", placeholder = "Filter keys...")
              formField("Bio / Release Notes (4-Line TextArea)") do ():
                textArea(bioText, key = "f-bio", placeholder = "Write notes...")
              row().style(gap(Space8), justify(sjEnd), fillWidth()).children do ():
                button("Reset", key = "f-reset").onClick do ():
                  profileName.set("Alex Chen")
                  profileEmail.set("alex@nimi.dev")
                  fireToast("Form reset to defaults")
                primaryButton("Save Profile", key = "f-save").onClick do ():
                  fireToast("Saved profile for " & profileName.peek())

          # === PAGE 4: SELECTION & STATUS ===
          show(proc(): bool = activePage.get() == gpSelection) do ():
            card("Checkboxes, Radios & Switches", "Unified height alignment across form rows") do ():
              row().style(gap(Space24), align(saCenter)).children do ():
                checkbox(chkA, "Enable hardware GPU", key = "s-chk1")
                checkbox(chkB, "Partial selection (Mixed)", key = "s-chk2").mixed(true)
                checkbox(chkDis, "Locked policy (Disabled)", key = "s-chk3").disabled(true)
              divider()
              row().style(gap(Space24), align(saCenter)).children do ():
                radioOption(scopeRadio, "user", "User Scope", key = "s-rad1")
                radioOption(scopeRadio, "system", "System Scope", key = "s-rad2")
                radioOption(scopeRadio, "session", "Session Only", key = "s-rad3")
                radioOption(scopeRadio, "locked", "Disabled Option", key = "s-rad4").disabled(true)
              divider()
              column().style(gap(Space8), fillWidth()).children do ():
                row().style(align(saCenter), justify(sjSpaceBetween), fillWidth()).children do ():
                  column().style(gap(Space2)).children do ():
                    text("Crash-recovery autosave", trAction).style(bold(true))
                    caption("Writes atomic .nimi-recovery sidecars when documents are dirty")
                  switch(swAutoSave, "", key = "s-sw1")
                row().style(align(saCenter), justify(sjSpaceBetween), fillWidth()).children do ():
                  column().style(gap(Space2)).children do ():
                    text("Anonymous crash telemetry", trAction).style(bold(true))
                    caption("Opt-in diagnostics; disabled by default")
                  switch(swTelemetry, "", key = "s-sw2")
                row().style(align(saCenter), justify(sjSpaceBetween), fillWidth()).children do ():
                  column().style(gap(Space2)).children do ():
                    text("Enterprise managed policy", trAction).style(bold(true))
                    caption("Controlled by system administrator")
                  switch(swDis, "", key = "s-sw3").disabled(true)

            card("Sliders, Progress Bars, Badges & Avatars", "2px track gap & semantic tones") do ():
              row().style(gap(Space16), align(saCenter)).children do ():
                slider(sliderVal, 0'f32, 1'f32, key = "s-sld")
                text(proc(): string = $int(sliderVal.get() * 100.0'f32) & "%", trMono)
              row().style(gap(Space20), align(saCenter)).children do ():
                column().style(gap(Space4)).children do ():
                  caption("Determinate (synced with slider)")
                  progress(sliderVal, 1'f32, key = "s-prg1")
                column().style(gap(Space4)).children do ():
                  caption("Indeterminate")
                  progressIndeterminate(key = "s-prg2")
              row().style(gap(Space8), align(saCenter)).children do ():
                badge("Neutral", btNeutral)
                badge("In Progress", btAccent)
                badge("Verified", btSuccess)
                badge("Deprecated", btWarning)
                badge("Failed", btDanger)
                spacer()
                avatar("AC", 32, btAccent)
                avatar("NM", 32, btSuccess)
                avatar("QA", 32, btWarning)
                avatar("ER", 32, btDanger)

          # === PAGE 5: NAVIGATION & FEEDBACK ===
          show(proc(): bool = activePage.get() == gpFeedback) do ():
            card("Tabs", "2px accent underline indicator with reactive content switching") do ():
              tabs(demoTab, [
                ("design", "Design Tokens"),
                ("a11y", "Accessibility"),
                ("perf", "GPU Pipeline"),
              ], key = "fb-tabs")
              show(proc(): bool = demoTab.get() == "design") do ():
                text("30 semantic color tokens across Light, Dark, Neutral, Warm, and High Contrast themes.")
              show(proc(): bool = demoTab.get() == "a11y") do ():
                text("Unified read-only SemanticTree with generational action dispatch, :focus-visible halos, and WCAG AA >= 4.5:1 contrast.")
              show(proc(): bool = demoTab.get() == "perf") do ():
                text("Zero opPolygon fallbacks: every default control renders natively on Metal, D3D11, and Vulkan.")

            card("Alerts & Overlays", "Inline callouts, Modal Dialog with backdrop scrim, and floating Toast") do ():
              alert("Update available (v0.9.5)", "Ed25519 signature verified. Ready for atomic swap with automatic rollback.", btAccent)
              alert("Build succeeded", "All 102 cross-platform static checks and 55 test suites passed.", btSuccess)
              alert("Software Vulkan detected", "Using Lavapipe fallback on headless container.", btWarning)
              alert("Signature mismatch", "Manifest rejected before touching target binary.", btDanger)
              row().style(gap(Space8), align(saCenter)).children do ():
                primaryButton("Open Modal Dialog", key = "fb-open-modal").onClick do ():
                  modalOpen.set(true)
                button("Trigger Toast", key = "fb-toast").onClick do ():
                  fireToast("Package manifest verified (Ed25519 OK)")

            accordion("How does Nimi keep WebView binaries under 1 MiB?", acc1, key = "fb-acc1") do ():
              text("Native UI, renderers, automation, and updater are strictly opt-in modules. Pure WebView apps link zero UI or GPU symbols.")
            accordion("How do Light, Dark, and Compact switches stay instant?", acc2, key = "fb-acc2") do ():
              text("RetainedTree re-resolves StyleTable entries against the active Theme and UiMetrics in place, keeping focus and scroll state intact.")

            emptyState("◎", "No pending alerts",
                       "When background tasks emit warnings or errors, they will appear here.") do ():
              button("Run Health Check", key = "fb-empty-btn").onClick do ():
                fireToast("All subsystems healthy")

          # === PAGE 6: COMPLEX COMPOSITE #1 — DATA TABLE & INSPECTOR ===
          show(proc(): bool = activePage.get() == gpTable) do ():
            card("Runtime Services Table", "Search, status filter, multi-select batch bar, and live inspector") do ():
              row().style(gap(Space12), align(saCenter), fillWidth()).children do ():
                searchField(tableSearch, key = "tbl-search", placeholder = "Filter service or endpoint...")
                segmented(tableFilter, [
                  ("All", "All"),
                  ("Running", "Running"),
                  ("Warning", "Warning"),
                  ("Failed", "Failed"),
                ], key = "tbl-filter")
                spacer()
                badge(proc(): string = $selectedCount.get() & " selected", btAccent)

              # Contextual Batch Action Bar
              show(proc(): bool = selectedCount.get() > 0) do ():
                row().style(
                  fillWidth(),
                  padding(Space8, Space6),
                  gap(Space8),
                  radius(RadiusControl),
                  background(ptSelected),
                  border(1, ptLine),
                  align(saCenter),
                ).children do ():
                  text(proc(): string = $selectedCount.get() & " service(s) selected", trAction)
                    .style(bold(true), textColor(ptAccentFg))
                  spacer()
                  button("Clear", key = "tbl-clear-sel").onClick do ():
                    for s in svcChecked: s.set(false)
                  primaryButton("Restart Selected", key = "tbl-restart-sel").onClick do ():
                    fireToast("Restarted " & $selectedCount.peek() & " selected service(s)")
                    for s in svcChecked: s.set(false)

              # Table Header + Rows
              column().style(
                fillWidth(),
                border(1, ptLine),
                radius(RadiusPanel),
                background(ptSurface),
              ).children do ():
                # Header Row
                row().style(
                  height(34),
                  fillWidth(),
                  padding(Space12, 0),
                  gap(Space12),
                  background(ptSidebar),
                  align(saCenter),
                ).children do ():
                  box().style(width(28))
                  text("Service", trAction).style(bold(true), width(170))
                  text("Endpoint", trAction).style(bold(true), grow(1))
                  text("Status", trAction).style(bold(true), width(86))
                  text("Latency", trAction).style(bold(true), width(72))
                  text("Action", trAction).style(bold(true), width(76))
                divider()

                proc renderServiceRow(i: int, item: ServiceRow) =
                  let visibleRow = newMemo(proc(): bool =
                    let f = tableFilter.get()
                    if f != "All" and item.status != f:
                      return false
                    let q = tableSearch.get().strip().toLowerAscii()
                    if q.len == 0: return true
                    q in item.name.toLowerAscii() or q in item.endpoint.toLowerAscii())
                  show(visibleRow) do ():
                    let isCur = newMemo(proc(): bool = selectedSvcId.get() == item.id)
                    row().style(proc(): StyleAttr =
                      discard densitySig.get()
                      let m = effectiveMetrics(contentRef.engine)
                      let bgTok = if isCur.get(): ptSelected else: ptSurface
                      let hvTok = if isCur.get(): ptSelectedHover else: ptHover
                      styleOf(
                        height(m.rowH),
                        fillWidth(),
                        padding(Space12, 0),
                        gap(Space12),
                        align(saCenter),
                        background(bgTok),
                        hover(background(hvTok)),
                      )).children do ():
                      checkbox(svcChecked[i], "", key = "tbl-chk-" & $i)
                      text(item.name, trControl).style(bold(true), width(170))
                      text(item.endpoint, trMono).style(textColor(ptMuted), grow(1))
                      box().style(width(86), align(saStart)).children do ():
                        badge(item.status, item.tone)
                      text(if item.latencyMs > 0: $item.latencyMs & " ms" else: "—", trMono)
                        .style(width(72), textColor(ptMuted))
                      ghostButton("Inspect", key = "tbl-insp-" & $i).onClick do ():
                        selectedSvcId.set(item.id)
                    divider()

                for idx, svc in InitialServices:
                  renderServiceRow(idx, svc)

            # Master-Detail Inspector Card
            card("Selected Service Inspector", "Live detail pane synchronized with table selection") do ():
              proc renderServiceInspector(item: ServiceRow) =
                show(proc(): bool = selectedSvcId.get() == item.id) do ():
                  row().style(fillWidth(), gap(Space16), align(saCenter)).children do ():
                    avatar(item.name[0..1].toUpperAscii(), 36, item.tone)
                    column().style(gap(Space2), grow(1)).children do ():
                      row().style(gap(Space8), align(saCenter)).children do ():
                        heading(item.name)
                        badge(item.status, item.tone)
                      monoText(item.endpoint).style(textColor(ptMuted))
                    column().style(gap(Space4), width(180)).children do ():
                      caption("CPU Budget: " & $int(item.cpuLoad * 100.0'f32) & "%")
                      progress(newSignal(item.cpuLoad), 1'f32)
                    primaryButton("Restart", key = "insp-restart-" & item.id).onClick do ():
                      fireToast("Restarted " & item.name)

              for svc in InitialServices:
                renderServiceInspector(svc)

          # === PAGE 7: COMPLEX COMPOSITE #2 — SETTINGS WORKSPACE ===
          show(proc(): bool = activePage.get() == gpSettings) do ():
            card("Application Preferences", "Real-world desktop settings panel combining Tabs, Switches, Selects, Sliders & Modal confirmation") do ():
              tabs(settingsTab, [
                ("general", "General"),
                ("appearance", "Appearance"),
                ("network", "Updates & Network"),
              ], key = "set-tabs")

              show(proc(): bool = settingsTab.get() == "general") do ():
                column().style(gap(Space12), fillWidth()).children do ():
                  row().style(align(saCenter), justify(sjSpaceBetween), fillWidth()).children do ():
                    column().style(gap(Space2)).children do ():
                      text("Launch at Login", trAction).style(bold(true))
                      caption("Register native SMAppService / Startup / XDG Autostart item")
                    switch(setLogin, "", key = "set-login")
                  divider()
                  row().style(align(saCenter), justify(sjSpaceBetween), fillWidth()).children do ():
                    column().style(gap(Space2)).children do ():
                      text("Crash Recovery Autosave", trAction).style(bold(true))
                      caption("Write periodic .nimi-recovery snapshots while editing")
                    switch(setRecovery, "", key = "set-rec")
                  row().style(align(saCenter), justify(sjSpaceBetween), fillWidth()).children do ():
                    column().style(gap(Space2)).children do ():
                      text("Autosave Interval (seconds)", trAction).style(bold(true))
                      caption("Minimum delay between recovery snapshots")
                    stepper(setAutoSec, 5, 300, 5, key = "set-sec")
                  divider()
                  row().style(gap(Space16), align(saStart)).children do ():
                    formField("Default Workspace Directory") do ():
                      textInput(setWorkspace, key = "set-ws")
                    formField("Interface Language") do ():
                      selectDropdown(setLang, [
                        ("zh-CN", "简体中文"),
                        ("en-US", "English (US)"),
                        ("ja-JP", "日本語"),
                      ], key = "set-lang", widthPx = 220)

              show(proc(): bool = settingsTab.get() == "appearance") do ():
                column().style(gap(Space12), fillWidth()).children do ():
                  row().style(align(saCenter), justify(sjSpaceBetween), fillWidth()).children do ():
                    column().style(gap(Space2)).children do ():
                      text("Color Theme", trAction).style(bold(true))
                      caption("Applies instantaneously without recreating window state")
                    segmented(themePreset, [
                      (tpLight, "Light"),
                      (tpDark, "Dark"),
                      (tpNeutral, "Neutral"),
                      (tpHighContrast, "High Contrast"),
                    ], key = "set-theme")
                  divider()
                  row().style(align(saCenter), justify(sjSpaceBetween), fillWidth()).children do ():
                    column().style(gap(Space2)).children do ():
                      text("Density", trAction).style(bold(true))
                      caption("Standard (32px controls) vs Compact (28px controls)")
                    segmented(densitySig, [
                      (tdStandard, "Standard"),
                      (tdCompact, "Compact"),
                    ], key = "set-dens")
                  divider()
                  row().style(align(saCenter), justify(sjSpaceBetween), fillWidth()).children do ():
                    column().style(gap(Space2)).children do ():
                      text("Text Scale Preview", trAction).style(bold(true))
                      caption(proc(): string = "Current scale: " & $int(setScale.get() * 100.0'f32) & "%")
                    slider(setScale, 1.0'f32, 1.5'f32, key = "set-scale")
                  row().style(align(saCenter), justify(sjSpaceBetween), fillWidth()).children do ():
                    column().style(gap(Space2)).children do ():
                      text("Reduce Motion", trAction).style(bold(true))
                      caption("Replace animated progress segments with static indicators")
                    switch(setReduced, "", key = "set-motion")

              show(proc(): bool = settingsTab.get() == "network") do ():
                column().style(gap(Space12), fillWidth()).children do ():
                  row().style(align(saCenter), justify(sjSpaceBetween), fillWidth()).children do ():
                    column().style(gap(Space2)).children do ():
                      text("Ed25519 Signed Auto-Updates", trAction).style(bold(true))
                      caption("Verify release manifests & SHA-256 checksums before atomic swap")
                    switch(setAutoUpd, "", key = "set-upd")
                  formField("Proxy Configuration") do ():
                    selectDropdown(setProxy, [
                      ("system", "Follow System Proxy"),
                      ("direct", "Direct Connection"),
                      ("socks5", "Local SOCKS5 (127.0.0.1:1080)"),
                    ], key = "set-proxy", widthPx = 260)
                  accordion("Advanced Diagnostics & Reset", setAdvOpen, key = "set-adv") do ():
                    alert("Resetting Preferences",
                          "This restores theme, density, and workspace defaults. Your files are not affected.",
                          btWarning)
                    dangerButton("Reset All Preferences...", key = "set-reset-btn").onClick do ():
                      resetModalOpen.set(true)

              divider()
              row().style(gap(Space8), justify(sjEnd), fillWidth()).children do ():
                button("Discard", key = "set-discard").onClick do ():
                  fireToast("Reverted unsaved preference changes")
                primaryButton("Apply Preferences", key = "set-apply").onClick do ():
                  if contentRef != nil:
                    contentRef.setTextScale(setScale.peek())
                    contentRef.setReducedMotion(setReduced.peek())
                  fireToast("Preferences applied")

  # --- Global Overlays: Modal Dialogs & Floating Toast ---
  modalDialog(modalOpen, "Deploy Release v0.9.5?",
              "Manifest Ed25519 signature and payload SHA-256 have been verified.",
              widthPx = 420) do ():
    alert("Atomic Swap Enabled",
          "The current binary is backed up to .prev and automatically restored if health checks fail.",
          btAccent)
    row().style(gap(Space8), align(saCenter)).children do ():
      caption("Press")
      kbd("Esc")
      caption("or click Cancel to dismiss.")
  do ():
    button("Cancel", key = "dlg-cancel").onClick do ():
      modalOpen.set(false)
    primaryButton("Install & Restart", key = "dlg-ok").onClick do ():
      modalOpen.set(false)
      fireToast("Update v0.9.5 staged and verified")

  modalDialog(resetModalOpen, "Reset all preferences?",
              "Theme, density, and text scale will return to v0.2 defaults.",
              widthPx = 400) do ():
    text("You can change these settings again at any time from the Appearance tab.", trControl)
  do ():
    button("Cancel", key = "rdlg-cancel").onClick do ():
      resetModalOpen.set(false)
    dangerButton("Reset Preferences", key = "rdlg-confirm").onClick do ():
      resetModalOpen.set(false)
      themePreset.set(tpLight)
      densitySig.set(tdStandard)
      setScale.set(1.0'f32)
      setReduced.set(false)
      if contentRef != nil:
        contentRef.setTextScale(1.0'f32)
        contentRef.setReducedMotion(false)
      fireToast("All preferences restored to defaults")

  toastBanner(toastVisible, proc(): string = toastMsg.get(), btSuccess) do ():
    toastVisible.set(false)

contentRef = content

proc galleryContent*(): UiContent = content

when isMainModule:
  app.whenReady do ():
    let w = newWindow(WindowOptions(
      title: "Nimi Design Gallery",
      width: 1120,
      height: 760,
      content: content
    ))
    w.invalidate()
    if existsEnv("NIMI_SMOKE"):
      discard renderContent(content, 1120, 760)
      content.setTheme(darkTheme())
      discard renderContent(content, 1120, 760)
      content.setDensity(tdCompact)
      discard renderContent(content, 1120, 760)
      app.quit()

  app.run()
