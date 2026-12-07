[CmdletBinding()]
param(
    [string]$AdvertiseAddress,
    [ValidatePattern('^[^\s]+:[^\s/:]+$')]
    [string]$ApiImage = '127.0.0.1:5000/taskboard-api:1.0.0'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

function Invoke-Docker {
    & docker @args
    if ($LASTEXITCODE -ne 0) { throw "Docker parancs sikertelen (exit: $LASTEXITCODE)." }
}

$engine = Invoke-Docker info --format '{{.OSType}} {{.Swarm.LocalNodeState}} {{.Swarm.ControlAvailable}}'
if ($engine -eq 'linux inactive false') {
    $initArgs = @('swarm', 'init')
    if ($AdvertiseAddress) {
        $initArgs += @('--advertise-addr', $AdvertiseAddress)
    }
    # Do not log the worker join token printed by swarm init.
    Invoke-Docker @initArgs | Out-Null
} elseif ($engine -ne 'linux active true') {
    throw 'Linux Docker motor és Swarm manager node szükséges.'
}

$node = Invoke-Docker info --format '{{.Swarm.NodeID}}'
Invoke-Docker node update --label-add 'taskboard_db=true' $node
Invoke-Docker node ls

if ($ApiImage -eq '127.0.0.1:5000/taskboard-api:1.0.0') {
    if (@(Invoke-Docker node ls -q).Count -ne 1) {
        throw 'Több node esetén adj meg közös registryt az -ApiImage kapcsolóval.'
    }
    $registry = 'taskboard-registry'
    $nameFilter = "name=^/${registry}$"
    if (-not (Invoke-Docker ps -a --filter $nameFilter --format '{{.Names}}')) {
        Invoke-Docker run -d --restart unless-stopped --name $registry -p 127.0.0.1:5000:5000 -v taskboard_registry:/var/lib/registry registry:2.8.3
    } elseif (-not (Invoke-Docker ps -q --filter $nameFilter)) {
        Invoke-Docker start $registry
    }
}

if (-not (Invoke-Docker secret ls --filter name=taskboard_db_password --format '{{.Name}}' |
    Where-Object { $_ -eq 'taskboard_db_password' })) {
    $random = [Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $bytes = New-Object byte[] 32
        $random.GetBytes($bytes)
        $password = [BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant()
        $password | docker secret create taskboard_db_password -
        if ($LASTEXITCODE -ne 0) { throw 'Nem sikerült létrehozni a Docker secretet.' }
    } finally {
        $random.Dispose()
        Remove-Variable password -ErrorAction SilentlyContinue
    }
}

Invoke-Docker build --tag $ApiImage (Join-Path $root 'backend')
Invoke-Docker push $ApiImage
$previousImage = $env:TASKBOARD_API_IMAGE
try {
    $env:TASKBOARD_API_IMAGE = $ApiImage
    Invoke-Docker stack deploy --with-registry-auth -c (Join-Path $root 'stack.yml') sorban
} finally {
    $env:TASKBOARD_API_IMAGE = $previousImage
}
Invoke-Docker stack services sorban
