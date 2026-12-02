param(
  [Parameter(Mandatory = $true)][string]$Packages,
  [string]$Arch = 'amd64'
)

$ErrorActionPreference = 'Stop'
$Packages = (Resolve-Path $Packages).Path
$SmokeRoot = Join-Path ([IO.Path]::GetTempPath()) ("nimi-install-" + [Guid]::NewGuid())
$null = New-Item -ItemType Directory -Path $SmokeRoot
$env:NIMI_SMOKE = 'install'
$env:NIMI_SMOKE_OUT = Join-Path $SmokeRoot 'smoke.txt'
$env:WEBVIEW2_USER_DATA_FOLDER = Join-Path $SmokeRoot 'webview2'

function Invoke-Checked([string]$Path, [string]$Arguments, [switch]$CaptureOutput, [int]$TimeoutMs = 240000) {
  $options = @{}
  if ($CaptureOutput) {
    $options.RedirectStandardOutput = Join-Path $SmokeRoot 'app.stdout'
    $options.RedirectStandardError = Join-Path $SmokeRoot 'app.stderr'
  }
  $process = Start-Process -FilePath $Path -ArgumentList $Arguments -WorkingDirectory $SmokeRoot -PassThru @options
  $null = $process.Handle
  if (-not $process.WaitForExit($TimeoutMs)) {
    Stop-Process -Id $process.Id
    if ($CaptureOutput) { Get-Content $options.RedirectStandardOutput, $options.RedirectStandardError | Write-Host }
    throw "Timed out running $Path"
  }
  if ($CaptureOutput) { Get-Content $options.RedirectStandardOutput, $options.RedirectStandardError | Write-Host }
  if ($process.ExitCode -ne 0) { throw "$Path exited with $($process.ExitCode)" }
}

function Test-Launch([string]$Path, [string]$Arguments, [string]$Expected) {
  Remove-Item $env:NIMI_SMOKE_OUT -ErrorAction SilentlyContinue
  Invoke-Checked $Path $Arguments -CaptureOutput -TimeoutMs 60000
  if ((Get-Content $env:NIMI_SMOKE_OUT -Raw).Trim() -ne $Expected) {
    throw "Installed app did not report $Expected"
  }
  Write-Host $Expected
}

function Install-Demo([string]$Name) {
  $destination = Join-Path $SmokeRoot $Name
  $setup = Join-Path $Packages "nimi-$Name-windows-$Arch-setup.exe"
  $signature = Get-AuthenticodeSignature -FilePath $setup
  if ($signature.Status -notin @('Valid', 'NotSigned')) { throw "Invalid signature on $setup" }
  Invoke-Checked $setup ('/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /DIR="{0}"' -f $destination)
  if ($signature.Status -eq 'Valid') {
    $exe = Get-ChildItem $destination -Filter '*.exe' | Where-Object { $_.Name -notlike 'unins*' }
    if ((Get-AuthenticodeSignature -FilePath $exe.FullName).Status -ne 'Valid') {
      throw "Installed executable has an invalid signature"
    }
  }
  return $destination
}

function Uninstall-Demo([string]$Path, [string]$Exe) {
  $uninstaller = Join-Path $Path 'unins000.exe'
  Invoke-Checked $uninstaller '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART'
  for ($i = 0; (Test-Path $uninstaller) -and $i -lt 30; $i++) {
    Start-Sleep -Milliseconds 500
  }
  if (Test-Path (Join-Path $Path $Exe)) { throw "Uninstall left $Exe installed" }
}

try {
  $hello = Install-Demo 'hello'
  try {
    Test-Launch (Join-Path $hello 'hello-nimi.exe') '--smoke' 'first_paint hello_webview'
  } finally {
    Uninstall-Demo $hello 'hello-nimi.exe'
  }

  $document = Install-Demo 'document'
  $association = 'HKCU:\Software\Classes\com.example.nimi-document.nimidoc\shell\open\command'
  $openWith = 'HKCU:\Software\Classes\.nimidoc\OpenWithProgids'
  try {
    $file = Join-Path $SmokeRoot 'Test document.nimidoc'
    Set-Content -Path $file -Value 'Install smoke'
    $command = (Get-Item $association).GetValue('')
    $exe = Join-Path $document 'nimi-document.exe'
    if ($command -ne ('"{0}" --nimi-open-file "%1"' -f $exe)) {
      throw "Incorrect file association command"
    }
    if ('com.example.nimi-document.nimidoc' -notin (Get-Item $openWith).GetValueNames()) {
      throw "Document app was not registered with Open With"
    }
    Test-Launch $exe ('--nimi-open-file "{0}"' -f $file) 'first_paint document_opened Test document.nimidoc'
  } finally {
    Uninstall-Demo $document 'nimi-document.exe'
  }
  if (Test-Path $association) { throw 'Uninstall left the document handler registered' }
} finally {
  Remove-Item $SmokeRoot -Recurse -Force -ErrorAction SilentlyContinue
}
