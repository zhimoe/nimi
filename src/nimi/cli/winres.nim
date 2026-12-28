## Platform-independent Windows resource, ICO, manifest, and Inno Setup helpers.

import std/[os, osproc, strutils]

import ./config

proc appendU16Le(s: var string, value: int) =
  s.add char(value and 0xff)
  s.add char((value shr 8) and 0xff)

proc appendU32Le(s: var string, value: int) =
  s.add char(value and 0xff)
  s.add char((value shr 8) and 0xff)
  s.add char((value shr 16) and 0xff)
  s.add char((value shr 24) and 0xff)

proc pngDimensions*(png: string): tuple[width, height: int] =
  const signature = "\x89PNG\r\n\x1a\n"
  if png.len < 24 or png[0 ..< 8] != signature or png[12 ..< 16] != "IHDR":
    return (0, 0)
  proc be(at: int): int =
    (ord(png[at]) shl 24) or (ord(png[at + 1]) shl 16) or
      (ord(png[at + 2]) shl 8) or ord(png[at + 3])
  (be(16), be(20))

proc pngToIco*(png: string): string =
  ## Wrap a PNG in a single-entry ICO. Windows Vista+ accepts PNG payloads;
  ## ICO directory dimensions are 0..255, where 0 means 256.
  let (width, height) = pngDimensions(png)
  if width <= 0 or height <= 0:
    raise fail("icon is not a PNG with a valid IHDR")
  if width > 256 or height > 256:
    raise fail("PNG icons must be at most 256x256; use an .ico for larger sizes")
  result = newStringOfCap(22 + png.len)
  result.appendU16Le(0)
  result.appendU16Le(1)
  result.appendU16Le(1)
  result.add char(if width == 256: 0 else: width)
  result.add char(if height == 256: 0 else: height)
  result.add '\0'
  result.add '\0'
  result.appendU16Le(1)
  result.appendU16Le(32)
  result.appendU32Le(png.len)
  result.appendU32Le(22)
  result.add png

proc xmlEscape(value: string): string =
  result = value.replace("&", "&amp;")
  result = result.replace("<", "&lt;")
  result = result.replace(">", "&gt;")
  result = result.replace("\"", "&quot;")

proc winVersion(version: string): string =
  var parts = version.strip.split('.')
  while parts.len < 4:
    parts.add "0"
  parts.setLen(4)
  for i in 0 ..< parts.len:
    var numeric = parts[i].len > 0
    for ch in parts[i]:
      if ch notin {'0'..'9'}:
        numeric = false
    if not numeric:
      parts[i] = "0"
  result = parts.join(".")

proc windowsManifest*(name, identifier, version: string): string =
  result = """<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <assemblyIdentity type="win32" name="__IDENTIFIER__" version="__VERSION__" processorArchitecture="*"/>
  <description>__NAME__</description>
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v3">
    <security>
      <requestedPrivileges>
        <requestedExecutionLevel level="asInvoker" uiAccess="false"/>
      </requestedPrivileges>
    </security>
  </trustInfo>
  <compatibility xmlns="urn:schemas-microsoft-com:compatibility.v1">
    <application>
      <supportedOS Id="{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}"/>
    </application>
  </compatibility>
  <application xmlns="urn:schemas-microsoft-com:asm.v3">
    <windowsSettings>
      <dpiAware xmlns="http://schemas.microsoft.com/SMI/2005/WindowsSettings">true/pm</dpiAware>
      <dpiAwareness xmlns="http://schemas.microsoft.com/SMI/2016/WindowsSettings">PerMonitorV2</dpiAwareness>
      <longPathAware xmlns="http://schemas.microsoft.com/SMI/2016/WindowsSettings">true</longPathAware>
    </windowsSettings>
  </application>
</assembly>
"""
  result = result.replace("__IDENTIFIER__", xmlEscape(identifier))
  result = result.replace("__VERSION__", xmlEscape(winVersion(version)))
  result = result.replace("__NAME__", xmlEscape(name))

proc requireSingleLineInno(field, value: string): string =
  if value.find({'\0', '\r', '\n'}) >= 0:
    raise fail("Invalid multiline or NUL metadata in " & field)
  value

proc innoQuote(value: string): string =
  requireSingleLineInno("inno", value).replace("\"", "\"\"").replace("{", "{{")

