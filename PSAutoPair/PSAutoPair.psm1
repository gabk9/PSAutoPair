# PSAutoPair - zsh-autopair-like behaviour for PSReadLine.
#
# Paste awareness uses three layers (any one of them is enough):
#   1. [Console]::KeyAvailable          - more input waiting in the console
#   2. PSReadLine's internal key queue  - read through reflection
#   3. Clipboard prefix match           - what is in the buffer right before
#                                         the typed char equals the beginning
#                                         of the clipboard, and more clipboard
#                                         text still follows
# While pasting: openers/quotes are inserted literally (no auto-closing) and
# Enter inserts a newline at the cursor instead of executing the line.
#
# Debug: set $env:PSAUTOPAIR_DEBUG = 1 and look at <temp>\psautopair.log

$script:Pairs = @{
    '(' = ')'
    '[' = ']'
    '{' = '}'
    '"' = '"'
    "'" = "'"
}

$script:Enabled   = $false
$script:Saved     = @{}
$script:Clock     = [System.Diagnostics.Stopwatch]::StartNew()
$script:ClipText  = ''
$script:ClipLast  = -100000
$script:QueueField     = $null
$script:SingletonField = $null

# ------------------------------------------------------------------
# Buffer helpers
# ------------------------------------------------------------------
function Get-BufferState {
    $line = $null
    $cursor = $null
    [Microsoft.PowerShell.PSConsoleReadLine]::GetBufferState([ref]$line, [ref]$cursor)
    [pscustomobject]@{ Line = [string]$line; Cursor = [int]$cursor }
}

function Get-SelectionRange {
    $start = $null
    $length = $null
    [Microsoft.PowerShell.PSConsoleReadLine]::GetSelectionState([ref]$start, [ref]$length)
    if ($null -ne $start -and $start -ne -1 -and $length -gt 0) {
        [pscustomobject]@{ Start = [int]$start; Length = [int]$length }
    }
}

function Get-CharAt {
    param([string]$Text, [int]$Index)
    if ($Index -ge 0 -and $Index -lt $Text.Length) { $Text[$Index] } else { [char]0 }
}

function Test-PairBoundary {
    param([char]$Char)
    [char]::IsWhiteSpace($Char) -or (')]};,|'.IndexOf($Char) -ge 0)
}

# Returns @(unmatchedOpenersLeftOfCursor, unmatchedClosersRightOfCursor)
function Get-BracketBalance {
    param([string]$Text, [int]$Cursor, [char]$Open, [char]$Close)

    $depth = 0
    for ($i = 0; $i -lt $Cursor; $i++) {
        $c = $Text[$i]
        if ($c -eq $Open) { $depth++ }
        elseif ($c -eq $Close -and $depth -gt 0) { $depth-- }
    }
    $left = $depth

    $depth = 0
    $right = 0
    for ($i = $Cursor; $i -lt $Text.Length; $i++) {
        $c = $Text[$i]
        if ($c -eq $Open) { $depth++ }
        elseif ($c -eq $Close) {
            if ($depth -gt 0) { $depth-- } else { $right++ }
        }
    }
    , @($left, $right)
}

# Returns the quote char of the string the cursor is inside of, or [char]0.
function Get-QuoteState {
    param([string]$Text, [int]$Cursor)

    $state = [char]0
    for ($i = 0; $i -lt $Cursor; $i++) {
        $c = $Text[$i]
        if ($state -eq [char]0) {
            if ($c -eq '"' -or $c -eq "'") { $state = $c }
            elseif ($c -eq '`') { $i++ }
        }
        elseif ($state -eq [char]'"') {
            if ($c -eq '`') { $i++ }
            elseif ($c -eq '"') { $state = [char]0 }
        }
        else {
            if ($c -eq "'") { $state = [char]0 }
        }
    }
    $state
}

function Invoke-Surround {
    param([char]$Open, [char]$Close, $Buffer, $Selection)
    $text = $Buffer.Line.Substring($Selection.Start, $Selection.Length)
    [Microsoft.PowerShell.PSConsoleReadLine]::Replace($Selection.Start, $Selection.Length, "$Open$text$Close")
    [Microsoft.PowerShell.PSConsoleReadLine]::SetCursorPosition($Selection.Start + $Selection.Length + 2)
}

