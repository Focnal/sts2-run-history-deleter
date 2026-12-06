<#
.SYNOPSIS
    HistoryDeleter 构建、部署、契约自检与 Steam 创意工坊推送脚本。

.DESCRIPTION
    通过组合短参数灵活控制执行流程：
      - 无动作参数：默认构建并部署到 <游戏目录>\mods\HistoryDeleter\（兼容旧用法）
      - -b / -Build       仅构建（不部署、不推送）
      - -d / -Deploy      构建并部署到游戏目录
      - -s / -Stage       构建并同步产物到创意工坊 content 目录（不推送）
      - -p / -Publish     构建、同步产物并通过 ModUploader 推送到 Steam 创意工坊
      - -k / -Check       运行 tools/ContractCheck 契约自检

.EXAMPLE
    ./build.ps1
    默认构建（Debug）并部署到游戏目录。

.EXAMPLE
    ./build.ps1 -b
    仅构建，不写游戏目录、不推送。

.EXAMPLE
    ./build.ps1 -d -r
    以 Release 配置构建并部署到游戏目录。

.EXAMPLE
    ./build.ps1 -s -r
    以 Release 配置构建并同步产物到 workshop\HistoryDeleterWorkshop\content\，不推送。

.EXAMPLE
    ./build.ps1 -p -m "0.1.2: 修复已知问题"
    以 Release 配置构建、同步产物、更新 changeNote，确认后推送到 Steam 创意工坊。

.EXAMPLE
    ./build.ps1 -k -d -p -n
    演练完整流程（契约自检 + 构建 + 部署 + 同步 + 推送），仅预览命令，不修改文件也不上传。
#>
[CmdletBinding()]
param(
    [Alias('b')]
    [switch]$Build,

    [Alias('d')]
    [switch]$Deploy,

    [Alias('s', 'SyncWorkshop')]
    [switch]$Stage,

    [Alias('p', 'Push', 'Upload')]
    [switch]$Publish,

    [Alias('k', 'ContractCheck')]
    [switch]$Check,

    [Alias('c')]
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration,

    [Alias('r')]
    [switch]$Release,

    [Alias('g', 'GameDir')]
    [string]$Sts2Dir,

    [Alias('w')]
    [string]$WorkshopDir,

    [Alias('u')]
    [string]$UploaderPath,

    [Alias('i')]
    [string]$WorkshopId,

    [Alias('m')]
    [string]$ChangeNote,

    [Alias('n')]
    [switch]$DryRun,

    [Alias('y', 'Force')]
    [switch]$Yes,

    [Alias('h')]
    [switch]$Help,

    # 兼容旧版开关，等同于 -b（仅构建）
    [switch]$SkipDeploy
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Show-Usage {
    @'
HistoryDeleter 构建工具 (build.ps1)

用法:
  ./build.ps1 [动作参数...] [选项...]

动作参数（可自由组合；省略时默认等同于 -d）:
  -b, -Build              仅构建项目（不部署到游戏目录、不推送）
  -d, -Deploy             构建并部署到 <游戏目录>\mods\HistoryDeleter\
  -s, -Stage              构建并同步产物到创意工坊 content\ 目录（不推送）
  -p, -Publish            构建、同步产物并通过 ModUploader 推送到 Steam 创意工坊
                          （别名: -Push, -Upload；未指定 -c 时默认 Release）
  -k, -Check              运行 tools/ContractCheck 契约自检（可单独运行或与其它动作组合）
      -SkipDeploy         兼容旧参数，等同于 -b

选项:
  -c, -Configuration <v>  构建配置：Debug 或 Release（-p 默认 Release，其余默认 Debug）
  -r, -Release            快捷开关，等同于 -c Release
  -g, -Sts2Dir <path>     指定《杀戮尖塔 2》安装目录（优先于 Local.props 与 STS2_DIR）
  -w, -WorkshopDir <path> 指定创意工坊工作目录（默认自动查找 workshop\HistoryDeleterWorkshop）
  -u, -UploaderPath <p>   指定 ModUploader.exe 路径（默认自动查找 ModUploader*\ModUploader.exe）
  -i, -WorkshopId <id>    指定创意工坊 Item ID（透传给 ModUploader --id；默认读 mod_id.txt）
  -m, -ChangeNote <text>  同步/推送前更新 workshop.json 中的 changeNote
  -n, -DryRun             演练模式：仅打印将执行的步骤与命令，不写文件、不调用上传工具
  -y, -Yes                推送到 Steam 创意工坊前跳过交互确认提示
  -h, -Help               显示本帮助信息

常见示例:
  ./build.ps1                        # 默认：构建并部署到游戏目录
  ./build.ps1 -b                     # 只构建
  ./build.ps1 -d                     # 构建并部署到游戏目录
  ./build.ps1 -d -r                  # Release 构建并部署
  ./build.ps1 -s                     # 构建并同步文件到 workshop content（不上传）
  ./build.ps1 -p                     # Release 构建、同步并确认后推送到创意工坊
  ./build.ps1 -p -m "0.1.2: 更新"    # 更新 changeNote 并推送到创意工坊
  ./build.ps1 -d -p -y               # 构建、部署本地并直接推送（跳过确认）
  ./build.ps1 -k                     # 仅运行游戏契约自检
  ./build.ps1 -k -p -n               # 演练自检 + 构建 + 同步 + 推送流程
'@ | Write-Host
}

function Write-Step {
    param([string]$Message)
    Write-Host "`n==> $Message" -ForegroundColor Cyan
}

function Write-DryRun {
    param([string]$Message)
    Write-Host "  [dry-run] $Message" -ForegroundColor Yellow
}

function Normalize-DirPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) {
        return ''
    }
    $trimmed = $Path.Trim()
    if ($trimmed -match '^[A-Za-z]:\\?$') {
        return $trimmed
    }
    return $trimmed.TrimEnd('\', '/')
}

