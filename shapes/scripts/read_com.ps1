# read_com.ps1 : prints what a COM port sends for a few seconds (instead of PuTTY).
#   powershell -ExecutionPolicy Bypass -File read_com.ps1 -Port COM7 -Seconds 20
param([string]$Port = "COM7", [int]$Seconds = 20, [int]$Baud = 115200)
$sp = New-Object System.IO.Ports.SerialPort $Port, $Baud, 'None', 8, 'One'
$sp.Open()
$end = (Get-Date).AddSeconds($Seconds)
while ((Get-Date) -lt $end) {
    $s = $sp.ReadExisting()
    if ($s) { Write-Host -NoNewline $s }
    Start-Sleep -Milliseconds 100
}
$sp.Close()
