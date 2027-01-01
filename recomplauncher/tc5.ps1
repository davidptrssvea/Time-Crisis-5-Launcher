param([ValidateSet('prepare','play','check')][string]$Mode)
$ErrorActionPreference='Stop'
if(!$env:RECOMPLAUNCHER_DATA -or ![IO.Path]::IsPathRooted($env:RECOMPLAUNCHER_DATA)){throw 'Launch from RecompLauncher.'}
$data=[IO.Path]::GetFullPath($env:RECOMPLAUNCHER_DATA)
[void][IO.Directory]::CreateDirectory($data)
$env:TEMP=$data
$env:TMP=$data
$app=Join-Path $data Game
$exe='TC5\Binaries\Win64\TimeCrisisGame-Win64-Shipping.exe'
function ConfirmDump($root){
 foreach($p in $exe,'TC5\Engine\Config\BaseInput.ini','TC5\TimeCrisisGame\Config\DefaultEngine.ini','TC5\TimeCrisisGame\CookedPC\TimeCrisisGame.u','Data'){
  if(!(Test-Path -LiteralPath (Join-Path $root $p))){throw "Missing $p in $root. Choose the root folder containing TC5 and Data."}
 }
 if((Get-FileHash -LiteralPath (Join-Path $root $exe)).Hash -ne 'B2AC73E07C4A731EB50F4B09AA65269FF2642A3167FEC0455FCFD7EC46BBF173'){throw 'Unsupported game executable. Select the original Windows arcade build.'}
}
if($Mode -eq 'prepare'){
 'progress 0.02 Checking the arcade dump'
 $fresh=![IO.Directory]::Exists($app)
 $stage=$app
 if($fresh){
  if(!$env:ARCADE_GAME){throw 'Choose the root folder containing TC5 and Data.'}
  $src=[IO.Path]::GetFullPath($env:ARCADE_GAME)
  ConfirmDump $src
  $stage=Join-Path $data ('stage-'+[Guid]::NewGuid().ToString('N'))
  [void][IO.Directory]::CreateDirectory($stage)
 }else{ ConfirmDump $app }
 try{
  if($fresh){
   'progress 0.08 Copying your game into the private data directory'
   foreach($part in 'TC5','Data','bng_cert.pem','hasp_windows_x64_105293.dll','libeay32.dll','Nbam_QR_Code.dll','nbamMfCapture.dll','ssleay32.dll','testmode.xml','wajvio.dll'){
    $item=Join-Path $src $part
    if(!(Test-Path -LiteralPath $item)){continue}
    if($stage.StartsWith($item.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Select a separate source folder.'}
    if((Get-Item -LiteralPath $item).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Choose a regular extracted folder.'}
    if([IO.Directory]::Exists($item) -and (Get-ChildItem -LiteralPath $item -Recurse -Attributes ReparsePoint -Force)){throw 'Linked files in the source are not supported.'}
    Copy-Item -LiteralPath $item -Destination $stage -Recurse -Force
   }
  }
  $inputDir=Join-Path $stage Input
  [void][IO.Directory]::CreateDirectory($inputDir)
  if(!(Test-Path -LiteralPath "$inputDir/DsCore.dll") -or !(Test-Path -LiteralPath "$inputDir/DemulShooterX64.exe")){
   'progress 0.65 Building input support from the pinned upstream source'
   & "$PSScriptRoot/installer/Build-InputHelper.ps1" -Output $inputDir
  }
  'progress 0.9 Preparing game controls'
  foreach($file in Get-ChildItem -LiteralPath "$PSScriptRoot/runtime" -Recurse -File){
   $relative=$file.FullName.Substring("$PSScriptRoot\runtime\".Length)
   $dest=Join-Path $stage $relative
   [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest))
   Copy-Item -LiteralPath $file.FullName -Destination $dest -Force
  }
  if(![IO.File]::Exists("$inputDir/config.ini")){[IO.File]::WriteAllLines("$inputDir/config.ini",@('P1Mode = RAWINPUT','OutputEnabled = False','HookTimeout = 80'))}
  [IO.File]::WriteAllText("$stage/tc5-portable.flag",'RecompLauncher')
  if($fresh){
    for($i=0; ; $i++){
     try{[IO.Directory]::Move($stage,$app);break}
     catch{if($i -ge 30 -or [IO.Directory]::Exists($app)){throw};Start-Sleep -Milliseconds 400}
    }
  }
  [IO.File]::WriteAllText("$data/ready.txt",'Time Crisis 5')
  'progress 1 Ready to play'
 }finally{
  if($fresh -and [IO.Directory]::Exists($stage) -and [IO.Path]::GetDirectoryName($stage) -eq $data -and [IO.Path]::GetFileName($stage) -match '^stage-[0-9a-f]{32}$'){Remove-Item -LiteralPath $stage -Recurse -Force}
 }
}else{
 ConfirmDump $app
 if($Mode -eq 'check'){
  . "$app/tc5-settings.ps1"
  [void](Get-TC5Settings)
  return
 }
 Set-Location -LiteralPath $app
 & "$app/tc5-menu.ps1" -StartMode Play
}
