$ErrorActionPreference = 'Stop'

$applicationRoot = [System.IO.Path]::GetFullPath($PSScriptRoot)
$phpDirectory = Join-Path $applicationRoot 'runtime\php'
$phpExecutable = Join-Path $phpDirectory 'php.exe'
$phpIni = Join-Path $phpDirectory 'php.ini'
$databasePath = Join-Path $applicationRoot 'database\database.sqlite'
$publicPath = Join-Path $applicationRoot 'public'
$serverRouter = Join-Path $applicationRoot 'server.php'
$storagePath = Join-Path $applicationRoot 'storage'
$publicStorageTarget = Join-Path $storagePath 'app\public'
$publicStorageLink = Join-Path $publicPath 'storage'
$minimumVCRuntime = [Version]'14.44.35207.0'
$serverProcess = $null
$createdPublicStorageLink = $false

function Get-InstalledX64VCRuntime {
    $registryPath = 'SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64'
    $registry = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
        [Microsoft.Win32.RegistryHive]::LocalMachine,
        [Microsoft.Win32.RegistryView]::Registry64
    )

    try {
        $key = $registry.OpenSubKey($registryPath)

        if ($null -eq $key) {
            return [pscustomobject]@{
                Installed = $false
                Version = $null
            }
        }

        try {
            $installed = [int]$key.GetValue('Installed', 0)
            $versionText = [string]$key.GetValue('Version', '')

            if ($versionText) {
                $version = [Version]::Parse($versionText.Trim().TrimStart('v'))
            } else {
                $major = [int]$key.GetValue('Major', 0)
                $minor = [int]$key.GetValue('Minor', 0)
                $build = [int]$key.GetValue('Bld', 0)
                $revision = [int]$key.GetValue('Rbld', 0)
                $version = [Version]::new($major, $minor, $build, $revision)
            }

            return [pscustomobject]@{
                Installed = ($installed -eq 1)
                Version = $version
            }
        } finally {
            $key.Dispose()
        }
    } finally {
        $registry.Dispose()
    }
}

function Test-TcpPortAvailable {
    param([int]$Port)

    $listener = New-Object System.Net.Sockets.TcpListener -ArgumentList @(
        [System.Net.IPAddress]::Loopback,
        $Port
    )

    try {
        $listener.Start()
        return $true
    } catch [System.Net.Sockets.SocketException] {
        return $false
    } finally {
        $listener.Stop()
    }
}

function Test-PublicStorageTarget {
    param(
        [string]$LinkPath,
        [string]$TargetPath
    )

    $markerName = '.dailyworks-link-check-' + [Guid]::NewGuid().ToString('N')
    $markerContent = [Guid]::NewGuid().ToString('N')
    $targetMarker = Join-Path $TargetPath $markerName
    $linkedMarker = Join-Path $LinkPath $markerName

    try {
        [System.IO.File]::WriteAllText($targetMarker, $markerContent)

        if (-not [System.IO.File]::Exists($linkedMarker)) {
            return $false
        }

        return ([System.IO.File]::ReadAllText($linkedMarker) -ceq $markerContent)
    } finally {
        if ([System.IO.File]::Exists($targetMarker)) {
            [System.IO.File]::Delete($targetMarker)
        }
    }
}

