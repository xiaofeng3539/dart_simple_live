param([string]$JavaHome = $env:JAVA_HOME)
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
if (!$JavaHome) { throw 'Set JAVA_HOME or pass -JavaHome' }
$src='app/src/main/java/com/simplelive/interpolationlab'
& "$JavaHome/bin/javac" -encoding UTF-8 -d build/tests "$src/InferenceStats.java" tests/InferenceStatsTest.java
if ($LASTEXITCODE -ne 0) { throw 'Test compilation failed' }
& "$JavaHome/bin/java" -cp build/tests InferenceStatsTest
if ($LASTEXITCODE -ne 0) { throw 'Tests failed' }
