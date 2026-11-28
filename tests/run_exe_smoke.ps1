param(
    [Parameter(Mandatory=$true)][string]$ExePath,
    [string]$ArtifactDir = "test-artifacts"
)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms

$script:findings = New-Object System.Collections.ArrayList
$script:observations = New-Object System.Collections.ArrayList

function Add-Finding {
    param([string]$Code, [string]$Detail)
    [void]$script:findings.Add([pscustomobject]@{ code=$Code; detail=$Detail })
    Write-Host "FINDING [$Code] $Detail"
}
function Add-Obs {
    param([string]$Key, [string]$Value)
    [void]$script:observations.Add([pscustomobject]@{ key=$Key; value=$Value })
    Write-Host "OBS $Key=$Value"
}

function Capture-Shot {
    param([string]$Name)
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp = New-Object System.Drawing.Bitmap($bounds.Width, $bounds.Height)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
    $path = Join-Path $ArtifactDir ($Name + ".png")
    $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    return $path
}

function Get-Samples {
    param([string]$Path)
    $bmp = New-Object System.Drawing.Bitmap($Path)
    $pts = @()
    for ($y = 1; $y -le 12; $y++) {
        for ($x = 1; $x -le 20; $x++) {
            $px = [int]($bmp.Width * $x / 21)
            $py = [int]($bmp.Height * $y / 13)
            $c = $bmp.GetPixel($px, $py)
            $pts += ,@($c.R, $c.G, $c.B)
        }
    }
    $bmp.Dispose()
    return ,$pts
}

function Compare-Samples {
    param($A, $B)
    $changed = 0
    for ($i = 0; $i -lt $A.Count; $i++) {
        $d = [Math]::Abs($A[$i][0] - $B[$i][0]) + [Math]::Abs($A[$i][1] - $B[$i][1]) + [Math]::Abs($A[$i][2] - $B[$i][2])
        if ($d -gt 18) { $changed++ }
    }
    return $changed
}

function Test-Blank {
    param($Samples)
    $first = $Samples[0]
    $different = 0
    foreach ($p in $Samples) {
        if ([Math]::Abs($p[0]-$first[0]) + [Math]::Abs($p[1]-$first[1]) + [Math]::Abs($p[2]-$first[2]) -gt 18) { $different++ }
    }
    return ($different -lt 3)
}

function Get-ProcState {
    param([System.Diagnostics.Process]$Proc)
    try {
        $p = [System.Diagnostics.Process]::GetProcessById($Proc.Id)
        return [pscustomobject]@{
            Alive = $true
            HasWindow = ($p.MainWindowHandle -ne [IntPtr]::Zero)
            Title = $p.MainWindowTitle
            Responding = $p.Responding
        }
    } catch {
        return [pscustomobject]@{ Alive=$false; HasWindow=$false; Title=""; Responding=$false; ExitCode=$Proc.ExitCode }
    }
}

function Click-At {
    param([int]$X, [int]$Y)
    if (-not ("MouseSim" -as [type])) {
        Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class MouseSim {
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int X, int Y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint dwFlags, uint dx, uint dy, uint dwData, UIntPtr dwExtraInfo);
    public static void Click(int x, int y) {
        SetCursorPos(x, y);
        mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero);
        mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);
    }
}
"@
    }
    [MouseSim]::Click($X, $Y)
}

New-Item -ItemType Directory -Force -Path $ArtifactDir | Out-Null
$targetFile = Join-Path $env:TEMP "monster_deleter_smoke_target.txt"
"smoke test" | Set-Content -Path $targetFile

Add-Obs "exe" $ExePath
Add-Obs "exe_size" (Get-Item $ExePath).Length
Add-Obs "machine" $env:COMPUTERNAME
Add-Obs "user" $env:USERNAME

