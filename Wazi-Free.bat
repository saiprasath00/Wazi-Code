@echo off
setlocal
set "WAZI_FILE=%~f0"
set "WAZI_MODE=chat"
if /i "%~1"=="/check" set "WAZI_MODE=check"
if /i "%~1"=="/ip" set "WAZI_MODE=ip"
if /i "%~1"=="/command-code" set "WAZI_MODE=command"
title Wazi - Free chat
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -Command "$s=[IO.File]::ReadAllText($env:WAZI_FILE); & ([scriptblock]::Create($s.Substring($s.LastIndexOf('# WAZI_START')+12)))"
set "result=%errorlevel%"
if /i not "%WAZI_MODE%"=="check" if not "%result%"=="0" pause
exit /b %result%
# WAZI_START
$ErrorActionPreference='Stop'
$cli=Join-Path $env:LOCALAPPDATA 'Programs\Wazi Code\resources\opencode-cli.exe'
$warp=Join-Path $env:ProgramFiles 'Cloudflare\Cloudflare WARP\warp-cli.exe'
$cache=Join-Path $env:LOCALAPPDATA 'WaziFreeChat'
$last=Join-Path $cache 'last-model.txt'
$pattern='^opencode/[a-z0-9][a-z0-9._-]*-free$'
$commandOnly=$env:WAZI_MODE -eq 'command'
if($commandOnly){
    $pattern='^command-code/[a-z0-9._-]+/[a-z0-9._-]+:free$'
    $last=Join-Path $cache 'last-command-model.txt'
}
function Invoke-WaziCheck([string]$arguments,[int]$seconds) {
    $p=New-Object Diagnostics.Process
    $p.StartInfo.FileName=$cli
    $p.StartInfo.Arguments=$arguments
    $p.StartInfo.WorkingDirectory=$root
    $p.StartInfo.UseShellExecute=$false
    $p.StartInfo.RedirectStandardOutput=$true
    $p.StartInfo.RedirectStandardError=$true
    $p.StartInfo.RedirectStandardInput=$true
    $vars=$p.StartInfo.EnvironmentVariables
    foreach($key in @($vars.Keys)){
        if($key -match '^(OPENCODE_|WAZI_|ZEN_API_KEY|OPENAI_API_KEY)'){ $vars.Remove($key) }
    }
    foreach($k in 'DATA','CACHE','CONFIG','STATE'){
        $vars["XDG_"+$k+"_HOME"]=Join-Path $root $k
    }
    try {
        [void]$p.Start()
        $p.StandardInput.Close()
        $out=$p.StandardOutput.ReadToEndAsync()
        $err=$p.StandardError.ReadToEndAsync()
        if(!$p.WaitForExit($seconds*1000)){
            $p.Kill()
            [void]$p.WaitForExit(2000)
            return
        }
        if(!$out.Wait(1500) -or !$err.Wait(1500)){return}
        [pscustomobject]@{Ok=($p.ExitCode -eq 0); Lines=($out.Result -split '\r?\n'); Errors=$err.Result}
    } finally { $p.Dispose() }
}
function Find-FreeChat {
    $saved=if(Test-Path -LiteralPath $last){Get-Content -LiteralPath $last -First 1}
    $models=@()
    if($saved -cmatch $pattern){$models+=$saved}
    $models+='opencode/deepseek-v4.1-flash-free'
    $seen=@{}
    for($round=0;$round -lt 2;$round++){
        if($round -eq 1){
            Write-Host 'Looking for other free models...'
            $list=Invoke-WaziCheck 'models --standalone' 10
            $models=@($list.Lines | Where-Object {$_ -cmatch $pattern} | Sort-Object {if($_ -match 'flash|lightning'){0}else{1}})
        }
        foreach($model in $models){
            if($seen[$model]){continue}
            $seen[$model]=$true
            Write-Host "Checking $model ..."
            $reply=Invoke-WaziCheck ('run --standalone --format json --model '+$model+' "Reply with exactly WC_OK and nothing else."') 16
            $raw=($reply.Lines -join ' ')+$reply.Errors
            if($raw -match 'FreeUsageLimitError|daily free limit|free usage limit'){
                Write-Host 'The shared free limit is used up. Try again after the provider resets it.' -ForegroundColor Yellow
                return
            }
            if($raw -match 'FreeTierError|IP address is blocked|unsupported region'){
                Write-Host 'The service declined free access. Check your eligibility in OpenCode.' -ForegroundColor Yellow
                return
            }
            if($reply.Ok){
                $answer=''
                $finished=$false
                $failed=$false
                foreach($line in $reply.Lines){
                    if(!$line.Trim()){continue}
                    try{$event=$line | ConvertFrom-Json}catch{continue}
                    if($event.type -eq 'text'){$answer+=$event.part.text}
                    if($event.type -eq 'error'){$failed=$true}
                    if($event.type -eq 'step_finish' -and $event.part.reason -eq 'stop' -and $null -ne $event.part.cost -and $event.part.cost -eq 0){$finished=$true}
                }
                if($finished -and !$failed -and $answer.Trim() -ceq 'WC_OK'){return $model}
            }
            if($timer.Elapsed.TotalSeconds -ge 35){break}
        }
        if($timer.Elapsed.TotalSeconds -ge 35){break}
    }
    Write-Host 'No free model confirmed yet. Check your internet connection and try again.' -ForegroundColor Yellow
}
try {
    Write-Host 'WAZI   /   Free chat' -ForegroundColor Cyan
    if(!(Test-Path -LiteralPath $cli)){Write-Host 'Install Wazi Code for Windows first.';exit 2}
    if(Test-Path -LiteralPath $warp){
        $status=(& $warp status 2>$null) -join ' '
        $settings=(& $warp settings 2>$null) -join ' '
        if($status -match 'Status update:\s*Connected' -and $settings -match 'WarpProxy on port (\d+)'){
            $env:HTTPS_PROXY=$env:HTTP_PROXY="http://127.0.0.1:$($Matches[1])"
            $env:NO_PROXY='localhost,127.0.0.1,::1'
            $env:ALL_PROXY=$null
            Write-Host 'Using your connected Cloudflare WARP proxy.'
        }else{Write-Host 'Using your current Windows connection.'}
    }
    if($env:WAZI_MODE -eq 'ip'){
        $trace=& "$env:SystemRoot\System32\curl.exe" -fsS --max-time 7 https://www.cloudflare.com/cdn-cgi/trace
        $address=($trace | Where-Object {$_ -match '^ip='}) -replace '^ip=',''
        if(!$address){Write-Host 'Could not check this connection.';exit 2}
        Write-Host "Current public IP is $address"
        $typed=Read-Host 'Enter an IP to compare, or press Enter to skip'
        if($typed){
            $ip=$null
            if(![Net.IPAddress]::TryParse($typed,[ref]$ip)){Write-Host 'Invalid IP address.';exit 2}
            if($ip.Equals([Net.IPAddress]$address)){Write-Host 'Matches your connection.'}else{Write-Host 'Different from your current connection.'}
        }
        exit 0
    }
    $timer=[Diagnostics.Stopwatch]::StartNew()
    $temp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath())
    $root=Join-Path $temp ('WaziCheck-'+[guid]::NewGuid().ToString('N'))
    [void](New-Item -ItemType Directory -Path $root)
    try { $model=Find-FreeChat } finally {
        $path=(Resolve-Path -LiteralPath $root).Path
        if($path -eq $root -and $path.StartsWith($temp) -and (Split-Path $path -Leaf) -match '^WaziCheck-[a-f0-9]{32}$'){
            Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    if(!$model){exit 1}
    try{
        [void][IO.Directory]::CreateDirectory($cache)
        [IO.File]::WriteAllText($last,$model)
    }catch{Write-Host 'Could not remember this choice for next time.'}
    Write-Host ("Ready in {0:N1} seconds. Free chat works on {1}." -f $timer.Elapsed.TotalSeconds,$model) -ForegroundColor Green
    if($env:WAZI_MODE -eq 'check'){exit 0}
    Write-Host 'Type your message below. Press Ctrl+C to leave.'
    & $cli mini --standalone --model $model
    exit $LASTEXITCODE
}catch{Write-Host "Could not start free chat. $($_.Exception.Message)" -ForegroundColor Yellow;exit 2}
