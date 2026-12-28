## Compile-time Nim AST reflection and `bindService` / `bindBackground` macros.

import std/[json, macros, options, strutils]

import ./ipc_registry

export options

proc typeName(t: NimNode): string =
  case t.kind
  of nnkSym, nnkIdent:
    t.strVal
  of nnkRefTy, nnkPtrTy:
    typeName(t[0])
  of nnkBracketExpr:
    var parts: seq[string]
    for i in 0 ..< t.len:
      parts.add typeName(t[i])
    parts.join(".")
  of nnkEmpty:
    "void"
  else:
    t.repr

proc typeNode(t: NimNode): NimNode =
  case t.kind
  of nnkRefTy, nnkPtrTy:
    typeNode(t[0])
  else:
    t

proc cleanIdentName(n: NimNode): string =
  case n.kind
  of nnkPostfix:
    cleanIdentName(n[1])
  of nnkPragmaExpr:
    cleanIdentName(n[0])
  of nnkSym, nnkIdent:
    n.strVal
  else:
    n.repr

proc resolveTsTypeAndEmitSchemas(t: NimNode, regStmts: NimNode,
                                 visited: var seq[string]): string

proc collectRecFields(recList: NimNode, fields: var NimNode,
                      regStmts: NimNode, visited: var seq[string]) =
  if recList.kind in {nnkEmpty, nnkNilLit}:
    return
  case recList.kind
  of nnkRecList:
    for item in recList:
      collectRecFields(item, fields, regStmts, visited)
  of nnkIdentDefs:
    if recList.len >= 3:
      let fieldType = recList[^2]
      let isOpt = fieldType.kind == nnkBracketExpr and
                  fieldType.len == 2 and
                  typeName(fieldType[0]) in ["Option", "options.Option"]
      let innerTs =
        if isOpt:
          resolveTsTypeAndEmitSchemas(fieldType[1], regStmts, visited) & " | null"
        else:
          resolveTsTypeAndEmitSchemas(fieldType, regStmts, visited)
      for j in 0 ..< recList.len - 2:
        let fname = cleanIdentName(recList[j])
        if fname.len > 0 and fname != "_":
          fields.add newTree(nnkObjConstr, bindSym"TypeFieldDef",
            newTree(nnkExprColonExpr, ident("name"), newLit(fname)),
            newTree(nnkExprColonExpr, ident("tsType"), newLit(innerTs)),
            newTree(nnkExprColonExpr, ident("optional"), newLit(isOpt)))
  of nnkRecCase:
    collectRecFields(recList[0], fields, regStmts, visited)
    for b in 1 ..< recList.len:
      let branch = recList[b]
      if branch.len > 0:
        collectRecFields(branch[^1], fields, regStmts, visited)
  else:
    discard

