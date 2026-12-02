## `nimi generate`: compile-and-run TypeScript client & runtime stub emission.

import std/[os, osproc, strtabs]

import ../env
import ./config

const runtimeTemplate* = """export interface StreamOptions<TChunk = unknown> {
  args?: unknown[];
  /** The bridge awaits the handler, including asynchronous handlers. */
  onChunk?: (chunk: TChunk) => void;
  signal?: AbortSignal;
}

export interface NimiBridge {
  call(method: string, ...args: unknown[]): Promise<unknown>;
  stream(method: string, options?: StreamOptions): Promise<unknown>;
  cancel(id: number): void;
  reportError(message: string): void;
  on(name: string, fn: (payload: unknown) => void): () => void;
}

declare global {
  interface Window {
    nimi: NimiBridge;
    mygo?: NimiBridge;
  }
}

export function call<T>(method: string, ...args: unknown[]): Promise<T> {
  return window.nimi.call(method, ...args) as Promise<T>;
}

export function stream<TResult = unknown, TChunk = unknown>(
  method: string,
  options?: StreamOptions<TChunk>,
): Promise<TResult> {
  return window.nimi.stream(method, options as StreamOptions) as Promise<TResult>;
}

export function on<TPayload = unknown>(
  name: string,
  fn: (payload: TPayload) => void,
): () => void {
  return window.nimi.on(name, fn as (payload: unknown) => void);
}
"""

proc runGenerate*(dir: string) =
  let cfg = loadConfig(dir)
  let mainPath = cfg.projectDir / cfg.main
  if not fileExists(mainPath):
    raise fail("main not found: " & mainPath)
  let bindingsPath = cfg.projectDir / cfg.bindings
  createDir(parentDir(bindingsPath))
  let cacheDir = cfg.projectDir / ".nimi"
  createDir(cacheDir)
  let exe = cacheDir / "generate"

  echo "Compiling " & cfg.main & " for client generation…"
  discard runChecked("nim c " & nimCompilerFlags(cfg, release = false) &
    " -d:nimiGenerate --out:" & quoteShell(exe) & " " & quoteShell(mainPath),
    workingDir = cfg.projectDir)

  let (output, code) = execCmdEx(
    quoteShell(exe),
    workingDir = cfg.projectDir,
    options = {},
    env = block:
      var e = newStringTable()
      for k, v in envPairs():
        e[k] = v
      e[EnvNimiGenerate] = bindingsPath
      e)
  if code != 0:
    stderr.write(output)
    raise fail("generation run failed (" & $code & ")")

  let stub = parentDir(bindingsPath) / "nimi-runtime.ts"
  if not fileExists(stub):
    writeFile(stub, runtimeTemplate)
  echo "Generated " & bindingsPath
