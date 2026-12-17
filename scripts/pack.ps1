# 打包脚本：自动递增补丁版本 → release 构建 → dist/ 生成 zip。
#
# 版本号与内容指纹守卫复用公共实现：DH.RustBase\tools\version-guard.ps1
#（同版本号打包出不同内容会被拦截，防止覆盖发布件）。
#
# 用法：
#   powershell -ExecutionPolicy Bypass -File scripts\pack.ps1              # 升补丁版本后打包（默认）
#   powershell -ExecutionPolicy Bypass -File scripts\pack.ps1 -BumpMinor  # 升次版本号（补丁归零）后打包
#   powershell -ExecutionPolicy Bypass -File scripts\pack.ps1 -NoBump     # 保持当前版本
#   powershell -ExecutionPolicy Bypass -File scripts\pack.ps1 -Force      # 同版本内容变化时强制放行
param(
    [switch]$NoBump,
    [switch]$BumpMinor,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

if (Get-Process -Name 'pek-rwindows' -ErrorAction SilentlyContinue) {
    throw '检测到 Pek 启动器正在运行：请先从托盘菜单退出（或结束 pek-rwindows 进程），否则 exe 被占用无法构建。'
}

# ———— 版本升号守卫（实现下沉 dhrust/tools/version-guard.ps1：防「同版本号打包出不同内容」）————
$cargoToml = Join-Path $root 'Cargo.toml'
$depPath = (Select-String -Path $cargoToml `
            -Pattern 'dhrust\s*=\s*\{\s*path\s*=\s*"([^"]+)"' | Select-Object -First 1).Matches[0].Groups[1].Value
if (-not $depPath) { throw '无法在 Cargo.toml 中解析 dhrust 依赖路径（version-guard 需要）' }
$guardScript = Join-Path (Resolve-Path (Join-Path $root $depPath)).Path 'tools\version-guard.ps1'
if (-not (Test-Path $guardScript)) { throw "未找到版本守卫脚本：$guardScript（请先更新 DH.RustBase 仓库）" }
. $guardScript
# 内容指纹范围：版本文件 + 源码 + 构建脚本 + 随包说明
$fingerprintInclude = @('Cargo.toml', 'Cargo.lock', 'src', 'build.rs', 'README.md')
Assert-VersionGuard -RepoRoot $root -Name 'pek-rwindows' -Include $fingerprintInclude `
    -Force:$Force -Bump:((-not $NoBump) -and (-not $BumpMinor)) -BumpMinor:$BumpMinor

$version = Get-CargoPackageVersion -RepoRoot $root

Write-Host '构建 release（fat LTO，首次约 2~4 分钟）...'
cargo build --release
if ($LASTEXITCODE -ne 0) { throw 'cargo build --release 失败' }

$exe = Join-Path $root 'target\release\pek-rwindows.exe'
if (-not (Test-Path $exe)) { throw "找不到构建产物：$exe" }

$distDir = Join-Path $root 'dist'
New-Item -ItemType Directory -Force -Path $distDir | Out-Null
$stage = Join-Path $distDir "PekLauncher_$version"
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
New-Item -ItemType Directory -Force -Path $stage | Out-Null

Copy-Item $exe $stage
Copy-Item (Join-Path $root 'README.md') $stage

$zip = Join-Path $distDir "PekLauncher_v${version}_win-x64.zip"
if (Test-Path $zip) { Remove-Item $zip -Force }
Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip -CompressionLevel Optimal
Remove-Item $stage -Recurse -Force

$hash = (Get-FileHash $zip -Algorithm SHA256).Hash
$size = (Get-Item $zip).Length
Write-Host ''
Write-Host "打包完成：$zip"
Write-Host "版本：$version"
Write-Host "大小：$size 字节"
Write-Host "SHA256：$hash"
