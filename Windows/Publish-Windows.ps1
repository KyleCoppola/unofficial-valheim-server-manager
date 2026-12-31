#requires -Version 7.0
# Build into a fresh directory. Keep the debug file name without the SDK build machine's directory.
$ErrorActionPreference = 'Stop'
if (-not $IsWindows) { throw 'Build this package on Windows.' }
$out = Join-Path $PSScriptRoot 'out'
if (Test-Path -LiteralPath $out) { throw 'Use a fresh source copy with no out directory.' }
dotnet publish (Join-Path $PSScriptRoot 'App') -c Release -r win-x64 --self-contained false -o $out
if ($LASTEXITCODE) { throw 'Publish failed.' }

$exe = Join-Path $out 'UVSM.exe'
$image = [IO.File]::ReadAllBytes($exe)
$pe = [Reflection.PortableExecutable.PEReader]::new([IO.MemoryStream]::new($image, $false))
try {
    $header = $pe.PEHeaders.PEHeader
    if ($header.CertificateTableDirectory.Size -or $header.CheckSum) {
        throw 'Expected the unsigned SDK host with no PE checksum. Review this SDK before packaging.'
    }
    $records = @($pe.ReadDebugDirectory() | Where-Object Type -eq CodeView)
    if ($records.Count -ne 1) { throw 'Unexpected host debug directory.' }
    $record = $records[0]
    $path = $pe.ReadCodeViewDebugDirectoryData($record).Path
    $leaf = [IO.Path]::GetFileName($path)
    # The RSDS signature, GUID and age occupy the first 24 bytes of the record.
    $start = $record.DataPointer + 24
    $length = $record.DataSize - 24
    if ($leaf -cne 'apphost.pdb' -or $length -ne (1 + [Text.Encoding]::UTF8.GetByteCount($path)) -or
        $image[$start + $length - 1] -ne 0 -or
        [Text.Encoding]::UTF8.GetString($image, $start, $length - 1) -cne $path) {
        throw 'Unexpected SDK debug record. Review the host before packaging.'
    }
} finally {
    $pe.Dispose()
}
[Array]::Clear($image, $start, $length)
[Text.Encoding]::UTF8.GetBytes($leaf).CopyTo($image, $start)
[IO.File]::WriteAllBytes($exe, $image)
