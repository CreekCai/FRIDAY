param(
  [string]$Tools=$env:FRIDAY_TOOLS,
  [string]$Python='python',
  [switch]$Test
)
$ErrorActionPreference='Stop'
if (-not $Tools) { throw 'Specify -Tools or set FRIDAY_TOOLS to the command-line-tools directory' }
Push-Location -LiteralPath (Split-Path -Parent $PSScriptRoot)
$previousSDK=$env:DEVECO_SDK_HOME
$previousPath=$env:Path
try {
  $env:DEVECO_SDK_HOME=Join-Path $Tools 'sdk'
  $env:Path=(Join-Path $Tools 'bin')+';'+$env:Path
  & ohpm.bat install
  if ($LASTEXITCODE) { throw 'ohpm install failed' }
  & hvigorw.bat --mode module -p product=default -p module=entry@default -p buildMode=release assembleHap --no-daemon
  if ($LASTEXITCODE) { throw 'release build failed' }
  & $Python tools/verify_release.py
  if ($LASTEXITCODE) { throw 'release verification failed' }
  if ($Test) {
    $cases=Get-ChildItem -LiteralPath tests -Filter '*.cjs' -File | Sort-Object Name
    foreach ($case in $cases) {
      Write-Output ('RUN '+$case.Name)
      & node $case.FullName
      if ($LASTEXITCODE) { throw $case.Name }
    }
    & "$Tools/sdk/default/openharmony/native/llvm/bin/clang++.exe" -std=c++17 -fsyntax-only tests/paste-sequence.cpp
    if ($LASTEXITCODE) { throw 'paste-sequence.cpp' }
    Write-Output 'PASS paste-sequence.cpp (static_assert)'
    Write-Output ('PASS ALL '+($cases.Count+1))
  }
} finally {
  Pop-Location
  $env:DEVECO_SDK_HOME=$previousSDK
  $env:Path=$previousPath
}
