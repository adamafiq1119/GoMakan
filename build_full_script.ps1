# Builds ONE runnable script (grab_full_script.sql) from the numbered files
# in sql\ (01_..., 02_..., 05_member1_..., ...), in name order.
# Run it again after anyone changes or adds a file in sql\.
$root  = Split-Path -Parent $MyInvocation.MyCommand.Path
$out   = Join-Path $root 'grab_full_script.sql'
$files = Get-ChildItem (Join-Path $root 'sql') -File |
         Where-Object { $_.Name -match '^\d\d_.*\.sql$' } |
         Sort-Object Name

$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('-- =====================================================================')
[void]$sb.AppendLine('-- GENERATED FILE - do not edit by hand.')
[void]$sb.AppendLine("-- Built from sql\*.sql by build_full_script.ps1 on $(Get-Date -Format 'yyyy-MM-dd HH:mm')")
[void]$sb.AppendLine('-- =====================================================================')
foreach ($f in $files) {
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine("-- >>>>>>>>>>>>>>>>>>>> $($f.Name) <<<<<<<<<<<<<<<<<<<<")
    [void]$sb.AppendLine((Get-Content $f.FullName -Raw -Encoding UTF8))
}
[IO.File]::WriteAllText($out, $sb.ToString(), (New-Object System.Text.UTF8Encoding $false))
Write-Output "Built $out from $($files.Count) files: $($files.Name -join ', ')"