proc resolveTsTypeAndEmitSchemas(t: NimNode, regStmts: NimNode,
                                 visited: var seq[string]): string =
  if t.kind == nnkEmpty:
    return "void"
  if t.kind in {nnkRefTy, nnkPtrTy}:
    return resolveTsTypeAndEmitSchemas(t[0], regStmts, visited)
  if t.kind == nnkBracketExpr and t.len >= 2:
    let head = typeName(t[0])
    if head in ["seq", "openArray"]:
      let elem = resolveTsTypeAndEmitSchemas(t[1], regStmts, visited)
      if elem.contains(" | "):
        return "(" & elem & ")[]"
      return elem & "[]"
    if head in ["Option", "options.Option"]:
      let elem = resolveTsTypeAndEmitSchemas(t[1], regStmts, visited)
      return elem & " | null"
    if head in ["Table", "OrderedTable"] and t.len >= 3:
      let val = resolveTsTypeAndEmitSchemas(t[2], regStmts, visited)
      return "Record<string, " & val & ">"

  let name = typeName(t)
  case name
  of "string", "cstring":
    return "string"
  of "int", "int8", "int16", "int32", "int64",
     "uint", "uint8", "uint16", "uint32", "uint64",
     "float", "float32", "float64", "BiggestInt":
    return "number"
  of "bool":
    return "boolean"
  of "void":
    return "void"
  of "JsonNode":
    return "unknown"
  else:
    discard

  if t.kind == nnkSym:
    let symName = t.strVal
    let impl = getTypeImpl(t)
    var objNode = impl
    if objNode.kind in {nnkRefTy, nnkPtrTy} and objNode.len > 0:
      objNode = getTypeImpl(objNode[0])
    if objNode.kind == nnkObjectTy and symName.len > 0 and
        symName notin ["JsonNodeObj", "RootObj", "Exception", "CatchableError"]:
      if symName notin visited:
        visited.add symName
        var fieldsBracket = newNimNode(nnkBracket)
        if objNode.len >= 3:
          collectRecFields(objNode[2], fieldsBracket, regStmts, visited)
        let schemaExpr = newTree(nnkObjConstr, bindSym"TypeSchemaDef",
          newTree(nnkExprColonExpr, ident("name"), newLit(symName)),
          newTree(nnkExprColonExpr, ident("kind"), bindSym"tskInterface"),
          newTree(nnkExprColonExpr, ident("fields"),
            newTree(nnkPrefix, ident("@"), fieldsBracket)))
        regStmts.add newCall(bindSym"registerTypeSchema", schemaExpr)
      return symName
    elif objNode.kind == nnkEnumTy and symName.len > 0:
      if symName notin visited:
        visited.add symName
        var valsBracket = newNimNode(nnkBracket)
        for k in 1 ..< objNode.len:
          let ev = cleanIdentName(objNode[k])
          if ev.len > 0:
            valsBracket.add newLit(ev)
        let schemaExpr = newTree(nnkObjConstr, bindSym"TypeSchemaDef",
          newTree(nnkExprColonExpr, ident("name"), newLit(symName)),
          newTree(nnkExprColonExpr, ident("kind"), bindSym"tskEnum"),
          newTree(nnkExprColonExpr, ident("enumValues"),
            newTree(nnkPrefix, ident("@"), valsBracket)))
        regStmts.add newCall(bindSym"registerTypeSchema", schemaExpr)
      return symName
  "unknown"

proc resolveProc(p: NimNode, serviceName: string): NimNode =
  if p.kind == nnkSym:
    return p
  if p.kind in {nnkClosedSymChoice, nnkOpenSymChoice}:
    var matches: seq[NimNode]
    for candidate in p:
      let t = getTypeImpl(candidate)
      if t.kind == nnkProcTy:
        let formal = t[0]
        if formal.len > 1 and typeName(formal[1][^2]) == serviceName:
          matches.add candidate
    if matches.len == 1:
      return matches[0]
    if matches.len > 1:
      error("bindService: ambiguous method " & p.repr &
            "; rename it or bind a uniquely named proc", p)
    error("bindService: no overload of " & p.repr & " takes " &
          serviceName & " as its first parameter", p)
  error("bindService: expected a proc, got " & $p.kind, p)

