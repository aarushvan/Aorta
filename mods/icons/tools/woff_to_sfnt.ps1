param([string]$In, [string]$Out)
# Converts a WOFF 1.0 font (zlib-compressed tables) to a plain sfnt (.ttf / .otf) file.
# Data conversion only; no external tools.
$ErrorActionPreference = 'Stop'
$b = [IO.File]::ReadAllBytes((Resolve-Path $In))
function BE32($a, $o) { return ([uint32]$a[$o] -shl 24) -bor ([uint32]$a[$o + 1] -shl 16) -bor ([uint32]$a[$o + 2] -shl 8) -bor [uint32]$a[$o + 3] }
function BE16($a, $o) { return ([uint32]$a[$o] -shl 8) -bor [uint32]$a[$o + 1] }
function PutBE32($a, $o, [uint32]$v) { $a[$o] = [byte](($v -shr 24) -band 0xFF); $a[$o + 1] = [byte](($v -shr 16) -band 0xFF); $a[$o + 2] = [byte](($v -shr 8) -band 0xFF); $a[$o + 3] = [byte]($v -band 0xFF) }
function PutBE16($a, $o, [uint32]$v) { $a[$o] = [byte](($v -shr 8) -band 0xFF); $a[$o + 1] = [byte]($v -band 0xFF) }
$sig = [Text.Encoding]::ASCII.GetString($b, 0, 4)
if ($sig -ne 'wOFF') { throw "not a WOFF 1.0 file: $sig" }
$flavor = BE32 $b 4
$length = BE32 $b 8
$numTables = [int](BE16 $b 12)
$totalSfnt = BE32 $b 16
if ($length -ne $b.Length) { Write-Host "warning: header length $length != file $($b.Length)" }
$tables = @()
for ($i = 0; $i -lt $numTables; $i++) {
    $o = 44 + $i * 20
    $tag = [Text.Encoding]::ASCII.GetString($b, $o, 4)
    $off = BE32 $b ($o + 4)
    $comp = BE32 $b ($o + 8)
    $orig = BE32 $b ($o + 12)
    $cks = BE32 $b ($o + 16)
    $raw = New-Object byte[] $comp
    [Array]::Copy($b, [int]$off, $raw, 0, [int]$comp)
    if ($comp -lt $orig) {
        # zlib stream: 2-byte header, raw DEFLATE data, 4-byte Adler-32 trailer
        $ms = [IO.MemoryStream]::new($raw, 2, ([int]$raw.Length - 6))
        $ds = New-Object IO.Compression.DeflateStream($ms, [IO.Compression.CompressionMode]::Decompress)
        $data = New-Object byte[] $orig
        $got = 0
        while ($got -lt $orig) {
            $n = $ds.Read($data, $got, [int]$orig - $got)
            if ($n -le 0) { break }
            $got += $n
        }
        $ds.Dispose(); $ms.Dispose()
        if ($got -ne $orig) { throw "table $tag decompressed to $got of $orig bytes" }
    } else {
        $data = $raw
    }
    $tables += [pscustomobject]@{ Tag = $tag; Orig = [uint32]$orig; Cks = [uint32]$cks; Data = $data }
}
$tables = $tables | Sort-Object Tag
$offset = 12 + 16 * $numTables
foreach ($t in $tables) {
    $t | Add-Member -NotePropertyName Offset -NotePropertyValue ([uint32]$offset)
    $offset += [int]$t.Orig
    $pad = (4 - ($offset % 4)) % 4
    $offset += $pad
}
if ($offset -ne $totalSfnt) { Write-Host "note: computed sfnt size $offset, header totalSfntSize $totalSfnt" }
$outBytes = New-Object byte[] $offset
PutBE32 $outBytes 0 $flavor
PutBE16 $outBytes 4 ([uint32]$numTables)
$maxPow = 1; $sel = 0
while (($maxPow * 2) -le $numTables) { $maxPow *= 2; $sel++ }
PutBE16 $outBytes 6 ([uint32]($maxPow * 16))
PutBE16 $outBytes 8 ([uint32]$sel)
PutBE16 $outBytes 10 ([uint32]($numTables * 16 - $maxPow * 16))
for ($i = 0; $i -lt $numTables; $i++) {
    $t = $tables[$i]
    $ro = 12 + $i * 16
    [Text.Encoding]::ASCII.GetBytes($t.Tag).CopyTo($outBytes, $ro)
    PutBE32 $outBytes ($ro + 4) $t.Cks
    PutBE32 $outBytes ($ro + 8) $t.Offset
    PutBE32 $outBytes ($ro + 12) $t.Orig
    [Array]::Copy($t.Data, 0, $outBytes, [int]$t.Offset, [int]$t.Orig)
}
# Recompute head.checkSumAdjustment so the whole-file checksum is 0xB1B0AFBA.
$head = $tables | Where-Object { $_.Tag -eq 'head' }
if ($head) {
    $ho = [int]$head.Offset
    PutBE32 $outBytes ($ho + 8) ([uint32]0)
    # Head table record's checksum must be the checksum of head with checkSumAdjustment zeroed.
    $hsum = [uint64]0
    $hlen = [int]$head.Orig
    for ($k = 0; $k -lt $hlen; $k += 4) {
        $w = [uint32]0
        for ($j = 0; $j -lt 4; $j++) { $w = ($w -shl 8) -bor [uint32]$outBytes[$ho + $k + $j] }
        $hsum = ($hsum + $w) -band 4294967295
    }
    if ($hsum -ne $head.Cks) { Write-Host "head checksum: woff $($head.Cks.ToString('X8')) recomputed $($hsum.ToString('X8'))" }
    for ($i = 0; $i -lt $numTables; $i++) { if ($tables[$i].Tag -eq 'head') { PutBE32 $outBytes (12 + $i * 16 + 4) ([uint32]$hsum) } }
    $sum = [uint64]0
    for ($k = 0; $k -lt $outBytes.Length; $k += 4) {
        $w = [uint32]0
        for ($j = 0; $j -lt 4; $j++) { if (($k + $j) -lt $outBytes.Length) { $w = ($w -shl 8) -bor [uint32]$outBytes[$k + $j] } }
        $sum = ($sum + $w) -band 4294967295
    }
    $magic = [uint64][Convert]::ToUInt64("B1B0AFBA", 16); $adj = [uint32](($magic + 4294967296 - $sum) -band 4294967295)
    PutBE32 $outBytes ($ho + 8) $adj
    $check = [uint64]0
    for ($k = 0; $k -lt $outBytes.Length; $k += 4) {
        $w = [uint32]0
        for ($j = 0; $j -lt 4; $j++) { if (($k + $j) -lt $outBytes.Length) { $w = ($w -shl 8) -bor [uint32]$outBytes[$k + $j] } }
        $check = ($check + $w) -band 4294967295
    }
    Write-Host ("whole-file checksum 0x{0:X8}" -f $check)
}
[IO.File]::WriteAllBytes((Join-Path (Get-Location) $Out), $outBytes)
$flavorName = if ($flavor -eq 0x00010000) { 'TrueType' } elseif ($flavor -eq 0x4F54544F) { 'CFF/OpenType (OTTO)' } else { ('0x{0:X8}' -f $flavor) }
Write-Host "wrote $Out ($($outBytes.Length) bytes, $numTables tables, $flavorName)"
Write-Host ("tags: " + (($tables | ForEach-Object { $_.Tag }) -join ' '))
