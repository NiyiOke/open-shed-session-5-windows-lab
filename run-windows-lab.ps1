[CmdletBinding()]
param(
    [switch]$IncludePracticeBaseline
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
# Every native command below records its own exit code, including the optional intentional failure.
$PSNativeCommandUseErrorActionPreference = $false

$sourceCommit = '624cea44169d1e9e3fe76eaa9d8d84173485ff66'
$sourceUrl = "https://codeload.github.com/NiyiOke/open-shed-card-engine/zip/$sourceCommit"
$manifestHash = 'acb5906255f39f1750568a71eabf24d429e221bf9ac66ae9e8d9468ae0aa7c8b'
$updaterFile = 'Open-Shed-S05-MCP-Windows-Update-v1.zip'
$updaterHash = 'd9ffc8a799a36db4a616933909e498ca8f2cbb8f25358686bba9380450d5fa10'
$updatedReaderHash = 'a0b4184bae9051d634558cefd2da954390c6aa922407e043889a13763550f1fc'
$readerFile = 'src/reader.mjs'

function Assert-LabHash {
    param(
        [string]$FilePath,
        [string]$ExpectedHash
    )
    $actualHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $FilePath).Hash
    if ($actualHash -ne $ExpectedHash) {
        throw "SHA-256 mismatch for $FilePath"
    }
}

