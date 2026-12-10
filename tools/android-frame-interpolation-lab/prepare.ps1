param([string]$Sdk = $env:ANDROID_HOME, [string]$Gradle = 'gradle', [string]$GitProxy = '')
$ErrorActionPreference = 'Stop'
if (!$Sdk) { $Sdk = $env:ANDROID_SDK_ROOT }
if (!$Sdk -or !(Test-Path "$Sdk/ndk/28.2.13676358")) { throw 'Pass -Sdk with Android SDK + NDK 28.2.13676358 + CMake 3.22.1' }
Set-Location $PSScriptRoot
$gitArgs = @()
if ($GitProxy) { $gitArgs = @('-c', "http.proxy=$GitProxy") }
function Git-Checked([string[]]$Arguments) {
    & git @gitArgs @Arguments
    if ($LASTEXITCODE -ne 0) { throw 'Git dependency retrieval failed' }
}
$sha = 'a7532fc3f9f8f008cd6eecd6f2ffe2a9698e0cf7'
$vendor = Join-Path $PSScriptRoot 'vendor/rife-ncnn-vulkan'
if (!(Test-Path $vendor)) {
    Git-Checked @('clone','--depth','1','--filter=blob:none','--sparse','https://github.com/nihui/rife-ncnn-vulkan.git',$vendor)
}
Git-Checked @('-C',$vendor,'sparse-checkout','set','src','models/rife-v4.6')
Git-Checked @('-C',$vendor,'fetch','--depth','1','origin',$sha)
Git-Checked @('-C',$vendor,'checkout','--detach',$sha)
Git-Checked @('-C',$vendor,'submodule','update','--init','--depth','1','src/ncnn')
Git-Checked @('-C',"$vendor/src/ncnn",'submodule','update','--init','--depth','1','glslang')
$modelSource = "$vendor/models/rife-v4.6"
$modelTarget = 'app/src/main/assets/models'
New-Item -ItemType Directory -Force $modelTarget | Out-Null
foreach ($name in @('flownet.param','flownet.bin')) {
    if (!(Test-Path "$modelSource/$name")) { throw "Missing upstream model: $name" }
    Copy-Item -LiteralPath "$modelSource/$name" -Destination "$modelTarget/$name"
}
# This local file belongs only to the isolated probe, never the production app.
('sdk.dir=' + ($Sdk.Replace('\','/'))) | Set-Content local.properties -Encoding ascii
& $Gradle assembleDebug --console=plain --max-workers=8
if ($LASTEXITCODE -ne 0) { throw 'Probe APK build failed' }
Get-FileHash app/build/outputs/apk/debug/app-debug.apk -Algorithm SHA256
'APK built; device performance is NOT implied by successful compilation.'