macro bindService*(instance: typed, procs: varargs[typed]): untyped =
  ## Register a UI-thread service instance and the procs pages may call.
  let serviceName = typeName(getTypeInst(instance))
  var methodDefs = newNimNode(nnkBracket)
  var schemaRegs = newStmtList()
  var visited: seq[string]

  for p in procs:
    let chosen = resolveProc(p, serviceName)
    let impl = getTypeImpl(chosen)
    let formal = impl[0]
    let retType = formal[0]
    let procName = chosen.strVal.split('.')[^1]

    var paramDefs = newNimNode(nnkBracket)
    var callNode = newCall(chosen)
    callNode.add ident("inst")

    var argIndex = 0
    var requiredArgs = 0
    for i in 2 ..< formal.len:
      let rawParamType = formal[i][^2]
      let paramType = typeNode(rawParamType)
      let isOpt = rawParamType.kind == nnkBracketExpr and
                  rawParamType.len == 2 and
                  typeName(rawParamType[0]) in ["Option", "options.Option"]
      let tsParam = resolveTsTypeAndEmitSchemas(rawParamType, schemaRegs, visited)
      for j in 0 ..< formal[i].len - 2:
        let paramName = formal[i][j].strVal
        let decodeInst = newTree(nnkBracketExpr, bindSym"decodeArg", paramType)
        let argNode = newCall(bindSym"argAt", ident("args"), newLit(argIndex),
                              newLit(isOpt))
        callNode.add newCall(decodeInst, argNode)
        paramDefs.add newTree(nnkObjConstr, bindSym"ParamDef",
          newTree(nnkExprColonExpr, ident("name"), newLit(paramName)),
          newTree(nnkExprColonExpr, ident("typ"), newLit(typeName(rawParamType))),
          newTree(nnkExprColonExpr, ident("tsType"), newLit(tsParam)))
        inc argIndex
        if not isOpt:
          requiredArgs = argIndex

    let isVoid = retType.kind == nnkEmpty or retType.repr == "void"
    let tsRet = if isVoid: "void"
                else: resolveTsTypeAndEmitSchemas(retType, schemaRegs, visited)
    let fullMethodName = serviceName & "." & procName
    let checkArgsStmt = newCall(bindSym"requireArgCount", newLit(fullMethodName),
                                ident("args"), newLit(requiredArgs))
    let body =
      if isVoid:
        newStmtList(checkArgsStmt, callNode, newCall(bindSym"newJNull"))
      else:
        let encInst = newTree(nnkBracketExpr, bindSym"encodeResult",
                              typeNode(retType))
        newStmtList(checkArgsStmt, newTree(nnkReturnStmt, newCall(encInst, callNode)))

    let lambda = newProc(
      params = @[bindSym"JsonNode",
                 newIdentDefs(ident("args"), bindSym"JsonNode")],
      body = body,
      procType = nnkLambda)

    methodDefs.add newTree(nnkObjConstr, bindSym"MethodDef",
      newTree(nnkExprColonExpr, ident("name"), newLit(procName)),
      newTree(nnkExprColonExpr, ident("params"),
               newTree(nnkPrefix, ident("@"), paramDefs)),
      newTree(nnkExprColonExpr, ident("resultType"),
               newLit(if isVoid: "void" else: typeName(retType))),
      newTree(nnkExprColonExpr, ident("tsResultType"), newLit(tsRet)),
      newTree(nnkExprColonExpr, ident("call"), lambda))

  let serviceDef = newTree(nnkObjConstr, bindSym"ServiceDef",
    newTree(nnkExprColonExpr, ident("name"), newLit(serviceName)),
    newTree(nnkExprColonExpr, ident("methods"),
             newTree(nnkPrefix, ident("@"), methodDefs)))

  let bindBlock = newStmtList(
    schemaRegs,
    newTree(nnkLetSection,
            newIdentDefs(ident("inst"), newEmptyNode(), instance)),
    newCall(bindSym"bindServiceImpl", serviceDef))

  result = newTree(nnkBlockStmt, newEmptyNode(), bindBlock)

