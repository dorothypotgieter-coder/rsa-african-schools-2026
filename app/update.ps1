# Gathers results from chess-results.com and builds "RSA Standings.html".
# -Web builds site/index.html without player names, and fails unless every age group was read.
param([switch]$NoOpen, [switch]$Web)
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$root = Split-Path $PSScriptRoot -Parent
$cache = Join-Path $PSScriptRoot 'data.json'
$template = Join-Path $PSScriptRoot 'template.html'
$outFile = Join-Path $root 'RSA Standings.html'
if ($Web) { $NoOpen = $true; $cache = Join-Path $root 'no-cache'; New-Item -ItemType Directory -Force (Join-Path $root 'site') | Out-Null; $outFile = Join-Path $root 'site/index.html' }
$utf8 = New-Object Text.UTF8Encoding($false)
$groups = @(
  @('U7 Open',1558270),@('U7 Girls',1558269),@('U9 Open',1558272),@('U9 Girls',1558271),
  @('U11 Open',1558275),@('U11 Girls',1558273),@('U13 Open',1558277),@('U13 Girls',1558298),
  @('U15 Open',1558281),@('U15 Girls',1558280),@('U17 Open',1558283),@('U17 Girls',1558282),
  @('Blitz Open',1565731),@('Blitz Girls',1565717))

function Get-Page($id, $query) {
  $url = "https://s3.chess-results.com/tnr$id.aspx?lan=1&$query&flag=30&zeilen=99999"
  for ($try = 1; ; $try++) {
    try {
      $wc = New-Object Net.WebClient; $wc.Encoding = [Text.Encoding]::UTF8
      return $wc.DownloadString($url)
    } catch { if ($try -ge 3) { throw }; Start-Sleep 2 }
  }
}
function Get-Text($h) { ([Net.WebUtility]::HtmlDecode(($h -replace '<[^>]+>',''))).Replace([string][char]160,' ').Trim() }
# Rows of the results table, each a list of cell texts
function Get-Rows($html) {
  $out = New-Object Collections.ArrayList
  foreach ($t in [regex]::Matches($html, '(?is)<table[^>]*class="?CRs1[^>]*>(.*?)</table>')) {
    foreach ($tr in [regex]::Matches($t.Groups[1].Value, '(?is)<tr[^>]*>(.*?)</tr>')) {
      $cells = New-Object Collections.ArrayList
      foreach ($c in [regex]::Matches($tr.Groups[1].Value, '(?is)<t[dh][^>]*>(.*?)</t[dh]>')) {
        [void]$cells.Add((Get-Text $c.Groups[1].Value))
      }
      [void]$out.Add($cells)
    }
  }
  ,$out
}
function Read-Group($name, $id, $prev) {
  # Rounds are read one by one until the site has no more: links are hidden for events it considers old.
  $total = 9; $upd = ''; $games = New-Object Collections.ArrayList; $last = 0
  for ($r = 1; $r -le $total; $r++) {
    $html = Get-Page $id "art=2&rd=$r"
    $m = [regex]::Match($html, 'Rd\.\d+/(\d+)'); if ($m.Success) { $total = [int]$m.Groups[1].Value }
    if ($r -eq 1) { $upd = [regex]::Match($html, 'Last update ([\d.]+ [\d:]+)').Groups[1].Value }
    $rows = Get-Rows $html
    if ($rows.Count -lt 2) { break }
    $h = @($rows[0] | ForEach-Object { $_ })
    $w = [array]::IndexOf($h,'White'); $b = [array]::IndexOf($h,'Black'); $res = [array]::IndexOf($h,'Result')
    $f1 = [array]::IndexOf($h,'FED'); $f2 = [array]::LastIndexOf($h,'FED')
    $n1 = [array]::IndexOf($h,'No.'); $n2 = [array]::LastIndexOf($h,'No.'); $byNo = $f1 -lt 0  # blitz pages give player numbers, not countries
    if ($w -lt 0 -or $b -lt 0 -or $res -lt 0 -or (-not $byNo -and $f2 -le $res) -or ($byNo -and ($n1 -lt 0 -or $n2 -le $res))) { throw "round $r has an unexpected layout" }
    $paired = $false; for ($i = 1; $i -lt $rows.Count; $i++) { if ($rows[$i].Count -gt $b -and $rows[$i][$b] -notmatch '^(bye|not paired)$') { $paired = $true } }
    if (-not $paired) { break }  # round not drawn yet, only placeholders
    for ($i = 1; $i -lt $rows.Count; $i++) { $c = $rows[$i];
      if ($c.Count -ne $h.Count) { throw "round $r has an unexpected row: $($c -join '|')" }
      [void]$games.Add([ordered]@{ r=$r; wn=$c[$w]; wf=$(if ($byNo) { '#' + $c[$n1] } else { $c[$f1] }); res=$c[$res]; bn=$c[$b]; bf=$(if (-not $byNo) { $c[$f2] } elseif ($c[$n2]) { '#' + $c[$n2] } else { '' }) })
    }
    $last = $r
  }
  if ($last -eq 0) { throw 'no results found' }
  if ($prev -and $prev.games) { $was = ($prev.games | Measure-Object -Property r -Maximum).Maximum; if ($last -lt $was) { throw "only $last rounds found, had $was" } }
  # Official ranking after the latest ranked round
  $ranking = New-Object Collections.ArrayList; $rr = 0
  $html = Get-Page $id 'art=1'
  $m = [regex]::Match(($html -replace '<[^>]+>',' '), '(?:Rank after Round|Final Ranking after)\s+(\d+)')
  $rows = Get-Rows $html
  if ($m.Success -and $rows.Count -gt 1) {
    $h = @($rows[0] | ForEach-Object { $_ })
    $n = [array]::IndexOf($h,'Name'); $f = [array]::IndexOf($h,'FED'); $p = [array]::IndexOf($h,'Pts.'); $s = [array]::IndexOf($h,'SNo')
    if ($n -ge 0 -and $f -ge 0 -and $p -ge 0) {
      $rr = [int]$m.Groups[1].Value
      for ($i = 1; $i -lt $rows.Count; $i++) { $c = $rows[$i]; if ($c.Count -eq $h.Count) { [void]$ranking.Add([ordered]@{ rk=$c[0]; n=$c[$n]; f=$c[$f]; p=$c[$p] }) } }
    }
  }
  if ($games | Where-Object { $_.wf -like '#*' }) {
    $fedOf = @{}; foreach ($c in ($rows | Select-Object -Skip 1)) { $fedOf['#' + $c[$s]] = $c[$f] }
    foreach ($m in $games) { foreach ($k in 'wf','bf') { if ($m[$k]) { if (-not $fedOf[$m[$k]]) { throw "no country for player $($m[$k])" }; $m[$k] = $fedOf[$m[$k]] } } }
  }
  [ordered]@{ name=$name; id=$id; total=$total; updated=$upd; fetched=(Get-Date -Format 'yyyy-MM-dd HH:mm'); stale=$false; rankRound=$rr; games=$games; ranking=$ranking }
}

