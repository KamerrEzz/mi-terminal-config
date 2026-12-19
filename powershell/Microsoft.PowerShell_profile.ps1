# --- Cache de inicialización de herramientas externas ---
# Lanzar oh-my-posh/zoxide/carapace (o resolverlos con Get-Command, que recorre todo
# el PATH) en cada apertura de terminal es lo que más tarda. Se guarda a disco el
# script generado junto con sus dependencias (binario, tema) y solo se regenera
# cuando alguna cambia de fecha. Si algo queda raro tras actualizar una
# herramienta: Update-ShellCache y reabrir la terminal.
$InitCacheDir = Join-Path $env:LOCALAPPDATA 'mi-terminal-config\cache'

function Test-InitCache([string]$CacheFile) {
    $depsFile = "$CacheFile.deps"
    if (-not (Test-Path $CacheFile) -or -not (Test-Path $depsFile)) { return $false }
    foreach ($line in [IO.File]::ReadAllLines($depsFile)) {
        $path, $ticks = $line -split '\|', 2
        if (-not (Test-Path $path)) { return $false }
        if ([string](Get-Item $path).LastWriteTimeUtc.Ticks -ne $ticks) { return $false }
    }
    return $true
}

function Save-InitCache([string]$CacheFile, [string]$Content, [string[]]$Dependencies) {
    New-Item -ItemType Directory -Path (Split-Path $CacheFile) -Force | Out-Null
    Set-Content -Path $CacheFile -Value $Content -Encoding utf8NoBOM
    $Dependencies | Where-Object { $_ -and (Test-Path $_) } |
        ForEach-Object { "$_|$((Get-Item $_).LastWriteTimeUtc.Ticks)" } |
        Set-Content -Path "$CacheFile.deps" -Encoding utf8NoBOM
}

function Update-ShellCache { Remove-Item $InitCacheDir -Recurse -Force -ErrorAction SilentlyContinue }