function Format-CommandLine {
    param(
        [string]$Exe,
        [string[]]$Arguments
    )
    $parts = @($Exe) + $Arguments
    $formatted = foreach ($part in $parts) {
        if ($part -match '[\s"]') {
            '"' + ($part -replace '"', '\"') + '"'
        } else {
            $part
        }
    }
    return ($formatted -join ' ')
}

function Read-JsonUtf8 {
    param([string]$Path)
    $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
    return ($raw | ConvertFrom-Json)
}

function Write-JsonUtf8 {
    param(
        [string]$Path,
        [object]$Data
    )
    $json = $Data | ConvertTo-Json -Depth 10
    $encoding = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, ($json + "`n"), $encoding)
}

function Get-JsonProp {
    param(
        [object]$Object,
        [string]$Name,
        [string]$Default = ''
    )
    if ($null -eq $Object) {
        return $Default
    }
    $prop = $Object.PSObject.Properties[$Name]
    if ($null -eq $prop -or $null -eq $prop.Value) {
        return $Default
    }
    return [string]$prop.Value
}

function Set-JsonProp {
    param(
        [object]$Object,
        [string]$Name,
        [object]$Value
    )
    $prop = $Object.PSObject.Properties[$Name]
    if ($null -ne $prop) {
        $prop.Value = $Value
    } else {
        $Object | Add-Member -NotePropertyName $Name -NotePropertyValue $Value
    }
}