# ------------------------------------------------------------------
# Paste detection
# ------------------------------------------------------------------
function Get-PendingQueueCount {
    # Number of keys PSReadLine already pulled from the console but has not
    # processed yet. -1 when it cannot be read.
    try {
        if ($null -eq $script:QueueField) {
            $type = [Microsoft.PowerShell.PSConsoleReadLine]
            $script:SingletonField = $type.GetField('_singleton', [System.Reflection.BindingFlags]'NonPublic,Static')
            $field = $type.GetField('_queuedKeys', [System.Reflection.BindingFlags]'NonPublic,Instance')
            if ($field) { $script:QueueField = $field } else { $script:QueueField = $false }
        }
        if ($script:QueueField -and $script:SingletonField) {
            $instance = $script:SingletonField.GetValue($null)
            return [int]$script:QueueField.GetValue($instance).Count
        }
    }
    catch { }
    return -1
}

function Get-ClipboardText {
    $now = $script:Clock.ElapsedMilliseconds
    # Re-read the clipboard only when a new burst of keys starts.
    if (($now - $script:ClipLast) -gt 400) {
        $text = $null
        try { $text = Get-Clipboard -Raw -ErrorAction Stop } catch { }
        if ($null -eq $text) { $text = '' }
        $script:ClipText = (([string]$text) -replace "`r`n", "`n") -replace "`r", "`n"
    }
    $script:ClipLast = $now
    $script:ClipText
}

function Test-ClipboardPrefix {
    # True when (Before + Char) ends with the first k chars of the clipboard,
    # the k-th of which is Char, and the clipboard still has text after it.
    param([string]$Before, [string]$Char)

    $clip = Get-ClipboardText
    if ($clip.Length -lt 2) { return $false }

    $typed = $Before + $Char
    $j = $clip.IndexOf($Char, [System.StringComparison]::Ordinal)
    while ($j -ge 0 -and $j -lt ($clip.Length - 1)) {
        $k = $j + 1
        if ($k -gt $typed.Length) { break }
        if ([string]::CompareOrdinal($typed, $typed.Length - $k, $clip, 0, $k) -eq 0) { return $true }
        $j = $clip.IndexOf($Char, $j + 1, [System.StringComparison]::Ordinal)
    }
    return $false
}

function Write-AutoPairLog {
    param([string]$Message)
    try {
        $path = Join-Path ([System.IO.Path]::GetTempPath()) 'psautopair.log'
        $stamp = [DateTime]::Now.ToString('HH:mm:ss.fff')
        [System.IO.File]::AppendAllText($path, "$stamp $Message`n")
    }
    catch { }
}

function Test-Pasting {
    param([string]$Before, [string]$Char)

    $keyAvailable = $false
    try { $keyAvailable = [Console]::KeyAvailable } catch { }

    $queued = Get-PendingQueueCount

    $clipHit = $false
    if (-not $keyAvailable -and $queued -le 0) {
        $clipHit = Test-ClipboardPrefix $Before $Char
    }

    $result = ($keyAvailable -or $queued -gt 0 -or $clipHit)

    if ($env:PSAUTOPAIR_DEBUG) {
        $code = [int][char]$Char[0]
        Write-AutoPairLog "char=$code keyAvailable=$keyAvailable queued=$queued clipboard=$clipHit => pasting=$result"
    }
    $result
}

# ------------------------------------------------------------------
# Handlers
# ------------------------------------------------------------------
function Invoke-AutoPairOpen {
    param([char]$Open, [char]$Close)

    $s = Get-BufferState

    $sel = Get-SelectionRange
    if ($sel) {
        Invoke-Surround -Open $Open -Close $Close -Buffer $s -Selection $sel
        return
    }

    # Pasting: insert exactly what was pasted.
    if (Test-Pasting $s.Line.Substring(0, $s.Cursor) ([string]$Open)) {
        [Microsoft.PowerShell.PSConsoleReadLine]::Insert([string]$Open)
        return
    }

    # Only pair before whitespace, a closer or the end of the line.
    $next = Get-CharAt $s.Line $s.Cursor
    if ($next -ne [char]0 -and -not (Test-PairBoundary $next)) {
        [Microsoft.PowerShell.PSConsoleReadLine]::Insert([string]$Open)
        return
    }

    # A closer to the right already covers this opener: do not add another.
    $b = Get-BracketBalance $s.Line $s.Cursor $Open $Close
    if ($b[1] -gt $b[0]) {
        [Microsoft.PowerShell.PSConsoleReadLine]::Insert([string]$Open)
        return
    }

    [Microsoft.PowerShell.PSConsoleReadLine]::Insert("$Open$Close")
    [Microsoft.PowerShell.PSConsoleReadLine]::BackwardChar()
}

