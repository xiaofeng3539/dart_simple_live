param([string]$Adb = 'adb')
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
& $Adb install -r app/build/outputs/apk/debug/app-debug.apk
if ($LASTEXITCODE -ne 0) { throw 'Install failed' }
# Operates only on our independently installed probe, not the existing live app.
& $Adb shell am force-stop com.simplelive.interpolationlab
& $Adb shell am start -n com.simplelive.interpolationlab/.MainActivity --ez synthetic true
if ($LASTEXITCODE -ne 0) { throw 'Launch failed' }
'Wait for the on-device result. Retrieve UTF-8 JSON with:'
'adb exec-out run-as com.simplelive.interpolationlab cat files/result.json'