function Resolve-Sts2Dir {
    param(
        [string]$ExplicitDir,
        [string]$ProjectDir
    )
    if (-not [string]::IsNullOrWhiteSpace($ExplicitDir)) {
        return (Normalize-DirPath $ExplicitDir)
    }

    $localProps = Join-Path $ProjectDir 'Local.props'
    if (Test-Path -LiteralPath $localProps) {
        try {
            [xml]$xml = Get-Content -LiteralPath $localProps -Raw
            $node = $xml.SelectSingleNode('//Sts2Dir')
            if ($null -ne $node -and -not [string]::IsNullOrWhiteSpace($node.InnerText)) {
                return (Normalize-DirPath $node.InnerText)
            }
        } catch {
            Write-Warning "解析 $localProps 失败，将回退到环境变量或默认路径：$($_.Exception.Message)"
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($env:STS2_DIR)) {
        return (Normalize-DirPath $env:STS2_DIR)
    }

    return 'C:\Program Files (x86)\Steam\steamapps\common\Slay the Spire 2'
}

function Resolve-WorkshopDir {
    param(
        [string]$ExplicitDir,
        [string]$RepoRoot
    )
    $candidate = $ExplicitDir
    if ([string]::IsNullOrWhiteSpace($candidate)) {
        $candidate = $env:STS2_WORKSHOP_DIR
    }

    if (-not [string]::IsNullOrWhiteSpace($candidate)) {
        $normalized = Normalize-DirPath $candidate
        if (-not [System.IO.Path]::IsPathRooted($normalized)) {
            $normalized = Join-Path $RepoRoot $normalized
        }
        if (-not (Test-Path -LiteralPath $normalized -PathType Container)) {
            throw "找不到指定的创意工坊工作目录：$normalized"
        }
        return (Normalize-DirPath (Resolve-Path -LiteralPath $normalized).Path)
    }

    $defaultDir = Join-Path (Join-Path $RepoRoot 'workshop') 'HistoryDeleterWorkshop'
    if (Test-Path -LiteralPath $defaultDir -PathType Container) {
        return (Normalize-DirPath (Resolve-Path -LiteralPath $defaultDir).Path)
    }

    $workshopRoot = Join-Path $RepoRoot 'workshop'
    if (Test-Path -LiteralPath $workshopRoot -PathType Container) {
        $matches = @(Get-ChildItem -LiteralPath $workshopRoot -Directory | Where-Object {
            Test-Path -LiteralPath (Join-Path $_.FullName 'workshop.json') -PathType Leaf
        })
        if ($matches.Count -eq 1) {
            return (Normalize-DirPath $matches[0].FullName)
        }
        if ($matches.Count -gt 1) {
            $names = ($matches | ForEach-Object { $_.Name }) -join ', '
            throw "在 workshop\ 下找到多个创意工坊目录（$names），请使用 -w <目录> 显式指定。"
        }
    }

    throw "找不到创意工坊工作目录。请确认 workshop\HistoryDeleterWorkshop 存在，或通过 -w <目录> / 环境变量 STS2_WORKSHOP_DIR 指定。"
}

function Resolve-UploaderPath {
    param(
        [string]$ExplicitPath,
        [string]$RepoRoot
    )
    $candidate = $ExplicitPath
    if ([string]::IsNullOrWhiteSpace($candidate)) {
        $candidate = $env:STS2_MOD_UPLOADER
    }

    if (-not [string]::IsNullOrWhiteSpace($candidate)) {
        $normalized = $candidate.Trim()
        if (-not [System.IO.Path]::IsPathRooted($normalized)) {
            $normalized = Join-Path $RepoRoot $normalized
        }
        if (Test-Path -LiteralPath $normalized -PathType Container) {
            $normalized = Join-Path $normalized 'ModUploader.exe'
        }
        if (-not (Test-Path -LiteralPath $normalized -PathType Leaf)) {
            throw "找不到指定的 ModUploader 可执行文件：$normalized"
        }
        return (Resolve-Path -LiteralPath $normalized).Path
    }

    $defaultExe = Join-Path (Join-Path $RepoRoot 'ModUploader-win-x64') 'ModUploader.exe'
    if (Test-Path -LiteralPath $defaultExe -PathType Leaf) {
        return (Resolve-Path -LiteralPath $defaultExe).Path
    }

    $discovered = @(Get-ChildItem -LiteralPath $RepoRoot -Directory -Filter 'ModUploader*' -ErrorAction SilentlyContinue | ForEach-Object {
        $exe = Join-Path $_.FullName 'ModUploader.exe'
        if (Test-Path -LiteralPath $exe -PathType Leaf) {
            $exe
        }
    })
    if ($discovered.Count -ge 1) {
        return (Resolve-Path -LiteralPath $discovered[0]).Path
    }

    throw "找不到 ModUploader.exe。请将工具放到 ModUploader-win-x64\，或通过 -u <路径> / 环境变量 STS2_MOD_UPLOADER 指定。"
}

if ($Help) {
    Show-Usage
    return
}

# --- 参数冲突校验 ---
if ($SkipDeploy -and $Deploy) {
    throw '参数冲突：-SkipDeploy 与 -Deploy (-d) 不能同时使用。'
}

if ($Release -and $PSBoundParameters.ContainsKey('Configuration') -and $Configuration -ne 'Release') {
    throw "参数冲突：-Release (-r) 与 -Configuration $Configuration 不能同时使用。"
}

# --- 解析执行动作 ---
$hasExplicitAction = $Build -or $Deploy -or $Stage -or $Publish -or $Check -or $SkipDeploy

$doCheck   = [bool]$Check
$doPublish = [bool]$Publish
$doStage   = [bool]($Stage -or $Publish)

if (-not $hasExplicitAction) {
    $doBuild  = $true
    $doDeploy = $true
} else {
    $doDeploy = [bool]$Deploy
    $doBuild  = [bool]($Build -or $Deploy -or $Stage -or $Publish -or $SkipDeploy)
}

# --- 解析构建配置 ---
if ($Release) {
    $resolvedConfig = 'Release'
} elseif ($PSBoundParameters.ContainsKey('Configuration')) {
    $resolvedConfig = $Configuration
} elseif ($doPublish) {
    $resolvedConfig = 'Release'
} else {
    $resolvedConfig = 'Debug'
}

if (-not [string]::IsNullOrWhiteSpace($ChangeNote) -and -not $doStage) {
    Write-Warning '已忽略 -ChangeNote (-m)：仅在启用 -Stage (-s) 或 -Publish (-p) 时生效。'
}
if (-not [string]::IsNullOrWhiteSpace($WorkshopId) -and -not $doPublish) {
    Write-Warning '已忽略 -WorkshopId (-i)：仅在启用 -Publish (-p) 时生效。'
}

# --- 路径与前置校验（尽早失败） ---
$repoRoot      = $PSScriptRoot
$projectDir    = Join-Path $repoRoot 'HistoryDeleter'
$contractDir   = Join-Path (Join-Path $repoRoot 'tools') 'ContractCheck'
$explicitSts2  = Normalize-DirPath $Sts2Dir
$resolvedSts2  = Resolve-Sts2Dir -ExplicitDir $explicitSts2 -ProjectDir $projectDir

if ($doCheck -and -not (Test-Path -LiteralPath (Join-Path $contractDir 'ContractCheck.csproj') -PathType Leaf)) {
    throw "找不到 ContractCheck 项目：$contractDir"
}

$resolvedWorkshopDir = $null
$workshopJsonPath    = $null
$resolvedUploader    = $null

if ($doStage) {
    $resolvedWorkshopDir = Resolve-WorkshopDir -ExplicitDir $WorkshopDir -RepoRoot $repoRoot
    $workshopJsonPath    = Join-Path $resolvedWorkshopDir 'workshop.json'
    if (-not (Test-Path -LiteralPath $workshopJsonPath -PathType Leaf)) {
        throw "创意工坊目录缺少 workshop.json：$workshopJsonPath"
    }
}

if ($doPublish) {
    $previewImage = Join-Path $resolvedWorkshopDir 'image.png'
    if (-not (Test-Path -LiteralPath $previewImage -PathType Leaf)) {
        throw "创意工坊目录缺少封面图 image.png：$previewImage"
    }
    $resolvedUploader = Resolve-UploaderPath -ExplicitPath $UploaderPath -RepoRoot $repoRoot
}

# --- 打印执行计划 ---
$planActions = New-Object System.Collections.Generic.List[string]
if ($doCheck)   { $planActions.Add('契约自检') }
if ($doBuild)   { $planActions.Add("构建($resolvedConfig)") }
if ($doDeploy)  { $planActions.Add('部署到游戏目录') }
if ($doStage)   { $planActions.Add('同步创意工坊内容') }
if ($doPublish) { $planActions.Add('推送到 Steam 创意工坊') }

$modeTag = if ($DryRun) { ' [DRY-RUN]' } else { '' }
Write-Host ("执行计划$modeTag：" + ($planActions -join ' -> ')) -ForegroundColor Green

# --- 1. 契约自检 ---
if ($doCheck) {
    Write-Step '运行 ContractCheck 契约自检'
    $checkArgs = @('run', '--project', $contractDir, '--', $resolvedSts2)
    if ($DryRun) {
        Write-DryRun (Format-CommandLine -Exe 'dotnet' -Arguments $checkArgs)
    } else {
        & dotnet @checkArgs
        if ($LASTEXITCODE -ne 0) {
            throw "ContractCheck 失败（exit $LASTEXITCODE）"
        }
    }
}

# --- 2. 构建（以及可选部署到游戏目录） ---
if ($doBuild) {
    $buildTitle = if ($doDeploy) {
        "构建 HistoryDeleter ($resolvedConfig) 并部署到游戏目录"
    } else {
        "构建 HistoryDeleter ($resolvedConfig)（跳过部署）"
    }
    Write-Step $buildTitle

    $dotnetArgs = @('build', $projectDir, '-c', $resolvedConfig)
    if (-not [string]::IsNullOrWhiteSpace($explicitSts2)) {
        $dotnetArgs += "-p:Sts2Dir=$explicitSts2"
    }
    if (-not $doDeploy) {
        $dotnetArgs += '-p:SkipDeploy=true'
    }

    if ($DryRun) {
        Write-DryRun (Format-CommandLine -Exe 'dotnet' -Arguments $dotnetArgs)
        if ($doDeploy) {
            Write-DryRun ("部署目标：" + (Join-Path (Join-Path $resolvedSts2 'mods') 'HistoryDeleter'))
        }
    } else {
        & dotnet @dotnetArgs
        if ($LASTEXITCODE -ne 0) {
            throw "dotnet build 失败（exit $LASTEXITCODE）"
        }
    }
}

# --- 3. 同步产物到创意工坊 content 目录 ---
if ($doStage) {
    Write-Step "同步产物到创意工坊目录：$resolvedWorkshopDir"

    $builtDll     = Join-Path (Join-Path (Join-Path $projectDir 'bin') $resolvedConfig) 'HistoryDeleter.dll'
    $manifestFile = Join-Path $projectDir 'HistoryDeleter.json'
    $contentDir   = Join-Path $resolvedWorkshopDir 'content'

    if ($DryRun) {
        Write-DryRun "复制 $builtDll -> $(Join-Path $contentDir 'HistoryDeleter.dll')"
        Write-DryRun "复制 $manifestFile -> $(Join-Path $contentDir 'HistoryDeleter.json')"
        if (-not [string]::IsNullOrWhiteSpace($ChangeNote)) {
            Write-DryRun "更新 $workshopJsonPath 的 changeNote -> `"$ChangeNote`""
        }
    } else {
        if (-not (Test-Path -LiteralPath $builtDll -PathType Leaf)) {
            throw "找不到编译产物 DLL：$builtDll"
        }
        if (-not (Test-Path -LiteralPath $manifestFile -PathType Leaf)) {
            throw "找不到 mod manifest：$manifestFile"
        }

        if (-not (Test-Path -LiteralPath $contentDir -PathType Container)) {
            New-Item -ItemType Directory -Path $contentDir -Force | Out-Null
        }

        Copy-Item -LiteralPath $builtDll -Destination (Join-Path $contentDir 'HistoryDeleter.dll') -Force
        Copy-Item -LiteralPath $manifestFile -Destination (Join-Path $contentDir 'HistoryDeleter.json') -Force
        Write-Host "  已同步 HistoryDeleter.dll 与 HistoryDeleter.json -> $contentDir"

        if (-not [string]::IsNullOrWhiteSpace($ChangeNote)) {
            $workshopCfg = Read-JsonUtf8 -Path $workshopJsonPath
            Set-JsonProp -Object $workshopCfg -Name 'changeNote' -Value $ChangeNote
            Write-JsonUtf8 -Path $workshopJsonPath -Data $workshopCfg
            Write-Host "  已更新 workshop.json 的 changeNote：$ChangeNote"
        }
    }
}

# --- 4. 推送到 Steam 创意工坊 ---
if ($doPublish) {
    Write-Step '准备推送到 Steam 创意工坊'

    $workshopCfg = Read-JsonUtf8 -Path $workshopJsonPath
    $manifestPath = Join-Path $projectDir 'HistoryDeleter.json'
    $manifestCfg  = if (Test-Path -LiteralPath $manifestPath -PathType Leaf) {
        Read-JsonUtf8 -Path $manifestPath
    } else {
        $null
    }

    $effectiveChangeNote = if (-not [string]::IsNullOrWhiteSpace($ChangeNote)) {
        $ChangeNote
    } else {
        Get-JsonProp -Object $workshopCfg -Name 'changeNote' -Default '(空)'
    }

    $modIdPath = Join-Path $resolvedWorkshopDir 'mod_id.txt'
    $itemIdDisplay = if (-not [string]::IsNullOrWhiteSpace($WorkshopId)) {
        "$WorkshopId (来自 -i)"
    } elseif (Test-Path -LiteralPath $modIdPath -PathType Leaf) {
        $savedId = (Get-Content -LiteralPath $modIdPath -Raw).Trim()
        if ($savedId) { "$savedId (来自 mod_id.txt)" } else { '(未指定，将创建新条目)' }
    } else {
        '(未指定，将创建新条目)'
    }

    $titleDisplay      = Get-JsonProp -Object $workshopCfg -Name 'title' -Default '(未设置)'
    $visibilityDisplay = Get-JsonProp -Object $workshopCfg -Name 'visibility' -Default '(保持不变)'

    Write-Host "  标题       : $titleDisplay"
    if ($null -ne $manifestCfg) {
        $versionDisplay = Get-JsonProp -Object $manifestCfg -Name 'version' -Default '(未知)'
        Write-Host "  Mod 版本   : $versionDisplay ($resolvedConfig)"
    }
    Write-Host "  可见性     : $visibilityDisplay"
    Write-Host "  Item ID    : $itemIdDisplay"
    Write-Host "  变更说明   : $effectiveChangeNote"
    Write-Host "  工作目录   : $resolvedWorkshopDir"
    Write-Host "  上传工具   : $resolvedUploader"

    $contentDir = Join-Path $resolvedWorkshopDir 'content'
    if (Test-Path -LiteralPath $contentDir -PathType Container) {
        $contentFiles = @(Get-ChildItem -LiteralPath $contentDir -File | Sort-Object Name)
        if ($contentFiles.Count -gt 0) {
            $fileList = ($contentFiles | ForEach-Object { "$($_.Name) ($($_.Length) B)" }) -join ', '
            Write-Host "  待上传文件 : $fileList"
        }
    }

    $uploaderArgs = @('upload', '--workspace', $resolvedWorkshopDir)
    if (-not [string]::IsNullOrWhiteSpace($WorkshopId)) {
        $uploaderArgs += @('--id', $WorkshopId)
    }
    $uploaderWorkDir = Split-Path -Parent $resolvedUploader

    if ($DryRun) {
        Write-DryRun "工作目录：$uploaderWorkDir"
        Write-DryRun (Format-CommandLine -Exe $resolvedUploader -Arguments $uploaderArgs)
        Write-Host "`n演练完成，未执行实际推送。" -ForegroundColor Green
        return
    }

    if (-not $Yes) {
        $answer = Read-Host "`n确认推送到 Steam 创意工坊？[y/N]"
        if ($answer -notmatch '^(y|yes)$') {
            Write-Host '已取消推送。' -ForegroundColor Yellow
            return
        }
    }

    Push-Location -LiteralPath $uploaderWorkDir
    try {
        & $resolvedUploader @uploaderArgs
        if ($LASTEXITCODE -ne 0) {
            throw "ModUploader 推送失败（exit $LASTEXITCODE）"
        }
    } finally {
        Pop-Location
    }
}

Write-Host "`n全部步骤完成。" -ForegroundColor Green