function Assert-LabFiles {
    param(
        [string]$Directory,
        [System.Collections.IDictionary]$Expected
    )
    $inventory = @(Get-ChildItem -LiteralPath $Directory -Recurse -Force)
    if ($inventory | Where-Object { $_.Attributes -band [System.IO.FileAttributes]::ReparsePoint }) {
        throw 'The extracted source contains an unexpected filesystem link.'
    }
    $relativePaths = @($inventory | Where-Object { -not $_.PSIsContainer } | ForEach-Object {
        [System.IO.Path]::GetRelativePath($Directory, $_.FullName).Replace('\', '/')
    })
    if (Compare-Object -ReferenceObject @($Expected.Keys) -DifferenceObject $relativePaths -CaseSensitive) {
        throw 'The extracted lab file list differs from the pinned inventory.'
    }
    foreach ($relativePath in $Expected.Keys) {
        Assert-LabHash -FilePath (Join-Path $Directory $relativePath) -ExpectedHash $Expected[$relativePath]
    }
}

function Invoke-LabCommand {
    param(
        [string]$Executable,
        [string[]]$CommandArguments,
        [int]$ExpectedExit = 0,
        [switch]$ReturnOutput
    )
    $description = "$Executable $($CommandArguments -join ' ')"
    Write-Host "Running $description"
    $commandOutput = & $Executable @CommandArguments
    $actualExit = $LASTEXITCODE
    $commandOutput | Write-Host
    Write-Host "Shell exit code $actualExit for $description"
    if ($actualExit -ne $ExpectedExit) {
        throw "Unexpected exit code $actualExit for $description (expected $ExpectedExit)."
    }
    if ($ReturnOutput) {
        $commandOutput -join "`n"
    }
}

if (-not $IsWindows) {
    throw 'Run this lab on the approved native Windows runner.'
}

$runtime = Invoke-LabCommand -Executable 'node' -CommandArguments @('--version') -ReturnOutput
if ($runtime -ne 'v22.14.0') {
    throw 'Select the course Node v22.14.0 runtime before running the lab.'
}

Write-Host "Using public teacher rehearsal source $sourceCommit and the official Windows reader update v1."
Write-Host 'Scope: synthetic trainer-supplied lab. This run does not read learner repositories or complete a personal declaration.'
Get-ComputerInfo -Property WindowsProductName, WindowsVersion, OsBuildNumber, OsArchitecture | Format-List | Out-Host

$scratchPath = Join-Path ([System.IO.Path]::GetTempPath()) "open-shed-session-05-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $scratchPath | Out-Null

try {
    $archivePath = Join-Path $scratchPath 'source.zip'
    $archiveDirectory = Join-Path $scratchPath 'source'
    $sourceDirectory = Join-Path $archiveDirectory "open-shed-card-engine-$sourceCommit"
    Invoke-WebRequest -Uri $sourceUrl -MaximumRedirection 0 -OutFile $archivePath
    Expand-Archive -LiteralPath $archivePath -DestinationPath $archiveDirectory

    $manifestPath = Join-Path $sourceDirectory 'baseline-sha256.json'
    Assert-LabHash -FilePath $manifestPath -ExpectedHash $manifestHash
    $expectedFiles = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json -AsHashtable
    if ($expectedFiles.Count -ne 24) {
        throw 'Expected exactly 24 original learner files in the pinned manifest.'
    }

    $labDirectory = Join-Path $scratchPath 'mcp-lab'
    Copy-Item -LiteralPath (Join-Path $sourceDirectory 'baseline') -Destination $labDirectory -Recurse -Force
    Assert-LabFiles -Directory $labDirectory -Expected $expectedFiles
    Write-Host "Verified all $($expectedFiles.Count) original learner files."

    $updaterArchive = Join-Path $sourceDirectory $updaterFile
    Assert-LabHash -FilePath $updaterArchive -ExpectedHash $updaterHash
    $updaterDirectory = Join-Path $scratchPath 'windows-update'
    Expand-Archive -LiteralPath $updaterArchive -DestinationPath $updaterDirectory
    Invoke-LabCommand -Executable 'node' -CommandArguments @((Join-Path $updaterDirectory 'apply-update.mjs'), $labDirectory)

    $backup = @(Get-ChildItem -LiteralPath $labDirectory -Directory -Force -Filter '.open-shed-reader-backup-*')
    if ($backup.Count -ne 1) {
        throw 'The official updater did not make exactly one original reader backup.'
    }
    $expectedFiles["$($backup[0].Name)/reader.mjs"] = $expectedFiles[$readerFile]
    $expectedFiles[$readerFile] = $updatedReaderHash
    Assert-LabFiles -Directory $labDirectory -Expected $expectedFiles
    Write-Host 'Verified the updated reader, the original reader backup and every unchanged learner file.'

    Push-Location -LiteralPath $labDirectory
    try {
        $linkCheck = @'
import assert from 'node:assert/strict';
import { link, mkdir, mkdtemp, readFile, rm, symlink, writeFile } from 'node:fs/promises';
import { join, resolve } from 'node:path';

const directory = await mkdtemp(resolve('openshed-link-check-'));
try {
  const sourceDirectory = join(directory, 'source');
  const sourceFile = join(sourceDirectory, 'sample.txt');
  await mkdir(sourceDirectory);
  await writeFile(sourceFile, 'synthetic');
  await symlink(sourceDirectory, join(directory, 'directory-link'), 'dir');
  await symlink(sourceFile, join(directory, 'file-link'), 'file');
  await link(sourceFile, join(directory, 'hard-link'));
  for (const target of ['directory-link/sample.txt', 'file-link', 'hard-link']) {
    assert.equal(await readFile(join(directory, target), 'utf8'), 'synthetic');
  }
  console.log('This lab can create and read its synthetic directory link, file link and hard link.');
} finally {
  await rm(directory, { recursive: true, force: true });
}
'@
        $linkScript = Join-Path $scratchPath 'check-links.mjs'
        Set-Content -LiteralPath $linkScript -Value $linkCheck -Encoding utf8NoBOM
        Invoke-LabCommand -Executable 'node' -CommandArguments @($linkScript)

        Invoke-LabCommand -Executable 'npm.cmd' -CommandArguments @(
            'ci', '--ignore-scripts', '--no-audit', '--no-fund',
            '--registry=https://registry.npmjs.org/',
            '--userconfig=./config/public-user.npmrc',
            '--globalconfig=./config/public-global.npmrc',
            '--cache=./.npm-cache'
        )
        $setupJson = Invoke-LabCommand -Executable 'node' -CommandArguments @('scripts/check-setup.mjs') -ReturnOutput
        $setup = $setupJson | ConvertFrom-Json
        if ($setup.ready -ne $true) {
            throw 'The original setup did not report ready: true.'
        }

        $coreOutput = Invoke-LabCommand -Executable 'node' -CommandArguments @('--test', 'test/lab.test.mjs') -ReturnOutput
        if ($coreOutput -notmatch '(?m)^# pass 38\s*$' -or $coreOutput -notmatch '(?m)^# skipped 0\s*$') {
            throw 'The original core suite did not report 38 passes with zero skipped.'
        }

        $demoJson = Invoke-LabCommand -Executable 'node' -CommandArguments @('demo.mjs') -ReturnOutput
        $demo = $demoJson | ConvertFrom-Json -Depth 50
        if ($demo.mode -ne 'actual_local_stdio_mcp' -or ($demo.observations.id -join ',') -ne 'T1,T2,T3,T4,T5,T6,T7,T8') {
            throw 'The original demo did not report all eight actual cases.'
        }
        if ($demo.observations[0].admission.status -ne 'accepted' -or @($demo.observations | Where-Object { $_.processExited -ne $true }).Count -ne 0) {
            throw 'The original demo did not accept the first rule read and confirm every child process exit.'
        }
        Write-Host 'Observed demo cases'
        $demo.observations | ForEach-Object {
            Write-Host "$($_.id) admission=$($_.admission.status) processExited=$($_.processExited)"
        }

        if ($IncludePracticeBaseline) {
            Write-Host 'Training baseline only. The original permission exercise intentionally contains one failing check.'
            $practiceOutput = Invoke-LabCommand -Executable 'node' -CommandArguments @('--test', 'practice/permission.test.mjs') -ExpectedExit 1 -ReturnOutput
            if ($practiceOutput -notmatch '(?m)^# pass 2\s*$' -or $practiceOutput -notmatch '(?m)^# fail 1\s*$') {
                throw 'The untouched training baseline did not report the expected two passes and one failure.'
            }
        }

        Write-Host 'Completed the original Session 5 setup, core tests and demo on this Windows runner.'
    } finally {
        Pop-Location
    }
} finally {
    Remove-Item -LiteralPath $scratchPath -Recurse -Force
}

# The validated worksheet failure must not become the outer PowerShell step's exit code.
exit 0