$proc = $null
try {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $ExePath
    $psi.Arguments = '"' + $targetFile + '"'
    $psi.UseShellExecute = $false
    $proc = [System.Diagnostics.Process]::Start($psi)
    Add-Obs "pid" $proc.Id

    Start-Sleep -Seconds 5

    $s1 = Get-ProcState $proc
    Add-Obs "startup_alive" $s1.Alive
    Add-Obs "startup_has_window" $s1.HasWindow

    if (-not $s1.Alive) {
        Add-Finding "EXIT_DURING_STARTUP" "Process exited before UI appeared, code=$($s1.ExitCode)"
        throw "startup failed"
    }
    if (-not $s1.HasWindow) {
        Add-Finding "PROCESS_ALIVE_NO_WINDOW" "PID $($proc.Id) alive but MainWindowHandle=0 (no visible UI)"
    }

    $shot1 = Capture-Shot "01_startup"
    $samp1 = Get-Samples $shot1
    Add-Obs "startup_blank" (Test-Blank $samp1)
    if (Test-Blank $samp1) {
        Add-Finding "BLANK_SCREEN" "Startup screenshot has no visible content"
    }

    # Simulate target selection click at screen center
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    Click-At ([int]($bounds.Width/2)) ([int]($bounds.Height/2))
    Start-Sleep -Seconds 2
    $shot2 = Capture-Shot "02_after_click_2s"
    $samp2 = Get-Samples $shot2
    Start-Sleep -Seconds 3
    $shot3 = Capture-Shot "03_after_click_5s"
    $samp3 = Get-Samples $shot3
    $changed23 = Compare-Samples $samp2 $samp3
    Add-Obs "animation_frames_changed_samples" $changed23
    if ($changed23 -lt 2) {
        Add-Finding "ANIMATION_STALLED" "Process alive but animation frames did not change between t+2s and t+5s (changed samples=$changed23)"
    }

    $s2 = Get-ProcState $proc
    Add-Obs "after_click_alive" $s2.Alive
    if (-not $s2.Alive) {
        Add-Finding "EXIT_DURING_ANIMATION" "Process exited before animation completed, code=$($s2.ExitCode)"
        throw "animation aborted"
    }
    if (-not $s2.Responding) {
        Add-Finding "UI_NOT_RESPONDING" "MainWindow stopped responding during animation"
    }

    # Try to confirm via UI Automation; fall back to a click near screen center-lower area
    $confirmed = $false
    try {
        Add-Type -AssemblyName UIAutomationClient
        Add-Type -AssemblyName UIAutomationTypes
        $root = [System.Windows.Automation.AutomationElement]::RootElement
        $confirmLabel = [string][char]0x662F + [char]0x7684
        $cond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, $confirmLabel)
        $btn = $root.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $cond)
        if ($btn -ne $null) {
            $invoke = $btn.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern)
            $invoke.Invoke()
            $confirmed = $true
            Add-Obs "confirm_method" "UIAutomation button (Unicode label)"
        }
    } catch {
        Add-Obs "uiautomation_error" $_.Exception.Message
    }
    if (-not $confirmed) {
        Click-At ([int]($bounds.Width/2 + 120)) ([int]($bounds.Height/2 + 120))
        Add-Obs "confirm_method" "fallback coordinate click"
    }

    Start-Sleep -Seconds 4
    $shot4 = Capture-Shot "04_after_confirm"
    Add-Obs "post_confirm_alive" (Get-ProcState $proc).Alive

    # Wait for clean self-exit after the full animation chain (~4.5+0.5+4+4+2 s)
    $exited = $false
    for ($i = 0; $i -lt 20; $i++) {
        Start-Sleep -Seconds 1
        $st = Get-ProcState $proc
        if (-not $st.Alive) { $exited = $true; break }
    }
    Add-Obs "self_exit_within_20s" $exited
    if (-not $exited) {
        Add-Finding "PROCESS_ALIVE_NO_ERROR" "PID $($proc.Id) still alive 20s after animation should have finished, with no error dialog (silent hang)"
    }

    $stillThere = Test-Path $targetFile
    Add-Obs "target_file_still_exists" $stillThere
}
catch {
    Add-Finding "SCRIPT_EXCEPTION" $_.Exception.Message
}
finally {
    if ($proc -ne $null -and -not $proc.HasExited) {
        Add-Obs "forced_kill" $true
        try { $proc.Kill() } catch {}
    }
}

$report = [pscustomobject]@{
    generated_at = (Get-Date).ToString("o")
    exe = $ExePath
    findings = $script:findings.ToArray()
    observations = $script:observations.ToArray()
}
$reportPath = Join-Path $ArtifactDir "test-report.json"
$report | ConvertTo-Json -Depth 6 | Set-Content -Path $reportPath -Encoding UTF8
Write-Host "REPORT=$reportPath"
Write-Host ("FINDINGS=" + $script:findings.Count)
if ($script:findings.Count -gt 0) { exit 1 }
exit 0
