## @platforms: all
## Tests for unified read-only semantic snapshots and generational action dispatch
## across both retained and immediate-mode native UI trees.

import std/[json, strutils, unittest]

import nimi/reactive
import nimi/ui

suite "ui semantics (retained)":
  test "exports roles, commitSeq, and dispatches click/setValue actions":
    let count = newSignal(0)
    let textVal = newSignal("init")
    let t = newTester(proc() =
      column().children do ():
        text(proc(): string = "Count: " & $count.get())
        button("Increment", key = "inc").onClick do ():
          count.set(count.get() + 1)
        textInput(textVal, key = "name", placeholder = "Your name")
    )
    defer: t.dispose()

    let s1 = t.semantics(windowId = 42)
    check s1.windowId == 42'u64
    check s1.commitSeq >= 1'u64

    let incIdx = s1.findByKey("inc")
    check incIdx >= 0
    let incNode = s1.nodes[incIdx]
    check incNode.role == srButton
    check incNode.name == "Increment"
    check saClick in incNode.actions

    check t.act(incNode.id, incNode.generation, saClick)
    check count.get() == 1

    let s2 = t.semantics()
    check s2.commitSeq > s1.commitSeq
    let inpIdx = s2.findByKey("name")
    check inpIdx >= 0
    let inpNode = s2.nodes[inpIdx]
    check inpNode.role == srTextInput
    check inpNode.value == "init"
    check saSetValue in inpNode.actions

    check t.act(inpNode.id, inpNode.generation, saSetValue, text = "Nimi")
    check textVal.get() == "Nimi"

    let s3 = t.semantics()
    let j = s3.toJson()
    check j["windowId"].getBiggestInt() == 0
    check j["nodes"].kind == JArray
    check j["nodes"].len == s3.nodes.len

  test "rejects stale generation after unmount and remount":
    let visible = newSignal(true)
    var clicks = 0
    let t = newTester(proc() =
      column().children do ():
        show(visible) do ():
          button("Ephemeral", key = "ephem").onClick do ():
            inc clicks
    )
    defer: t.dispose()

    let s1 = t.semantics()
    let idx1 = s1.findByKey("ephem")
    check idx1 >= 0
    let oldId = s1.nodes[idx1].id
    let oldGen = s1.nodes[idx1].generation

    # Unmount -> stale handle must fail.
    visible.set(false)
    discard t.render()
    check not t.act(oldId, oldGen, saClick)
    check clicks == 0

    # Remount -> slot may be recycled with incremented generation; old generation still rejected!
    visible.set(true)
    discard t.render()
    let s2 = t.semantics()
    let idx2 = s2.findByKey("ephem")
    check idx2 >= 0
    let newNode = s2.nodes[idx2]
    check (newNode.id != oldId) or (newNode.generation != oldGen)
    check not t.act(oldId, oldGen, saClick)
    check clicks == 0
    check t.act(newNode.id, newNode.generation, saClick)
    check clicks == 1

  test "redacts secret input values in snapshot and JSON":
    let pwd = newSignal("s3cr3t")
    let t = newTester(proc() =
      column().children do ():
        textInput(pwd, key = "pwd", placeholder = "Password").secret()
    )
    defer: t.dispose()

    let s = t.semantics()
    let idx = s.findByKey("pwd")
    check idx >= 0
    check s.nodes[idx].secret
    check s.nodes[idx].value == ""
    check not (($s.toJson()).contains("s3cr3t"))

suite "ui semantics (immediate mode)":
  test "exports immediate tree and rejects stale frame generation":
    var hits = 0
    let t = newTester(proc(c: Context) =
      column(c).children(c, proc() =
        text(c, "Immediate")
        button(c, "Tap", (proc() = inc hits), key = "tap")
      )
    )
    let s1 = t.semantics()
    let idx = s1.findByKey("tap")
    check idx >= 0
    let btn = s1.nodes[idx]
    check t.act(btn.id, btn.generation, saClick)
    check hits == 1
    # Advancing frame bumps frameCounter, so old generation is rejected.
    check not t.act(btn.id, btn.generation, saClick)
    check hits == 1

  test "modal overlay blocks background actions while allowing modal actions":
    var bgClicks = 0
    var modalClicks = 0
    let t = newTester(proc(c: Context) =
      column(c).fill().children(c, proc() =
        button(c, "Background", (proc() = inc bgClicks), key = "bg")
      )
      overlay(c, "modal-dlg", modal = true).children(c, proc() =
        button(c, "Confirm", (proc() = inc modalClicks), key = "ok")
      )
    )
    let s = t.semantics()
    let bgIdx = s.findByKey("bg")
    let okIdx = s.findByKey("ok")
    check bgIdx >= 0
    check okIdx >= 0
    check saClick notin s.nodes[bgIdx].actions
    check saClick in s.nodes[okIdx].actions
    check not t.act(s.nodes[bgIdx].id, s.nodes[bgIdx].generation, saClick)
    check bgClicks == 0
    check t.act(s.nodes[okIdx].id, s.nodes[okIdx].generation, saClick)
    check modalClicks == 1