proc innoSetupScript*(name, slug, identifier, version: string,
                      fileTypes: seq[FileType] = @[], webView2 = false,
                      arch = "amd64"): string =
  ## Generate an Inno Setup 6 `.iss` installer definition for Windows builds.
  let cleanName = requireSingleLineInno("name", name)
  let cleanIdent = requireSingleLineInno("identifier", identifier)
  let cleanVersion = requireSingleLineInno("version", version)
  let appSlug = requireSingleLineInno("slug", if slug.len > 0: slug else: "app")
  let exeName = appSlug & ".exe"
  result = """[Setup]
AppId={{__IDENTIFIER__}
AppName=__APPNAME__
AppVersion=__VERSION__
DefaultDirName={localappdata}\Programs\__SLUG__
DefaultGroupName=__APPNAME__
PrivilegesRequired=lowest
OutputDir=installer
OutputBaseFilename=__SLUG__-setup-__VERSION__
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\__EXE__

[Files]
Source: "__EXE__"; DestDir: "{app}"; Flags: ignoreversion
Source: "WebView2Loader.dll"; DestDir: "{app}"; Flags: ignoreversion skipifsourcedoesntexist
Source: "resources\*"; DestDir: "{app}\resources"; Flags: ignoreversion recursesubdirs createallsubdirs skipifsourcedoesntexist

[Icons]
Name: "{group}\__QUOTED_NAME__"; Filename: "{app}\__EXE__"
Name: "{group}\{cm:UninstallProgram,__QUOTED_NAME__}"; Filename: "{uninstallexe}"

[Run]
Filename: "{app}\__EXE__"; Flags: nowait postinstall skipifsilent
""".multiReplace([("__IDENTIFIER__", cleanIdent), ("__APPNAME__", cleanName.replace("{", "{{")),
    ("__QUOTED_NAME__", innoQuote(cleanName)), ("__EXE__", exeName),
    ("__SLUG__", appSlug), ("__VERSION__", cleanVersion)])
  if arch == "arm64":
    result = result.replace("x64compatible", "arm64")
  if fileTypes.len > 0:
    result = result.replace("PrivilegesRequired=lowest\n",
      "PrivilegesRequired=lowest\nChangesAssociations=yes\n")
    result.add "\n[Registry]\n"
    for kind in fileTypes:
      let ext = requireSingleLineInno("fileTypes.extension", kind.extension)
      let progId = cleanIdent & "." & ext
      let classes = "Root: HKCU; Subkey: \"Software\\Classes\\"
      result.add classes & "." & ext & "\\OpenWithProgids\"; ValueType: string; " &
        "ValueName: \"" & progId & "\"; ValueData: \"\"; Flags: uninsdeletevalue uninsdeletekeyifempty\n"
      result.add classes & progId & "\"; ValueType: string; ValueData: \"" &
        innoQuote(kind.name) & "\"; Flags: uninsdeletekey\n"
      result.add classes & progId & "\\DefaultIcon\"; ValueType: string; ValueData: \"{app}\\" &
        exeName & ",0\"\n"
      result.add classes & progId & "\\shell\\open\\command\"; ValueType: string; ValueData: " &
        "\"\"\"{app}\\" & exeName & "\"\" --nimi-open-file \"\"%1\"\"\"\n"
  if webView2:
    result.add """

[Code]
function WebView2Installed(): Boolean;
var
  Version: String;
begin
  Result :=
    (RegQueryStringValue(HKLM32, 'SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}', 'pv', Version) and
      (Version <> '') and (Version <> '0.0.0.0')) or
    (RegQueryStringValue(HKCU, 'SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}', 'pv', Version) and
      (Version <> '') and (Version <> '0.0.0.0'));
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Bootstrapper, Path, Verify: String;
  Code: Integer;
begin
  Result := '';
  if WebView2Installed() then
    Exit;
  Bootstrapper := 'MicrosoftEdgeWebview2Setup.exe';
  try
    DownloadTemporaryFile('https://go.microsoft.com/fwlink/p/?LinkId=2124703', Bootstrapper, '', nil);
    Path := ExpandConstant('{tmp}\') + Bootstrapper;
    StringChangeEx(Path, '''', '''''', True);
    Verify := '-NoProfile -NonInteractive -Command "'
      + '$s = Get-AuthenticodeSignature -LiteralPath ''' + Path + '''; '
      + 'if ($s.Status -ne ''Valid'' -or $s.SignerCertificate.Subject -notlike ''*O=Microsoft Corporation*'') { exit 1 }"';
    if not Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
        Verify, '', SW_HIDE, ewWaitUntilTerminated, Code) or (Code <> 0) then begin
      Result := 'The Microsoft WebView2 installer signature could not be verified.';
      Exit;
    end;
    if not Exec(ExpandConstant('{tmp}\') + Bootstrapper, '/silent /install', '',
        SW_HIDE, ewWaitUntilTerminated, Code) or (Code <> 0) or not WebView2Installed() then
      Result := 'The Microsoft WebView2 Runtime could not be installed.';
  except
    Result := 'The Microsoft WebView2 Runtime is required. ' + GetExceptionMessage();
  end;
end;
"""

proc quoteRc(path: string): string =
  "\"" & path.replace('\\', '/').replace("\"", "\\\"") & "\""

proc preparePngForIco(workDir, pngPath: string): string =
  let raw = readFile(pngPath)
  let (w, h) = pngDimensions(raw)
  if w > 256 or h > 256:
    let sips = findExe("sips")
    if sips.len > 0:
      let resized = workDir / "icon_256.png"
      let (_, code) = execCmdEx(quoteShell(sips) & " -z 256 256 " &
        quoteShell(pngPath) & " --out " & quoteShell(resized))
      if code == 0 and fileExists(resized):
        return readFile(resized)
  raw

