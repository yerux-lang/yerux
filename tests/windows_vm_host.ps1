# Runs inside the Server 2022 VM. The host prepends $Archive.
# The Windows build of the compiler itself: every e#### must say what its golden says, and the tools must work.
$ErrorActionPreference = 'Stop'
$root = Join-Path $env:TEMP ([Guid]::NewGuid().ToString())
[void](New-Item -ItemType Directory $root)
function Run($exe, $arguments, $dir) {
    $p = New-Object Diagnostics.Process
    $stdout = New-Object IO.MemoryStream
    $stderr = New-Object IO.MemoryStream
    $p.StartInfo.FileName = $exe
    $p.StartInfo.WorkingDirectory = $dir
    $p.StartInfo.Arguments = $arguments
    $p.StartInfo.UseShellExecute = $false
    $p.StartInfo.CreateNoWindow = $true
    $p.StartInfo.RedirectStandardOutput = $true
    $p.StartInfo.RedirectStandardError = $true
    [void]$p.Start()
    $readOut = $p.StandardOutput.BaseStream.CopyToAsync($stdout)
    $readErr = $p.StandardError.BaseStream.CopyToAsync($stderr)
    if (!$p.WaitForExit(120000)) { $p.Kill(); $p.WaitForExit() }
    [void]$readOut.GetAwaiter().GetResult()
    [void]$readErr.GetAwaiter().GetResult()
    $text = New-Object Text.UTF8Encoding($false)
    $out = $text.GetString($stdout.ToArray())
    $err = $text.GetString($stderr.ToArray())
    $result = @{ code = $p.ExitCode; out = $out; err = $err }
    $p.Dispose()
    return $result
}
try {
    $zip = Join-Path $root 'host.zip'
    (New-Object Net.WebClient).DownloadFile($Archive, $zip)
    $dir = Join-Path $root 'w'
    Expand-Archive -LiteralPath $zip -DestinationPath $dir
    $y = Join-Path $dir 'bundle\yerux.exe'
    $env:YERUX_LOCS = '1'
    $total = 0; $same = 0
    foreach ($source in Get-ChildItem (Join-Path $dir 'tests') -Filter 'e*.yx' | Sort-Object Name) {
        if ($source.BaseName -notmatch '^e[0-9]') { continue }
        $golden = Join-Path $dir ('tests\expected\' + $source.BaseName + '.err')
        if (!(Test-Path $golden)) { continue }
        $total++
        $r = Run $y ('check tests/' + $source.Name) $dir
        $want = [IO.File]::ReadAllText($golden)
        if ($r.code -ne 0 -and $r.err -ceq $want) { $same++; continue }
        $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($r.err))
        "FAIL $($source.BaseName) exit=$($r.code) stderr=$b64"
    }
    "windows_vm_host: diagnostics $same/$total"
    $steps = @(
        @('version', '--version', '.'), @('doctor', 'doctor', '.'), @('new', 'new demo', '.'),
        @('build', 'build', 'demo'), @('run', 'run', 'demo'), @('test', 'test', 'demo'),
        @('fmt', 'fmt --check src', 'demo'), @('lint', 'lint', 'demo'), @('check', 'check', 'demo'),
        @('doc', 'doc src/main.yx', 'demo'))
    foreach ($step in $steps) {
        $r = Run $y $step[1] (Join-Path $dir $step[2])
        "STEP $($step[0]) exit=$($r.code)"
        if ($r.code -ne 0) { $r.out; $r.err }
    }
    "windows_vm_host: complete"
} finally {
    Set-Location $env:TEMP
    Remove-Item -Recurse -Force $root -ErrorAction SilentlyContinue
}