function Get-CachedToolPath([string]$Name) {
    $cacheFile = Join-Path $InitCacheDir "$Name.path"
    if (Test-InitCache $cacheFile) {
        $cachedExe = [IO.File]::ReadAllText($cacheFile).Trim()
        # Las herramientas se invocan por nombre: que el binario exista en disco no alcanza
        # si su carpeta salió del PATH (por ejemplo, un instalador que lo sobrescribe).
        $pathDirs = $env:Path -split ';' | ForEach-Object { $_.TrimEnd('\') }
        if ($pathDirs -contains (Split-Path $cachedExe)) { return $cachedExe }
    }
    $exe = (Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
    if ($exe) { Save-InitCache $cacheFile $exe @($exe) }
    return $exe
}

# --- Prompt (Oh My Posh, tema Tokyo Night custom con soporte pnpm/node/git) ---
$ompConfig = Join-Path $PSScriptRoot 'tokyonight-custom.omp.json'
$ompCache = Join-Path $InitCacheDir 'oh-my-posh.ps1'
$ompExe = Get-CachedToolPath oh-my-posh
if ($ompExe -and -not (Test-InitCache $ompCache)) {
    $ompInit = oh-my-posh init pwsh --config $ompConfig | Out-String
    # oh-my-posh emite un POSH_SESSION_ID literal: cacheado tal cual, todas las terminales
    # compartirían la misma sesión. Se reemplaza por un GUID generado en cada carga.
    $ompInit = $ompInit -replace '\$env:POSH_SESSION_ID = "[^"]+"', '$env:POSH_SESSION_ID = [guid]::NewGuid().ToString()'
    $patchedInitPath = $null
    $ompInitScript = [regex]::Matches($ompInit, "'([^']+\.ps1)'") | ForEach-Object { $_.Groups[1].Value } | Select-Object -First 1
    if ($ompInitScript) {
        # El init de oh-my-posh ejecuta "print secondary" al cargar (~130 ms por lanzar el exe vía el alias de la Store).
        # El prompt secundario solo depende del tema, así que se precalcula y se inyecta como texto.
        # Si una versión futura cambia esa línea, el Replace no encuentra nada y queda el init original.
        $secondaryCall = '(Invoke-Utf8Posh @("print", "secondary", "--shell=$script:ShellName")) -join "`n"'
        $secondary = (oh-my-posh print secondary --shell=pwsh --config $ompConfig) -join "`n"
        $patchedInit = [IO.File]::ReadAllText($ompInitScript).Replace($secondaryCall, "'$($secondary.Replace("'", "''"))'")
        $patchedInitPath = Join-Path $InitCacheDir 'oh-my-posh-init.ps1'
        Save-InitCache $patchedInitPath $patchedInit @()
        $ompInit = $ompInit.Replace("'$ompInitScript'", "'$patchedInitPath'")
    }
    Save-InitCache $ompCache $ompInit @($ompConfig, $ompInitScript, $patchedInitPath)
}
if ($ompExe -and (Test-Path $ompCache)) { . $ompCache }

# --- Navegación inteligente entre carpetas (zoxide: "z <parte-del-nombre>") ---
$zoxideCache = Join-Path $InitCacheDir 'zoxide.ps1'
$zoxideExe = Get-CachedToolPath zoxide
if ($zoxideExe -and -not (Test-InitCache $zoxideCache)) {
    Save-InitCache $zoxideCache (zoxide init powershell | Out-String) @($zoxideExe)
}
if ($zoxideExe -and (Test-Path $zoxideCache)) { . $zoxideCache }

# --- Listado con iconos y estado de git (eza reemplaza a ls) ---
if (Get-CachedToolPath eza) {
    Remove-Item alias:ls -Force -ErrorAction SilentlyContinue
    function ls { eza --icons --group-directories-first @args }
    function ll { eza -l --icons --git --group-directories-first @args }
    function la { eza -la --icons --git --group-directories-first @args }
    function lt { eza --tree --icons --level=2 @args }
}

# --- Carga diferida: Terminal-Icons, PSFzf (Ctrl+T archivos, Ctrl+R historial) y Carapace ---
# Son lo más lento del profile (~2 s en frío) y no hacen falta para mostrar el prompt:
# se cargan en el primer momento ocioso, cuando la terminal ya responde.
# Se importa PSFzf directo: Get-Module -ListAvailable escanea TODO el PSModulePath en disco.
Register-EngineEvent -SourceIdentifier PowerShell.OnIdle -MaxTriggerCount 1 -Action {
    Import-Module Terminal-Icons -Global -ErrorAction SilentlyContinue
    if (Import-Module PSFzf -Global -PassThru -ErrorAction SilentlyContinue) {
        Set-PsFzfOption -PSReadlineChordProvider 'Ctrl+t' -PSReadlineChordReverseHistory 'Ctrl+r'
    }
    $carapaceCache = Join-Path $InitCacheDir 'carapace.ps1'
    $carapaceExe = Get-CachedToolPath carapace
    if ($carapaceExe -and -not (Test-InitCache $carapaceCache)) {
        Save-InitCache $carapaceCache (carapace _carapace | Out-String) @($carapaceExe)
    }
    if ($carapaceExe -and (Test-Path $carapaceCache)) { . $carapaceCache }
} | Out-Null

# --- PSReadLine: autocompletado predictivo + colores a juego con Tokyo Night ---
try {
    Set-PSReadLineOption -PredictionSource History -ErrorAction Stop
    Set-PSReadLineOption -PredictionViewStyle ListView -ErrorAction Stop
} catch {
    # Consola sin soporte VT (sesión remota, host redirigido, etc.) - se omite sin romper el profile
}
Set-PSReadLineOption -Colors @{
    Command   = "#7AA2F7"
    Parameter = "#BB9AF7"
    String    = "#9ECE6A"
    Operator  = "#89DDFF"
    Variable  = "#C0CAF5"
    Comment   = "#565F89"
    Keyword   = "#F7768E"
}
Set-PSReadLineKeyHandler -Key Tab -Function MenuComplete

# --- Atajos (pnpm / git) - adaptalos a tu propio gestor de paquetes/flujo de trabajo ---
function pi { pnpm install @args }
function pd { pnpm dev @args }
function pb { pnpm build @args }
function pr { pnpm run @args }
function px { pnpm dlx @args }

function gs { git status @args }
function ga { git add @args }
function gc { git commit @args }
function gp { git push @args }
function gl { git log --oneline --graph --decorate @args }
function gco { git checkout @args }

# --- Limpieza del historial de PSReadLine (archivo en disco + sesión actual) ---
function Clear-Hist {
    Clear-Content (Get-PSReadLineOption).HistorySavePath
    [Microsoft.PowerShell.PSConsoleReadLine]::ClearHistory()
}

# --- Banner de sistema al abrir una terminal interactiva en Windows Terminal ---
if ($env:WT_SESSION -and $Host.Name -eq 'ConsoleHost' -and (Get-CachedToolPath fastfetch)) {
    fastfetch --config (Join-Path $PSScriptRoot 'fastfetch.jsonc')
}