proc compileWindowsRc*(rcPath, resPath: string, preferZig = false): bool =
  ## Compile a Win32 `.rc` script into a linkable `.res`/COFF resource file.
  ## Prefers `zig rc` for `zig cc` cross-compilation and falls back between
  ## `windres`, `zig rc`, and `llvm-rc`.
  let zig = findExe("zig")
  let windres = findExe("windres")
  let llvmRc = findExe("llvm-rc")
  if preferZig and zig.len > 0:
    discard runChecked(quoteShell(zig) & " rc -- " & quoteShell(rcPath) & " " &
      quoteShell(resPath))
    return true
  if windres.len > 0:
    discard runChecked(quoteShell(windres) & " -O coff -i " & quoteShell(rcPath) &
      " -o " & quoteShell(resPath))
    return true
  if zig.len > 0:
    discard runChecked(quoteShell(zig) & " rc -- " & quoteShell(rcPath) & " " &
      quoteShell(resPath))
    return true
  if llvmRc.len > 0:
    discard runChecked(quoteShell(llvmRc) & " /fo " & quoteShell(resPath) & " " &
      quoteShell(rcPath))
    return true
  false

proc buildWindowsResources*(cfg: Config, preferZig = false): string =
  let workDir = cfg.projectDir / ".nimi"
  createDir(workDir)
  let manifestPath = workDir / "app.manifest"
  writeFile(manifestPath, windowsManifest(cfg.name, cfg.identifier, cfg.version))
  var iconPath = ""
  let iconSource =
    if isAbsolute(cfg.windowsIcon): cfg.windowsIcon
    else: cfg.projectDir / cfg.windowsIcon
  if fileExists(iconSource):
    let lower = iconSource.toLowerAscii
    if lower.endsWith(".ico"):
      iconPath = iconSource
    elif lower.endsWith(".png"):
      try:
        let icoPath = workDir / "app.ico"
        writeFile(icoPath, pngToIco(preparePngForIco(workDir, iconSource)))
        iconPath = icoPath
      except CatchableError as e:
        echo "icon: " & e.msg & "; building without an icon"
    else:
      echo "icon: unsupported format, skipping: " & iconSource
  let rcPath = workDir / "app.rc"
  var rc = ""
  if iconPath.len > 0:
    rc.add "1 ICON " & quoteRc(iconPath) & "\n"
  rc.add "1 24 " & quoteRc(manifestPath) & "\n"
  writeFile(rcPath, rc)
  let resPath = workDir / "app.res"
  if not compileWindowsRc(rcPath, resPath, preferZig = preferZig):
    echo "resources: windres/zig rc/llvm-rc not found; building without icon/manifest"
    return ""
  result = " --passL:" & quoteShell(resPath)

proc signWindowsFile*(path: string) =
  let thumbprint = getEnv("NIMI_WINDOWS_SIGNING_THUMBPRINT")
  if thumbprint.len == 0: return
  if thumbprint.len != 40 or not thumbprint.allCharsInSet(HexDigits):
    raise fail("NIMI_WINDOWS_SIGNING_THUMBPRINT must be a 40-character certificate thumbprint")
  let tool = findExe("signtool")
  if tool.len == 0:
    raise fail("NIMI_WINDOWS_SIGNING_THUMBPRINT is set but signtool is unavailable")
  let timestamp = getEnv("NIMI_WINDOWS_TIMESTAMP_URL")
  let tsArgs = if timestamp.len > 0: " /tr " & quoteShell(timestamp) & " /td SHA256" else: ""
  discard runChecked(quoteShell(tool) & " sign /fd SHA256 /sha1 " & thumbprint &
    tsArgs & " " & quoteShell(path))

proc assembleWindowsExtras*(cfg: Config, outRoot: string,
                            portable: bool, installer: bool, arch = "amd64") =
  if portable:
    writeFile(outRoot / (cfg.slug & ".portable"), "")
    echo "Enabled portable marker: " & (outRoot / (cfg.slug & ".portable"))
  if installer:
    let issPath = outRoot / (cfg.slug & ".iss")
    writeFile(issPath, innoSetupScript(cfg.name, cfg.slug, cfg.identifier,
      cfg.version, cfg.fileTypes, cfg.requiresWebView2, arch))
    echo "Generated Inno Setup script: " & issPath
    var iscc = findExe("ISCC")
    when defined(windows):
      if iscc.len == 0:
        for directory in [getEnv("ProgramFiles(x86)"), getEnv("ProgramFiles")]:
          for version in ["7", "6"]:
            let candidate = directory / ("Inno Setup " & version) / "ISCC.exe"
            if iscc.len == 0 and fileExists(candidate): iscc = candidate
      if iscc.len == 0:
        raise fail("Inno Setup 6.3 or later is required to compile the Windows installer")
    if iscc.len > 0:
      discard runChecked(quoteShell(iscc) & " " & quoteShell(issPath), workingDir = outRoot)
      signWindowsFile(outRoot / "installer" / (cfg.slug & "-setup-" & cfg.version & ".exe"))