function Invoke-AutoPairClose {
    param([char]$Open, [char]$Close)

    $s = Get-BufferState
    $next = Get-CharAt $s.Line $s.Cursor

    if ($next -eq $Close) {
        $b = Get-BracketBalance $s.Line $s.Cursor $Open $Close
        # Skip only if the closer on the right belongs to an opener on the left.
        if ($b[0] -ge 1 -and $b[0] -le $b[1]) {
            [Microsoft.PowerShell.PSConsoleReadLine]::ForwardChar()
            return
        }
    }

    [Microsoft.PowerShell.PSConsoleReadLine]::Insert([string]$Close)
}

function Invoke-AutoPairQuote {
    param([char]$Quote)

    $s = Get-BufferState

    $sel = Get-SelectionRange
    if ($sel) {
        Invoke-Surround -Open $Quote -Close $Quote -Buffer $s -Selection $sel
        return
    }

    $next    = Get-CharAt $s.Line $s.Cursor
    $pasting = Test-Pasting $s.Line.Substring(0, $s.Cursor) ([string]$Quote)

    # Fast path while pasting: do not rescan the whole buffer for every quote.
    if ($pasting -and $next -ne $Quote) {
        [Microsoft.PowerShell.PSConsoleReadLine]::Insert([string]$Quote)
        return
    }

    $prev  = Get-CharAt $s.Line ($s.Cursor - 1)
    $state = Get-QuoteState $s.Line $s.Cursor

    # Inside a string of the same kind: this quote closes it.
    if ($state -eq $Quote) {
        if ($next -eq $Quote) {
            [Microsoft.PowerShell.PSConsoleReadLine]::ForwardChar()
        }
        else {
            [Microsoft.PowerShell.PSConsoleReadLine]::Insert([string]$Quote)
        }
        return
    }

    # Inside a string of the other kind (e.g. an apostrophe inside "...").
    if ($state -ne [char]0) {
        [Microsoft.PowerShell.PSConsoleReadLine]::Insert([string]$Quote)
        return
    }

    $literal = $false
    if ($pasting) { $literal = $true }                                                          # pasting
    elseif ($prev -eq $Quote) { $literal = $true }                                              # "" -> """
    elseif ($Quote -eq "'" -and ([char]::IsLetterOrDigit($prev) -or $prev -eq '_')) {
        $literal = $true                                                                        # don't
    }
    elseif ($next -ne [char]0 -and -not (Test-PairBoundary $next)) {
        $literal = $true                                                                        # text to the right
    }

    if ($literal) {
        [Microsoft.PowerShell.PSConsoleReadLine]::Insert([string]$Quote)
        return
    }

    [Microsoft.PowerShell.PSConsoleReadLine]::Insert("$Quote$Quote")
    [Microsoft.PowerShell.PSConsoleReadLine]::BackwardChar()
}

function Invoke-AutoPairBackspace {
    if (-not (Get-SelectionRange)) {
        $s = Get-BufferState
        if ($s.Cursor -gt 0 -and $s.Cursor -lt $s.Line.Length) {
            $left  = [string]$s.Line[$s.Cursor - 1]
            $right = [string]$s.Line[$s.Cursor]

            if ($script:Pairs.ContainsKey($left) -and $script:Pairs[$left] -eq $right) {
                $isPair = $true
                if ($left -eq '"' -or $left -eq "'") {
                    # Only remove a quote pair if the left quote opened a string.
                    $isPair = (Get-QuoteState $s.Line ($s.Cursor - 1)) -eq [char]0
                }
                if ($isPair) {
                    [Microsoft.PowerShell.PSConsoleReadLine]::BackwardDeleteChar()
                    [Microsoft.PowerShell.PSConsoleReadLine]::DeleteChar()
                    return
                }
            }
        }
    }
    [Microsoft.PowerShell.PSConsoleReadLine]::BackwardDeleteChar()
}

