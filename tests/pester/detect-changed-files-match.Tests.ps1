BeforeAll {
    $ScriptsDir = Join-Path $PSScriptRoot "..\..\scripts\powershell"
    $Script = Join-Path $ScriptsDir "detect-changed-files.ps1"

    function New-TempDir {
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ([System.IO.Path]::GetRandomFileName())
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        return $tmp
    }

    function Initialize-GitRepo {
        param([string]$Dir)
        Push-Location $Dir
        git init --quiet -b main
        git config user.email "test@example.com"
        git config user.name "Test"
        New-Item -ItemType File -Path ".gitkeep" -Force | Out-Null
        git add .
        git commit --quiet -m "Initial commit"
        Pop-Location
    }

    # Stage a file (creating parent dirs) so it appears as a changed file.
    function Add-StagedFile {
        param([string]$Path)
        $full = Join-Path (Get-Location) $Path
        $dir = Split-Path -Parent $full
        if ($dir -and -not (Test-Path $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        "content" | Set-Content $full
        git add -- $Path
    }

    # Invoke the script with -Json and an array of "<aspect>:<glob>" match specs,
    # passing them via -Command so the [string[]] parameter binds reliably.
    function Invoke-WithMatch {
        param([string[]]$Specs)
        $literal = ($Specs | ForEach-Object { "'" + $_ + "'" }) -join ','
        $cmd = "& '$Script' -Json -Match $literal"
        $out = & pwsh -NoProfile -Command $cmd 2>&1
        return @{ Output = ($out -join "`n"); Exit = $LASTEXITCODE }
    }
}

Describe "detect-changed-files.ps1 -Match" {

    # ──────────────────────────────────────────────
    # Argument validation
    # ──────────────────────────────────────────────

    Describe "Argument validation" {
        It "fails when -Match has no colon" {
            $result = & pwsh -NoProfile -File $Script -Match "noColon" 2>&1
            $LASTEXITCODE | Should -Be 1
            ($result -join "`n") | Should -Match "<aspect>:<glob>"
        }

        It "fails when -Match has an empty aspect" {
            $result = & pwsh -NoProfile -File $Script -Match ":**/*.sql" 2>&1
            $LASTEXITCODE | Should -Be 1
            ($result -join "`n") | Should -Match "<aspect>:<glob>"
        }
    }

    # ──────────────────────────────────────────────
    # Backward compatibility
    # ──────────────────────────────────────────────

    Describe "Backward compatibility" {
        It "omits applicable_aspects when no -Match is given" {
            $tmp = New-TempDir
            try {
                Initialize-GitRepo -Dir $tmp
                Push-Location $tmp
                Add-StagedFile "src/app.js"

                $result = & pwsh -NoProfile -File $Script -Json 2>&1
                $LASTEXITCODE | Should -Be 0
                $json = $result | ConvertFrom-Json
                $json.PSObject.Properties.Name | Should -Not -Contain "applicable_aspects"
            } finally {
                Pop-Location
                Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
            }
        }
    }

    # ──────────────────────────────────────────────
    # Glob matching
    # ──────────────────────────────────────────────

    Describe "Glob matching" {
        It "matches a glob-scoped aspect (sql files)" {
            $tmp = New-TempDir
            try {
                Initialize-GitRepo -Dir $tmp
                Push-Location $tmp
                Add-StagedFile "db/migrations/001_init.sql"

                $r = Invoke-WithMatch -Specs @("database:**/*.sql")
                $r.Exit | Should -Be 0
                $json = $r.Output | ConvertFrom-Json
                $json.applicable_aspects.database | Should -BeTrue
            } finally {
                Pop-Location
                Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
            }
        }

        It "reports false for a non-matching aspect" {
            $tmp = New-TempDir
            try {
                Initialize-GitRepo -Dir $tmp
                Push-Location $tmp
                Add-StagedFile "db/migrations/001_init.sql"

                $r = Invoke-WithMatch -Specs @("frontend:src/**")
                $r.Exit | Should -Be 0
                $json = $r.Output | ConvertFrom-Json
                $json.applicable_aspects.frontend | Should -BeFalse
            } finally {
                Pop-Location
                Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
            }
        }

        It "evaluates multiple aspects independently in one call" {
            $tmp = New-TempDir
            try {
                Initialize-GitRepo -Dir $tmp
                Push-Location $tmp
                Add-StagedFile "db/migrations/001_init.sql"
                Add-StagedFile "src/components/App.tsx"
                Add-StagedFile "README.md"

                $r = Invoke-WithMatch -Specs @(
                    "database:**/*.sql",
                    "frontend:src/**",
                    "docs:**/*.md",
                    "go:**/*.go"
                )
                $r.Exit | Should -Be 0
                $json = $r.Output | ConvertFrom-Json
                $json.applicable_aspects.database | Should -BeTrue
                $json.applicable_aspects.frontend | Should -BeTrue
                $json.applicable_aspects.docs     | Should -BeTrue
                $json.applicable_aspects.go       | Should -BeFalse
            } finally {
                Pop-Location
                Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
            }
        }

        It "ORs multiple globs for the same aspect" {
            $tmp = New-TempDir
            try {
                Initialize-GitRepo -Dir $tmp
                Push-Location $tmp
                Add-StagedFile "schema/migrations/v1.txt"

                $r = Invoke-WithMatch -Specs @(
                    "database:**/*.sql",
                    "database:**/migrations/**"
                )
                $r.Exit | Should -Be 0
                $json = $r.Output | ConvertFrom-Json
                $json.applicable_aspects.database | Should -BeTrue
            } finally {
                Pop-Location
                Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
            }
        }

        It "single-star does not cross path separators" {
            $tmp = New-TempDir
            try {
                Initialize-GitRepo -Dir $tmp
                Push-Location $tmp
                Add-StagedFile "src/sub/app.js"

                $r = Invoke-WithMatch -Specs @("shallow:src/*.js")
                $r.Exit | Should -Be 0
                $json = $r.Output | ConvertFrom-Json
                $json.applicable_aspects.shallow | Should -BeFalse
            } finally {
                Pop-Location
                Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
            }
        }

        It "double-star prefix matches files at repository root" {
            $tmp = New-TempDir
            try {
                Initialize-GitRepo -Dir $tmp
                Push-Location $tmp
                Add-StagedFile "queries.sql"

                $r = Invoke-WithMatch -Specs @("database:**/*.sql")
                $r.Exit | Should -Be 0
                $json = $r.Output | ConvertFrom-Json
                $json.applicable_aspects.database | Should -BeTrue
            } finally {
                Pop-Location
                Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
            }
        }

        It "treats a dot in the glob literally" {
            $tmp = New-TempDir
            try {
                Initialize-GitRepo -Dir $tmp
                Push-Location $tmp
                Add-StagedFile "axb"

                $r = Invoke-WithMatch -Specs @("literal:a.b")
                $r.Exit | Should -Be 0
                $json = $r.Output | ConvertFrom-Json
                $json.applicable_aspects.literal | Should -BeFalse
            } finally {
                Pop-Location
                Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
            }
        }
    }

    # ──────────────────────────────────────────────
    # No changes (exit 2) still reports aspects (all false)
    # ──────────────────────────────────────────────

    Describe "No changes" {
        It "reports all aspects false with applicable_aspects key" {
            $tmp = New-TempDir
            try {
                Initialize-GitRepo -Dir $tmp
                Push-Location $tmp

                $r = Invoke-WithMatch -Specs @("database:**/*.sql")
                $r.Exit | Should -Be 2
                $json = $r.Output | ConvertFrom-Json
                $json.applicable_aspects.database | Should -BeFalse
            } finally {
                Pop-Location
                Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
            }
        }
    }
}
