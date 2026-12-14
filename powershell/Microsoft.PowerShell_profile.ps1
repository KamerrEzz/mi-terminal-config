# --- Cache de inicialización de herramientas externas ---
# oh-my-posh/zoxide/carapace generan su script de init spawneando un proceso
# en cada apertura de terminal. Lo cacheamos a disco y solo lo regeneramos
# cuando cambia la versión de la herramienta (o, para oh-my-posh, el tema).
function Invoke-CachedInit {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$CacheKey,
        [Parameter(Mandatory)][scriptblock]$Generator
    )
    $cacheDir = Join-Path $env:LOCALAPPDATA 'mi-terminal-config\cache'
    if (-not (Test-Path $cacheDir)) {
        New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null
    }
    $scriptFile = Join-Path $cacheDir "$Name.ps1"
    $keyFile = Join-Path $cacheDir "$Name.key"

    $cachedKey = if (Test-Path $keyFile) { Get-Content $keyFile -Raw } else { $null }
    if ($cachedKey -ne $CacheKey -or -not (Test-Path $scriptFile)) {
        & $Generator | Out-String | Set-Content -Path $scriptFile -Encoding utf8NoBOM
        Set-Content -Path $keyFile -Value $CacheKey -Encoding utf8NoBOM
    }

    Invoke-Expression (Get-Content $scriptFile -Raw)
}

# Clave de cache a partir de la fecha de modificación + tamaño del binario:
# una lectura de sistema de archivos, no un "--version" que spawnea un proceso
# en cada arranque (eso volvería a pagar el costo que la cache buscaba evitar).
function Get-BinaryCacheKey {
    param([Parameter(Mandatory)][string]$Path)
    $item = Get-Item -LiteralPath $Path -ErrorAction SilentlyContinue
    if ($item) { "$($item.LastWriteTimeUtc.Ticks)|$($item.Length)" } else { $Path }
}

# --- Prompt (Oh My Posh, tema Tokyo Night custom con soporte pnpm/node/git) ---
$ompCmd = Get-Command oh-my-posh -ErrorAction SilentlyContinue
if ($ompCmd) {
    $ompConfig = Join-Path $PSScriptRoot 'tokyonight-custom.omp.json'
    # El sufijo "session-id" invalida caches generadas antes de corregir el POSH_SESSION_ID fijo.
    $ompKey = "$(Get-BinaryCacheKey $ompCmd.Source)|$((Get-Item $ompConfig).LastWriteTimeUtc.Ticks)|session-id"
    Invoke-CachedInit -Name 'oh-my-posh' -CacheKey $ompKey -Generator {
        # oh-my-posh emite un POSH_SESSION_ID literal: cacheado tal cual, todas las terminales
        # compartirían la misma sesión. Se reemplaza por un GUID generado en cada carga.
        (oh-my-posh init pwsh --config $ompConfig | Out-String) -replace '\$env:POSH_SESSION_ID = "[^"]+"', '$env:POSH_SESSION_ID = [guid]::NewGuid().ToString()'
    }
}

# --- Navegación inteligente entre carpetas (zoxide: "z <parte-del-nombre>") ---
$zoxideCmd = Get-Command zoxide -ErrorAction SilentlyContinue
if ($zoxideCmd) {
    Invoke-CachedInit -Name 'zoxide' -CacheKey (Get-BinaryCacheKey $zoxideCmd.Source) -Generator { zoxide init powershell }
}

# --- Listado con iconos y estado de git (eza reemplaza a ls) ---
if (Get-Command eza -ErrorAction SilentlyContinue) {
    Remove-Item alias:ls -Force -ErrorAction SilentlyContinue
    function ls { eza --icons --group-directories-first @args }
    function ll { eza -l --icons --git --group-directories-first @args }
    function la { eza -la --icons --git --group-directories-first @args }
    function lt { eza --tree --icons --level=2 @args }
}
Import-Module Terminal-Icons -ErrorAction SilentlyContinue

# --- Búsqueda difusa: Ctrl+T busca archivos, Ctrl+R busca en el historial ---
# Se intenta importar directo: Get-Module -ListAvailable escanea TODO el
# PSModulePath en disco solo para chequear existencia, mucho más caro que
# dejar que Import-Module resuelva el módulo puntual y falle en silencio.
Import-Module PSFzf -ErrorAction SilentlyContinue
if (Get-Module PSFzf) {
    Set-PsFzfOption -PSReadlineChordProvider 'Ctrl+t' -PSReadlineChordReverseHistory 'Ctrl+r'
}

# --- Carapace: autocompletado real (subcomandos y flags, no solo archivos) para git/gh/docker/pnpm y cientos más ---
$carapaceCmd = Get-Command carapace -ErrorAction SilentlyContinue
if ($carapaceCmd) {
    Invoke-CachedInit -Name 'carapace' -CacheKey (Get-BinaryCacheKey $carapaceCmd.Source) -Generator { carapace _carapace }
}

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

# --- Banner de sistema al abrir una terminal interactiva en Windows Terminal ---
if ($env:WT_SESSION -and $Host.Name -eq 'ConsoleHost' -and (Get-Command fastfetch -ErrorAction SilentlyContinue)) {
    fastfetch --config (Join-Path $PSScriptRoot 'fastfetch.jsonc')
}
