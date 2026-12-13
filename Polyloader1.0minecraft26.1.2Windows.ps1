[CmdletBinding()]
param(
    [Parameter()]
    [ValidatePattern('^[0-9A-Za-z._-]+$')]
    [string]$MinecraftVersion = '26.1.2',

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$MinecraftDirectory = (Join-Path $env:APPDATA '.minecraft')
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $MinecraftDirectory -PathType Container)) {
    throw "Minecraft directory not found: $MinecraftDirectory"
}

[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$manifestUrl = 'https://launchermeta.mojang.com/mc/game/version_manifest_v2.json'
$manifest = Invoke-RestMethod -Uri $manifestUrl -TimeoutSec 60
$publishedVersion = $manifest.versions | Where-Object {
    $_.id -ceq $MinecraftVersion -and $_.type -eq 'release'
} | Select-Object -First 1

if ($null -eq $publishedVersion) {
    throw "Minecraft release '$MinecraftVersion' was not found in Mojang's version manifest."
}

if ($MinecraftVersion -ne '26.3') {
    Write-Warning 'Polyloader 1.0 has only been verified with Minecraft 26.3. Other versions may not launch.'
}

$libraries = @(
    [ordered]@{
        name = 'dev.polyloader:api:0.1.0'
        path = 'dev/polyloader/api/0.1.0/api-0.1.0.jar'
        sha1 = 'af3539d5578a3a4d4094e1fb8db162c97c2c90cf'
        size = 8981
    },
    [ordered]@{
        name = 'org.ow2.asm:asm:9.8'
        path = 'org/ow2/asm/asm/9.8/asm-9.8.jar'
        sha1 = 'dc19ecb3f7889b7860697215cae99c0f9b6f6b4b'
        size = 126113
    },
    [ordered]@{
        name = 'dev.polyloader:bootstrap:0.1.0'
        path = 'dev/polyloader/bootstrap/0.1.0/bootstrap-0.1.0.jar'
        sha1 = 'ce5ac7ebd4f6e68ccdf1e1ee4a8eed4642fc5ca3'
        size = 56071
    },
    [ordered]@{
        name = 'dev.polyloader:core:0.1.0'
        path = 'dev/polyloader/core/0.1.0/core-0.1.0.jar'
        sha1 = '371e4b71e365d1dbc30bf6232f3bca743178909e'
        size = 22149
    },
    [ordered]@{
        name = 'com.google.errorprone:error_prone_annotations:2.48.0'
        path = 'com/google/errorprone/error_prone_annotations/2.48.0/error_prone_annotations-2.48.0.jar'
        sha1 = 'bbe30942a31d1778c74cb272321267eca82dc708'
        size = 20255
    },
    [ordered]@{
        name = 'com.google.code.gson:gson:2.14.0'
        path = 'com/google/code/gson/gson/2.14.0/gson-2.14.0.jar'
        sha1 = 'efc0e34ede4e3204eaefb84a00e55e8c86634382'
        size = 313604
    },
    [ordered]@{
        name = 'dev.polyloader:optimizer:0.1.0'
        path = 'dev/polyloader/optimizer/0.1.0/optimizer-0.1.0.jar'
        sha1 = '2f5efa48bb34e49ed94c6b29a763ccfb24932651'
        size = 12142
    }
)

$libraryRoot = Join-Path $MinecraftDirectory 'libraries'
foreach ($library in $libraries) {
    $artifactUrl = "https://libraries.minecraft.net/$($library.path)"
    $relativePath = $library.path.Replace('/', [IO.Path]::DirectorySeparatorChar)
    $destination = Join-Path $libraryRoot $relativePath

    if ((Test-Path -LiteralPath $destination -PathType Leaf) -and
        (Get-Item -LiteralPath $destination).Length -eq $library.size -and
        (Get-FileHash -LiteralPath $destination -Algorithm SHA1).Hash.ToLowerInvariant() -eq $library.sha1) {
        continue
    }

    $destinationDirectory = Split-Path -Parent $destination
    New-Item -ItemType Directory -Path $destinationDirectory -Force | Out-Null
    $temporaryFile = "$destination.download-$([Guid]::NewGuid().ToString('N'))"

    try {
        Invoke-WebRequest -Uri $artifactUrl -OutFile $temporaryFile -TimeoutSec 60 -UseBasicParsing

        if ((Get-Item -LiteralPath $temporaryFile).Length -ne $library.size) {
            throw "Downloaded artifact has an unexpected size: $artifactUrl"
        }

        if ((Get-FileHash -LiteralPath $temporaryFile -Algorithm SHA1).Hash.ToLowerInvariant() -ne $library.sha1) {
            throw "Downloaded artifact failed SHA-1 verification: $artifactUrl"
        }

        Move-Item -LiteralPath $temporaryFile -Destination $destination -Force
    }
    finally {
        if (Test-Path -LiteralPath $temporaryFile -PathType Leaf) {
            Remove-Item -LiteralPath $temporaryFile -Force
        }
    }
}

$profileId = "polyloader-$MinecraftVersion"
$versionDirectory = Join-Path (Join-Path $MinecraftDirectory 'versions') $profileId
New-Item -ItemType Directory -Path $versionDirectory -Force | Out-Null
$profilePath = Join-Path $versionDirectory "$profileId.json"

if (Test-Path -LiteralPath $profilePath -PathType Leaf) {
    $existingProfile = Get-Content -LiteralPath $profilePath -Raw | ConvertFrom-Json
    if ($existingProfile.id -ne $profileId -or
        $existingProfile.mainClass -ne 'dev.polyloader.bootstrap.PolyloaderLauncher') {
        throw "Refusing to overwrite an unrelated profile file: $profilePath"
    }
}

$profileLibraries = foreach ($library in $libraries) {
    [ordered]@{
        name = $library.name
        downloads = [ordered]@{
            artifact = [ordered]@{
                path = $library.path
                sha1 = $library.sha1
                size = $library.size
                url = "https://libraries.minecraft.net/$($library.path)"
            }
        }
    }
}

$profile = [ordered]@{
    id = $profileId
    inheritsFrom = $MinecraftVersion
    type = 'release'
    mainClass = 'dev.polyloader.bootstrap.PolyloaderLauncher'
    libraries = @($profileLibraries)
}

$temporaryProfile = "$profilePath.tmp"
$profileJson = ConvertTo-Json -InputObject $profile -Depth 10
[IO.File]::WriteAllText($temporaryProfile, $profileJson, [Text.UTF8Encoding]::new($false))
Move-Item -LiteralPath $temporaryProfile -Destination $profilePath -Force

Write-Host "Installed Polyloader 1.0 for Minecraft $MinecraftVersion."
Write-Host 'Open Minecraft Launcher, select Installations, and launch the Polyloader profile.'