macro bindBackground*(serviceName: static[string],
                      procs: varargs[typed]): untyped =
  ## Macro-driven typed background IPC registration.
  ## Binds `{.gcsafe.}` Nim procs directly to the background worker pool with
  ## automatic JSON argument decoding, result encoding, optional trailing
  ## `IpcCallContext` injection, and full TypeScript interface generation.
  var bgMethods = newNimNode(nnkBracket)
  var wrapperProcs = newStmtList()
  var schemaRegs = newStmtList()
  var visited: seq[string]

  for idx, p in procs:
    let chosen =
      if p.kind == nnkSym: p
      elif p.kind in {nnkClosedSymChoice, nnkOpenSymChoice} and p.len == 1: p[0]
      else:
        error("bindBackground: expected an unambiguous proc symbol, got " & p.repr, p)
    let impl = getTypeImpl(chosen)
    let formal = impl[0]
    let retType = formal[0]
    let procName = chosen.strVal.split('.')[^1]
    let wrapperName = genSym(nskProc, "bgWrap_" & procName)

    var paramDefs = newNimNode(nnkBracket)
    var callNode = newCall(chosen)
    let rawArgsSym = ident("rawArgs")
    let ctxSym = ident("ctx")
    let parsedArgsSym = genSym(nskLet, "parsedArgs")

    var argIndex = 0
    var requiredArgs = 0
    for i in 1 ..< formal.len:
      let pType = formal[i][^2]
      let pTypeName = typeName(pType)
      let isOpt = pType.kind == nnkBracketExpr and pType.len == 2 and
                  typeName(pType[0]) in ["Option", "options.Option"]
      for j in 0 ..< formal[i].len - 2:
        let pName = formal[i][j].strVal
        if pTypeName == "IpcCallContext":
          callNode.add ctxSym
        else:
          let tsParam = resolveTsTypeAndEmitSchemas(pType, schemaRegs, visited)
          let decodeInst = newTree(nnkBracketExpr, bindSym"decodeArg", typeNode(pType))
          let argNode = newCall(bindSym"argAt", parsedArgsSym, newLit(argIndex),
                                newLit(isOpt))
          callNode.add newCall(decodeInst, argNode)
          paramDefs.add newTree(nnkObjConstr, bindSym"ParamDef",
            newTree(nnkExprColonExpr, ident("name"), newLit(pName)),
            newTree(nnkExprColonExpr, ident("typ"), newLit(pTypeName)),
            newTree(nnkExprColonExpr, ident("tsType"), newLit(tsParam)))
          inc argIndex
          if not isOpt:
            requiredArgs = argIndex

    let isVoid = retType.kind == nnkEmpty or retType.repr == "void"
    let tsRet = if isVoid: "void"
                else: resolveTsTypeAndEmitSchemas(retType, schemaRegs, visited)
    let fullMethodName = serviceName & "." & procName

    let invokeStmt =
      if isVoid:
        newStmtList(callNode, newLit("null"))
      else:
        let encStrInst = newTree(nnkBracketExpr, bindSym"encodeResultStr",
                                 typeNode(retType))
        newStmtList(newCall(encStrInst, callNode))

    let wrapperBody = newStmtList(
      newTree(nnkLetSection,
        newIdentDefs(parsedArgsSym, newEmptyNode(),
          newCall(bindSym"parseArgsArray", rawArgsSym))),
      newCall(bindSym"requireArgCount", newLit(fullMethodName),
              parsedArgsSym, newLit(requiredArgs)),
      newTree(nnkPragmaBlock,
        newTree(nnkPragma, ident("gcsafe")),
        invokeStmt)
    )

    let wrapperProc = newTree(nnkProcDef,
      wrapperName,
      newEmptyNode(),
      newEmptyNode(),
      newTree(nnkFormalParams,
        bindSym"string",
        newIdentDefs(rawArgsSym, bindSym"string"),
        newIdentDefs(ctxSym, bindSym"IpcCallContext")),
      newTree(nnkPragma, ident("nimcall"), ident("gcsafe")),
      newEmptyNode(),
      wrapperBody)
    wrapperProcs.add wrapperProc

    bgMethods.add newCall(bindSym"backgroundMethod",
      newLit(procName),
      wrapperName,
      newTree(nnkExprEqExpr, ident("params"), paramDefs),
      newTree(nnkExprEqExpr, ident("resultType"),
        newLit(if isVoid: "void" else: typeName(retType))),
      newTree(nnkExprEqExpr, ident("tsResultType"), newLit(tsRet)))

  result = newTree(nnkBlockStmt, newEmptyNode(), newStmtList(
    schemaRegs,
    wrapperProcs,
    newCall(bindSym"bindBackgroundService", newLit(serviceName), bgMethods)
  ))
