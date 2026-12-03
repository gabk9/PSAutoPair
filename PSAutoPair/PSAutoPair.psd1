@{
    RootModule           = 'PSAutoPair.psm1'
    ModuleVersion        = '1.1.0'
    GUID                 = 'b5c1f3a2-7d4e-4c8a-9f61-2e3a8d5b7c10'
    Author               = 'Gabriel Oliveira Miranda'
    Copyright            = '(c) 2026 Gabriel Oliveira Miranda. MIT License.'
    Description          = 'zsh-autopair-like auto-pairing of brackets and quotes for PSReadLine, safe for pasting multi-line code blocks.'
    PowerShellVersion    = '5.1'
    CompatiblePSEditions = @('Desktop', 'Core')
    FunctionsToExport    = @('Enable-AutoPair', 'Disable-AutoPair')
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @()
    PrivateData          = @{
        PSData = @{
            Tags       = @('PSReadLine', 'autopair', 'zsh', 'brackets', 'quotes', 'paste', 'PSEdition_Core', 'PSEdition_Desktop')
            LicenseUri = 'https://github.com/gabk9/PSAutoPair/blob/main/LICENSE'
            ProjectUri = 'https://github.com/gabk9/PSAutoPair'
        }
    }
}