function Invoke-AutoPairEnter {
    $s = Get-BufferState

    # In the middle of a paste: keep the line break in the buffer, at the
    # cursor, instead of executing the partial text.
    if (Test-Pasting $s.Line.Substring(0, $s.Cursor) "`n") {
        [Microsoft.PowerShell.PSConsoleReadLine]::Insert("`n")
        return
    }

    [Microsoft.PowerShell.PSConsoleReadLine]::AcceptLine()
}

# ------------------------------------------------------------------
# Key bindings
# ------------------------------------------------------------------
$script:Bindings = @(
    @{ Key = '(';         Default = 'SelfInsert';         Handler = { Invoke-AutoPairOpen '(' ')' } }
    @{ Key = '[';         Default = 'SelfInsert';         Handler = { Invoke-AutoPairOpen '[' ']' } }
    @{ Key = '{';         Default = 'SelfInsert';         Handler = { Invoke-AutoPairOpen '{' '}' } }
    @{ Key = '"';         Default = 'SelfInsert';         Handler = { Invoke-AutoPairQuote '"' } }
    @{ Key = "'";         Default = 'SelfInsert';         Handler = { Invoke-AutoPairQuote "'" } }
    @{ Key = ')';         Default = 'SelfInsert';         Handler = { Invoke-AutoPairClose '(' ')' } }
    @{ Key = ']';         Default = 'SelfInsert';         Handler = { Invoke-AutoPairClose '[' ']' } }
    @{ Key = '}';         Default = 'SelfInsert';         Handler = { Invoke-AutoPairClose '{' '}' } }
    @{ Key = 'Backspace'; Default = 'BackwardDeleteChar'; Handler = { Invoke-AutoPairBackspace } }
    @{ Key = 'Enter';     Default = 'AcceptLine';         Handler = { Invoke-AutoPairEnter } }
)

function Enable-AutoPair {
    <#
    .SYNOPSIS
        Enables smart auto-pairing of brackets and quotes in PSReadLine.
    .DESCRIPTION
        Binds the keys ( [ { " ' ) ] } Backspace and Enter. Previous bindings are
        remembered and restored by Disable-AutoPair (or Remove-Module).
    #>
    [CmdletBinding()]
    param()

    if ($script:Enabled) { return }

    if (-not (Get-Module -Name PSReadLine)) {
        Import-Module PSReadLine -ErrorAction Stop
    }

    $bound = @{}
    foreach ($h in (Get-PSReadLineKeyHandler -Bound)) { $bound[$h.Key] = $h }

    foreach ($b in $script:Bindings) {
        $prev = $bound[$b.Key]
        if ($prev -and $prev.Function -notin 'ScriptBlock', 'AutoPair') {
            $script:Saved[$b.Key] = $prev.Function
        }
        else {
            $script:Saved[$b.Key] = $b.Default
        }

        Set-PSReadLineKeyHandler -Key $b.Key `
            -BriefDescription 'AutoPair' `
            -LongDescription 'PSAutoPair smart handler' `
            -ScriptBlock $b.Handler
    }

    $script:Enabled = $true
}

function Disable-AutoPair {
    <#
    .SYNOPSIS
        Disables PSAutoPair and restores the previous PSReadLine key bindings.
    #>
    [CmdletBinding()]
    param()

    if (-not $script:Enabled) { return }

    foreach ($b in $script:Bindings) {
        try {
            Set-PSReadLineKeyHandler -Key $b.Key -Function $script:Saved[$b.Key] -ErrorAction Stop
        }
        catch {
            Set-PSReadLineKeyHandler -Key $b.Key -Function $b.Default
        }
    }

    $script:Saved = @{}
    $script:Enabled = $false
}

# Restore the original key bindings when the module is removed.
$ExecutionContext.SessionState.Module.OnRemove = { Disable-AutoPair }

try {
    Enable-AutoPair
}
catch {
    Write-Warning "PSAutoPair could not enable itself: $($_.Exception.Message)"
}

Export-ModuleMember -Function Enable-AutoPair, Disable-AutoPair
