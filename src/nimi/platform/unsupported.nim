## Explicit failure defaults for partial platform implementations.
## Backends replace supported operations; no callback remains nil.
import std/macros
import ./contract

proc unsupported(platform, operation: string) {.noreturn.} =
  raise newException(UnsupportedBackendError, platform & ": unsupported operation " & operation)

macro fillUnsupported(target: typed, platformExpr: string, typeName: static[string]): untyped =
  ## Auto-populate every `proc` field of a `ref object` from `contract.nim` so
  ## `unsupported.nim` never drifts when new platform hooks are added.
  result = newStmtList()
  var objTy = getTypeImpl(target)
  if objTy.kind == nnkRefTy:
    objTy = getTypeImpl(objTy[0])
  let recList = objTy[2]
  for identDef in recList:
    let fieldType = identDef[^2]
    if fieldType.kind == nnkProcTy:
      let formalParams = copyNimTree(fieldType[0])
      for i in 0 ..< identDef.len - 2:
        let fieldSym = identDef[i]
        let fieldName = fieldSym.strVal
        let opLit = newLit(typeName & "." & fieldName)
        let body = quote do:
          unsupported(`platformExpr`, `opLit`)
        let lam = newNimNode(nnkLambda)
        lam.add newEmptyNode() # name
        lam.add newEmptyNode() # term rewriting
        lam.add newEmptyNode() # generics
        lam.add copyNimTree(formalParams)
        lam.add newEmptyNode() # pragmas
        lam.add newEmptyNode() # reserved
        lam.add body
        result.add newAssignment(newDotExpr(target, ident(fieldName)), lam)

proc newUnsupportedDialogs*(platform: string): Dialogs =
  result = Dialogs()
  fillUnsupported(result, platform, "Dialogs")

proc newUnsupportedClipboard*(platform: string): Clipboard =
  result = Clipboard()
  fillUnsupported(result, platform, "Clipboard")

proc newUnsupportedNativeWindow*(platform: string): NativeWindow =
  result = NativeWindow()
  fillUnsupported(result, platform, "NativeWindow")
  result.setAppearance = proc(dark: bool) = discard
  result.setCursor = proc(cursor: CursorShape) = discard
  result.updatePageTrust = proc(trust: PageTrust) = discard

proc newUnsupportedBackend*(platform: string): Backend =
  result = Backend()
  fillUnsupported(result, platform, "Backend")
  result.capabilities = proc(): set[PlatformCapability] = {}
  result.webViewAvailable = proc(): bool = false
  result.openAtLogin = proc(): bool = false
  result.wasOpenedAtLogin = proc(): bool = false
  result.name = platform
  result.dialogs = newUnsupportedDialogs(platform)
  result.clipboard = newUnsupportedClipboard(platform)