$old = $null
if (Test-Path $cache) { try { $old = [IO.File]::ReadAllText($cache, $utf8) | ConvertFrom-Json } catch {} }
$result = New-Object Collections.ArrayList; $ok = 0
foreach ($g in $groups) {
  Write-Host ("{0,-10} " -f $g[0]) -NoNewline
  $prev = if ($old) { $old.groups | Where-Object { $_.id -eq $g[1] } } else { $null }
  try {
    $x = Read-Group $g[0] $g[1] $prev; [void]$result.Add($x); $ok++
    Write-Host "$($x.games.Count) results"
  } catch {
    if ($prev) { $prev.stale = $true; [void]$result.Add($prev); Write-Host "could not update, keeping earlier results ($($_.Exception.Message))" -ForegroundColor Yellow }
    else { Write-Host "FAILED: $($_.Exception.Message)" -ForegroundColor Red
      [void]$result.Add([ordered]@{ name=$g[0]; id=$g[1]; total=9; updated=''; fetched=''; stale=$true; rankRound=0; games=@(); ranking=@() }) }
  }
}
if ($Web) {
  if ($ok -lt $groups.Count) { Write-Host 'Not every group could be read, so the published page stays as it is.'; exit 1 }
  foreach ($x in $result) {
    $ids = @{}
    $alias = { param($n, $f) $k = "$n|$f"; if (-not $ids.ContainsKey($k)) { $ids[$k] = "Player $($ids.Count + 1)" }; $ids[$k] }
    foreach ($m in $x.games) { $m.wn = & $alias $m.wn $m.wf; if ($m.bn -notmatch '^(bye|not paired)$') { $m.bn = & $alias $m.bn $m.bf } }
    foreach ($p in $x.ranking) { $p.n = & $alias $p.n $p.f }
  }
}
$made = [DateTime]::UtcNow.AddHours(2).ToString('yyyy-MM-dd HH:mm')
if ($ok -eq 0 -and $old) { $made = $old.made }
$json = [ordered]@{ made=$made; web=[bool]$Web; groups=$result } | ConvertTo-Json -Depth 8 -Compress
$json = $json.Replace('<', '\u003c')
if ($ok -gt 0 -and -not $Web) { [IO.File]::WriteAllText($cache, $json, $utf8) }
if (Test-Path $template) {
  $page = [IO.File]::ReadAllText($template, $utf8).Replace('/*DATA*/null', $json)
  [IO.File]::WriteAllText($outFile, $page, $utf8)
  Write-Host "`n$ok of $($groups.Count) groups updated."
  if (-not $NoOpen) { Start-Process $outFile }
}
