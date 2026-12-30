# Only on a disposable hosted Windows runner. Use the existing logon token.
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_OS -ne 'Windows') { throw 'Hosted Windows only' }
$who = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$work = New-Item -ItemType Directory -Path (Join-Path $env:RUNNER_TEMP ([guid]::NewGuid().ToString()))
$state = Join-Path $work 'location.json'
$exe = 'target/release/sd300.exe'
$drive = (90..71 | ForEach-Object { [char]$_ } | Where-Object { !(Test-Path "${_}:\") } | Select-Object -First 1)
if (!$drive) { throw 'No free test drive' }
foreach ($part in 'first','second') {
    $folder = New-Item -ItemType Directory -Path (Join-Path $work $part)
    $share = "sd300-$part-$(Get-Random)"
    New-SmbShare -Name $share -Path $folder.FullName -ReadAccess $who | Out-Null
    try {
        net.exe use "${drive}:" "\\localhost\$share" /persistent:no
        if ($LASTEXITCODE) { throw 'Could not connect the fixture' }
        try {
            if ($part -eq 'second') {
                python scripts/qualify-space-worker.py $exe detached $state
                if ($LASTEXITCODE) { throw 'Changed drive check failed' }
            }
            python scripts/qualify-space-worker.py $exe connected $folder.FullName "${drive}:\" $state
            if ($LASTEXITCODE) { throw 'Share scan failed' }
        } finally {
            net.exe use "${drive}:" /delete /y
            if ($LASTEXITCODE) { throw 'Disconnect failed' }
        }
        python scripts/qualify-space-worker.py $exe detached $state
        if ($LASTEXITCODE) { throw 'Detached share check failed' }
    } finally {
        Remove-SmbShare -Name $share -Force
    }
}
Remove-Item -Recurse -Force -LiteralPath $work.FullName
