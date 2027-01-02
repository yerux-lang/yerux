# On Windows: install the Windows archive of DIST as README.md says (checksum, extract, PATH) and use what was
# installed. Leaves it in DESTINATION and, in a GitHub job, names it in YERUX_WINDOWS_BUNDLE.
param(
    [Parameter(Mandatory = $true)][string]$Dist,
    [string]$Destination = (Join-Path ([IO.Path]::GetTempPath()) "yerux release caf$([char]0xE9) $PID")
)
$ErrorActionPreference = 'Stop'

$dist = (Resolve-Path $Dist).Path
$version = (Get-Content (Join-Path $dist 'VERSION') -Raw).Trim()
$name = "yerux-self-$version-windows-x86_64"
$zip = Join-Path $dist "$name.zip"
if ((Get-FileHash $zip).Hash -ne (-split (Get-Content "$zip.sha256"))[0]) { throw 'checksum mismatch' }
Expand-Archive $zip -DestinationPath $Destination
$install = Join-Path $Destination $name

function Invoke-Yerux {
    $output = & yerux @args | Out-String
    if ($LASTEXITCODE -ne 0) { throw "yerux $args failed with $LASTEXITCODE`n$output" }
    return $output.Trim()
}

$oldPath = $env:PATH
$work = Join-Path $Destination 'work'
New-Item -ItemType Directory $work | Out-Null
try {
    # nothing but the archive and Windows itself
    $env:PATH = "$install;$env:SystemRoot\System32"
    $found = (Get-Command yerux).Source
    if ((Split-Path $found) -ne (Get-Item $install).FullName) { throw "PATH finds another yerux: $found" }
    if ((Invoke-Yerux --version) -ne "yerux $version") { throw 'wrong version' }
    if (-not (Test-Path (Join-Path $install 'wasm\yerux.mjs'))) { throw 'the loader of WebAssembly modules is missing' }
    if (-not (Invoke-Yerux doctor).Contains('native:      ok')) { throw 'doctor: native is not ok' }
    Push-Location $work
    try {
        Invoke-Yerux new hello | Out-Null
        Set-Location hello
        $said = Invoke-Yerux run
        if ($said -ne 'Hello from Yerux!') { throw "unexpected output: $said" }
    } finally {
        Pop-Location
    }
} finally {
    $env:PATH = $oldPath
}
Remove-Item -Recurse -Force $work
if ($env:GITHUB_ENV) { "YERUX_WINDOWS_BUNDLE=$install" | Out-File -Append -Encoding utf8 $env:GITHUB_ENV }
Write-Output "Windows release install: checksum, extraction, PATH, doctor, new and run ok ($install)"