function Ensure-PublicStorageLink {
    param(
        [string]$LinkPath,
        [string]$TargetPath
    )

    $existingLink = Get-Item -LiteralPath $LinkPath -Force -ErrorAction SilentlyContinue

    if ($null -ne $existingLink) {
        if (($existingLink.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq 0) {
            throw "The path '$LinkPath' already exists and is not a directory link. It was left unchanged."
        }

        if (Test-PublicStorageTarget -LinkPath $LinkPath -TargetPath $TargetPath) {
            return $false
        }

        [System.IO.Directory]::Delete($LinkPath, $false)
    }

    $commandLine = '/c mklink /J "{0}" "{1}"' -f $LinkPath, $TargetPath
    $linkProcess = Start-Process -FilePath $env:ComSpec -ArgumentList $commandLine -Wait -PassThru -WindowStyle Hidden

    if ($linkProcess.ExitCode -ne 0 -or -not (Test-PublicStorageTarget -LinkPath $LinkPath -TargetPath $TargetPath)) {
        throw 'Could not create the portable public-storage directory link.'
    }

    return $true
}

function Test-LocalApplicationResponse {
    param([string]$Url)

    $request = [System.Net.HttpWebRequest]::Create($Url)
    $request.Method = 'GET'
    $request.Timeout = 2000
    $request.ReadWriteTimeout = 2000
    $request.AllowAutoRedirect = $true
    $request.Proxy = $null

    try {
        $response = $request.GetResponse()

        try {
            $statusCode = [int]$response.StatusCode
        } finally {
            $response.Dispose()
        }

        if ($statusCode -ge 500) {
            throw "The application returned HTTP $statusCode while starting."
        }

        return ($statusCode -ge 200 -and $statusCode -lt 400)
    } catch [System.Net.WebException] {
        if ($null -ne $_.Exception.Response) {
            $statusCode = [int]$_.Exception.Response.StatusCode
            $_.Exception.Response.Dispose()

            if ($statusCode -ge 500) {
                throw "The application returned HTTP $statusCode while starting."
            }
        }

        return $false
    }
}

function Stop-ServerProcess {
    param([System.Diagnostics.Process]$Process)

    if ($null -ne $Process) {
        $Process.Refresh()

        if (-not $Process.HasExited) {
            Stop-Process -Id $Process.Id -Force -ErrorAction Stop
            $Process.WaitForExit()
        }
    }
}

try {
    Set-Location -LiteralPath $applicationRoot

    if (-not [Environment]::Is64BitOperatingSystem) {
        throw 'This portable PHP runtime requires 64-bit Windows.'
    }

    $vcRuntime = Get-InstalledX64VCRuntime

    if (-not $vcRuntime.Installed -or $null -eq $vcRuntime.Version -or $vcRuntime.Version -lt $minimumVCRuntime) {
        $foundVersion = 'not detected'

        if ($null -ne $vcRuntime.Version) {
            $foundVersion = $vcRuntime.Version.ToString()
        }

        Write-Host ''
        Write-Host 'DailyWorks cannot start because its required Microsoft runtime is missing or too old.' -ForegroundColor Red
        Write-Host "Required: Microsoft Visual C++ Redistributable (x64), version $minimumVCRuntime or newer."
        Write-Host "Detected: $foundVersion"
        Write-Host 'Install the latest supported x64 version from Microsoft, then run Start.bat again:'
        Write-Host 'https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist'
        Write-Host 'No installer is included, and this launcher will not download or install dependencies.'
        Read-Host 'Press Enter to close'
        exit 1
    }

    foreach ($requiredPath in @($phpExecutable, $phpIni, $databasePath, $serverRouter)) {
        if (-not (Test-Path -LiteralPath $requiredPath -PathType Leaf)) {
            throw "Required portable application file is missing: $requiredPath"
        }
    }

    $storageDirectories = @(
        (Join-Path $storagePath 'framework\cache\data'),
        (Join-Path $storagePath 'framework\cache\locks'),
        (Join-Path $storagePath 'framework\sessions'),
        (Join-Path $storagePath 'framework\views'),
        (Join-Path $storagePath 'framework\tmp'),
        (Join-Path $storagePath 'logs'),
        (Join-Path $storagePath 'app\private'),
        $publicStorageTarget
    )

    foreach ($directory in $storageDirectories) {
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
    }

    $temporaryDirectory = Join-Path $storagePath 'framework\tmp'
    $writeProbe = Join-Path $temporaryDirectory ('.write-check-' + [Guid]::NewGuid().ToString('N'))
    [System.IO.File]::WriteAllText($writeProbe, 'ok')
    [System.IO.File]::Delete($writeProbe)

    $createdPublicStorageLink = Ensure-PublicStorageLink -LinkPath $publicStorageLink -TargetPath $publicStorageTarget

    $env:PHPRC = $phpDirectory
    $env:PHP_INI_SCAN_DIR = ''
    $env:PATH = "$phpDirectory;$env:SystemRoot\System32;$env:SystemRoot"
    $env:TEMP = $temporaryDirectory
    $env:TMP = $temporaryDirectory
    $env:TMPDIR = $temporaryDirectory
    $env:APP_ENV = 'production'
    $env:APP_DEBUG = 'false'
    $env:APP_URL = 'http://127.0.0.1:8000'
    $env:APP_KEY = $null
    $env:APP_CONFIG_CACHE = $null
    $env:APP_SERVICES_CACHE = $null
    $env:APP_PACKAGES_CACHE = $null
    $env:APP_ROUTES_CACHE = $null
    $env:DB_CONNECTION = 'sqlite'
    $env:DB_DATABASE = $databasePath
    $env:DB_URL = $null
    $env:CACHE_STORE = 'file'
    $env:SESSION_DRIVER = 'file'
    $env:QUEUE_CONNECTION = 'sync'
    $env:PHP_CLI_SERVER_WORKERS = $null

    $probeCode = 'echo PHP_VERSION, chr(124), PHP_INT_SIZE * 8, chr(124), PHP_BINARY, chr(124), php_ini_loaded_file(), chr(124), implode(chr(44), get_loaded_extensions()), chr(124), implode(chr(44), PDO::getAvailableDrivers());'
    $probeOutput = (& $phpExecutable -r $probeCode | Out-String).Trim()

    if ($LASTEXITCODE -ne 0) {
        throw 'The bundled PHP executable failed its startup check. Confirm the required x64 Visual C++ runtime is installed.'
    }

    $probeFields = $probeOutput -split '\|', 6

    if ($probeFields.Count -ne 6) {
        throw 'The bundled PHP executable returned incomplete runtime information.'
    }

    if ($probeFields[0] -ne '8.5.12' -or $probeFields[1] -ne '64') {
        throw "Unexpected bundled PHP version or architecture: PHP $($probeFields[0]), $($probeFields[1])-bit."
    }

    if ([System.IO.Path]::GetFullPath($probeFields[2]) -ne [System.IO.Path]::GetFullPath($phpExecutable)) {
        throw "PHP resolved to an unexpected executable: $($probeFields[2])"
    }

    if ([System.IO.Path]::GetFullPath($probeFields[3]) -ne [System.IO.Path]::GetFullPath($phpIni)) {
        throw "PHP loaded an unexpected configuration file: $($probeFields[3])"
    }

    $loadedExtensions = $probeFields[4] -split ','
    $requiredExtensions = @(
        'ctype',
        'curl',
        'dom',
        'fileinfo',
        'filter',
        'hash',
        'libxml',
        'mbstring',
        'openssl',
        'PDO',
        'pdo_sqlite',
        'session',
        'simplexml',
        'sqlite3',
        'tokenizer',
        'xml',
        'xmlreader',
        'xmlwriter'
    )
    $missingExtensions = @($requiredExtensions | Where-Object { $loadedExtensions -notcontains $_ })

    if ($missingExtensions.Count -gt 0) {
        throw "Required bundled PHP extensions are not enabled: $($missingExtensions -join ', ')."
    }

    if (($probeFields[5] -split ',') -notcontains 'sqlite') {
        throw 'The bundled PDO SQLite driver is not available.'
    }

    $baseUrl = 'http://127.0.0.1'
    $routerArguments = '"{0}"' -f $serverRouter
    $serverStarted = $false

    foreach ($port in 8000..8010) {
        if (-not (Test-TcpPortAvailable -Port $port)) {
            continue
        }

        $env:APP_URL = "$baseUrl`:$port"
        $serverArguments = '-S 127.0.0.1:{0} -t "{1}" {2}' -f $port, $publicPath, $routerArguments

        try {
            $serverProcess = Start-Process `
                -FilePath $phpExecutable `
                -ArgumentList $serverArguments `
                -WorkingDirectory $applicationRoot `
                -NoNewWindow `
                -PassThru
        } catch {
            continue
        }

        $startupDeadline = [DateTime]::UtcNow.AddSeconds(25)
        $applicationReady = $false

        while ([DateTime]::UtcNow -lt $startupDeadline) {
            $serverProcess.Refresh()

            if ($serverProcess.HasExited) {
                $serverProcess = $null
                break
            }

            if (Test-LocalApplicationResponse -Url "$baseUrl`:$port/") {
                $applicationReady = $true
                break
            }

            Start-Sleep -Milliseconds 300
        }

        if ($applicationReady) {
            $serverStarted = $true
            break
        }

        if ($null -ne $serverProcess -and -not $serverProcess.HasExited) {
            throw "The application did not become ready on 127.0.0.1:$port within 25 seconds."
        }
    }

    if (-not $serverStarted) {
        throw 'Could not start DailyWorks on ports 8000 through 8010. Close the program using the occupied port and try again.'
    }

    $applicationUrl = "$baseUrl`:$port/"
    Write-Host ''
    Write-Host "DailyWorks is ready at $applicationUrl" -ForegroundColor Green
    Write-Host 'The server is bound to 127.0.0.1 only.'

    try {
        Start-Process -FilePath $applicationUrl
    } catch {
        Write-Warning "The server is ready, but Windows could not open the default browser. Open $applicationUrl manually."
    }

    Read-Host 'Press Enter in this window to stop DailyWorks'
    Stop-ServerProcess -Process $serverProcess
    $serverProcess = $null
    Write-Host 'DailyWorks has stopped.'
} catch {
    Write-Host ''
    Write-Host "DailyWorks could not start: $($_.Exception.Message)" -ForegroundColor Red
    Read-Host 'Press Enter to close'
    exit 1
} finally {
    Stop-ServerProcess -Process $serverProcess

    if ($createdPublicStorageLink) {
        try {
            $linkItem = Get-Item -LiteralPath $publicStorageLink -Force -ErrorAction SilentlyContinue

            if (
                $null -ne $linkItem -and
                ($linkItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0 -and
                (Test-PublicStorageTarget -LinkPath $publicStorageLink -TargetPath $publicStorageTarget)
            ) {
                [System.IO.Directory]::Delete($publicStorageLink, $false)
            }
        } catch {
            Write-Warning "Could not remove the temporary public-storage link: $($_.Exception.Message)"
        }
    }
}
