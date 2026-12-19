# Run after flutter build windows --release. Only package the built runtime.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$root = Split-Path -Parent $PSScriptRoot
$release = Join-Path $root 'build\windows\x64\runner\Release'
$dist = Join-Path $root 'build\dist'
$studio = Get-Item -LiteralPath (Join-Path $release 'FrameWeaveStudio.exe')
$version = $studio.VersionInfo.ProductVersion
if ($version -notmatch '^[0-9][0-9A-Za-z.+-]*$') { throw 'Invalid Studio version' }

$mcp = Join-Path $root 'build\FrameWeaveMcp.exe'
Push-Location $root
try {
    dart compile exe bin/frameweave_studio_mcp.dart -o $mcp
    if ($LASTEXITCODE -ne 0) { throw 'MCP compilation failed' }
    $reply = '{"jsonrpc":"2.0","id":1,"method":"tools/list"}' | & $mcp "--root=$dist"
    if ($LASTEXITCODE -ne 0 -or !((ConvertFrom-Json $reply).result.tools.name -contains 'frameweave_list_lessons')) {
        throw 'MCP tools/list smoke test failed'
    }
} finally {
    Pop-Location
}

# Flutter's runtime data is unrelated to the course workspace under the repo root.
$files = @($studio, (Get-Item -LiteralPath $mcp))
$files += Get-ChildItem -LiteralPath $release -Filter '*.dll' -File
$files += Get-Item -LiteralPath (Join-Path $release 'data\app.so'), (Join-Path $release 'data\icudtl.dat')
$files += Get-ChildItem -LiteralPath (Join-Path $release 'data\flutter_assets') -File -Recurse -Force
[IO.Directory]::CreateDirectory($dist) | Out-Null
$name = "FrameWeave-$version-windows-x64.zip"
$zip = Join-Path $dist $name
$temp = Join-Path $dist ([IO.Path]::GetRandomFileName())
try {
    $archive = [IO.Compression.ZipFile]::Open($temp, 'Create')
    try {
        foreach ($file in $files) {
            $entry = if ($file.FullName -eq $mcp) { $file.Name } else {
                $file.FullName.Substring($release.Length + 1).Replace('\', '/')
            }
            [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $file.FullName, $entry) | Out-Null
        }
    } finally {
        $archive.Dispose()
    }

    $archive = [IO.Compression.ZipFile]::OpenRead($temp)
    try {
        foreach ($path in @(
            'FrameWeaveStudio.exe', 'FrameWeaveMcp.exe', 'flutter_windows.dll',
            'libmpv-2.dll', 'libEGL.dll', 'libGLESv2.dll', 'media_kit_video_plugin.dll',
            'media_kit_libs_windows_video_plugin.dll', 'volume_controller_plugin.dll',
            'data/app.so', 'data/icudtl.dat', 'data/flutter_assets/AssetManifest.bin'
        )) {
            if ($archive.GetEntry($path).Length -le 0) { throw "Missing or empty ZIP entry: $path" }
        }
    } finally {
        $archive.Dispose()
    }
    $hash = (Get-FileHash -LiteralPath $temp -Algorithm SHA256).Hash.ToLowerInvariant()
    Move-Item -LiteralPath $temp -Destination $zip -Force
    Set-Content -LiteralPath "$zip.sha256" -Value "$hash  $name" -Encoding ASCII
    Write-Host "$hash  $zip"
} finally {
    if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp }
}
