## Nimi Native UI Design System Gallery (docs/design-system/README.md v0.1).
##
## Showcases all default basic controls across Light / Dark / High-Contrast
## themes and Standard / Compact densities, with live interactive states.
##
##   nim c -r --path:src examples/design-gallery/main.nim

import std/os

import nimi
import nimi/ui

var contentRef: UiContent

let content = uiView do ():
  let themeChoice = newSignal("light")
  let densityChoice = newSignal("standard")
  let busyState = newSignal(false)
  let checkedA = newSignal(true)
  let checkedB = newSignal(false)
  let checkedDis = newSignal(true)
  let radioChoice = newSignal("option1")
  let switchOn = newSignal(true)
  let sliderVal = newSignal(0.62'f32)
  let inputVal = newSignal("Nimi Native UI")
  let invalidVal = newSignal("bad@")
  let readOnlyVal = newSignal("/usr/local/bin:/opt/homebrew/bin")
  let secretVal = newSignal("super-secret")
  let searchVal = newSignal("PATH")
  let notesVal = newSignal("Line 1: Default body typography (14/22)\nLine 2: Supports wrapping & scrolling.")
  let clicks = newSignal(0)

  let sectionStyle = styleOf(
    background(ptSurface),
    border(1, ptLine),
    radius(RadiusPanel),
    padding(Space16),
    gap(Space12),
    fillWidth(),
  )

  scrollView(key = "gallery-scroll", height = 0).style(fill()).children do ():
    column().style(padding(Space24), gap(Space16), fillWidth()).children do ():
      # Header & Theme / Density Controls
      row().style(align(saCenter), justify(sjSpaceBetween), fillWidth(), gap(Space12)).children do ():
        column().style(gap(Space4)).children do ():
          title("Nimi Native UI Gallery")
          caption("Default styles from docs/design-system/README.md (v0.1)")
        row().style(gap(Space8), align(saCenter)).children do ():
          button("Light", key = "theme-light").onClick do ():
            themeChoice.set("light")
            if contentRef != nil: contentRef.setTheme(lightTheme())
          button("Dark", key = "theme-dark").onClick do ():
            themeChoice.set("dark")
            if contentRef != nil: contentRef.setTheme(darkTheme())
          button("High Contrast", key = "theme-hc").onClick do ():
            themeChoice.set("hc")
            if contentRef != nil: contentRef.setTheme(highContrastTheme(false))
          button("Standard", key = "density-std").onClick do ():
            densityChoice.set("standard")
            if contentRef != nil: contentRef.setDensity(tdStandard)
          button("Compact", key = "density-cmp").onClick do ():
            densityChoice.set("compact")
            if contentRef != nil: contentRef.setDensity(tdCompact)

      divider()

      # Buttons
      column().style(sectionStyle).children do ():
        heading("Buttons & Variants")
        row().style(gap(Space8), align(saCenter)).children do ():
          primaryButton("Primary", key = "btn-primary").onClick do ():
            clicks.set(clicks.get() + 1)
          button("Secondary", key = "btn-secondary").onClick do ():
            clicks.set(clicks.get() + 1)
          ghostButton("Ghost", key = "btn-ghost").onClick do ():
            clicks.set(clicks.get() + 1)
          dangerButton("Danger", key = "btn-danger").onClick do ():
            clicks.set(clicks.get() + 1)
          linkButton("Link Action", key = "btn-link").onClick do ():
            clicks.set(clicks.get() + 1)
          iconButton("+", key = "btn-icon").onClick do ():
            clicks.set(clicks.get() + 1)
        row().style(gap(Space8), align(saCenter)).children do ():
          primaryButton("Disabled Primary", key = "btn-dis-pri").disabled(true)
          button("Disabled Secondary", key = "btn-dis-sec").disabled(true)
          primaryButton("Toggle Busy", key = "btn-busy")
            .busy(busyState)
            .onClick do ():
              busyState.set(not busyState.get())
          caption(proc(): string = "Clicks: " & $clicks.get())

      # Text Inputs
      column().style(sectionStyle).children do ():
        heading("TextInput, SearchField & TextArea")
        row().style(gap(Space16), align(saStart)).children do ():
          column().style(gap(Space4)).children do ():
            caption("Default Input")
            textInput(inputVal, key = "inp-default", placeholder = "Enter value")
          column().style(gap(Space4)).children do ():
            caption("Invalid State")
            textInput(invalidVal, key = "inp-invalid", placeholder = "Email").invalid(true)
            text("Invalid email format", trCaption).style(textColor(ptDanger))
        row().style(gap(Space16), align(saStart)).children do ():
          column().style(gap(Space4)).children do ():
            caption("Read-Only")
            textInput(readOnlyVal, key = "inp-ro").readOnly(true)
          column().style(gap(Space4)).children do ():
            caption("Password (Masked)")
            textInput(secretVal, key = "inp-secret").secret(true)
        row().style(gap(Space16), align(saStart)).children do ():
          column().style(gap(Space4)).children do ():
            caption("SearchField")
            searchField(searchVal, key = "inp-search", placeholder = "Filter variables...")
        column().style(gap(Space4), fillWidth()).children do ():
          caption("TextArea (4-line body default)")
          textArea(notesVal, key = "inp-area", placeholder = "Multiline notes...")

      # Selection Controls
      column().style(sectionStyle).children do ():
        heading("Checkbox, Radio & Switch")
        row().style(gap(Space24), align(saCenter)).children do ():
          checkbox(checkedA, "Checked", key = "chk-a")
          checkbox(checkedB, "Mixed", key = "chk-mixed").mixed(true)
          checkbox(checkedDis, "Disabled", key = "chk-dis").disabled(true)
        row().style(gap(Space24), align(saCenter)).children do ():
          radioOption(radioChoice, "option1", "User Scope", key = "rad-1")
          radioOption(radioChoice, "option2", "System Scope", key = "rad-2")
          radioOption(radioChoice, "option3", "Disabled", key = "rad-3").disabled(true)
        row().style(gap(Space24), align(saCenter)).children do ():
          switch(switchOn, "Auto-sync", key = "sw-1")
          switch(switchOn, "Disabled Switch", key = "sw-2").disabled(true)

      # Slider, Progress & Badges
      column().style(sectionStyle).children do ():
        heading("Slider, Progress & Badges")
        row().style(gap(Space16), align(saCenter)).children do ():
          slider(sliderVal, 0'f32, 1'f32, key = "sld-main")
          caption(proc(): string = $int(sliderVal.get() * 100.0'f32) & "%")
        row().style(gap(Space16), align(saCenter)).children do ():
          progress(sliderVal, 1'f32, key = "prg-det")
          progressIndeterminate(key = "prg-indet")
        row().style(gap(Space8), align(saCenter)).children do ():
          badge("Neutral", btNeutral)
          badge("Accent", btAccent)
          badge("Success", btSuccess)
          badge("Warning", btWarning)
          badge("Danger", btDanger)

      # Typography Scale
      column().style(sectionStyle).children do ():
        heading("Typography Roles")
        title("Title (20/28 · 600)")
        heading("Heading (16/24 · 600)")
        text("Body (14/22 · 400) — 中文 A9 Ågj baseline check")
        monoText("/usr/local/bin/nimi --version (Mono 13/20)")
        caption("Caption (12/18 · 400 · Muted)")

contentRef = content

app.whenReady do ():
  let w = newWindow(WindowOptions(
    title: "Nimi Design Gallery",
    width: 960,
    height: 720,
    content: content
  ))
  w.invalidate()
  if existsEnv("NIMI_SMOKE"):
    discard renderContent(content, 960, 720)
    content.setTheme(darkTheme())
    discard renderContent(content, 960, 720)
    content.setDensity(tdCompact)
    discard renderContent(content, 960, 720)
    app.quit()

app.run()
