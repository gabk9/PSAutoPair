<div align="center">
	<h1>PSAutoPair</h1>
</div>

<div align="center">
	<i>zsh-autopair for PowerShell: smart brackets and quotes that survive pasting</i>
</div>


**PSAutoPair** is a PowerShell module that brings the behavior of [zsh-autopair](https://github.com/hlissner/zsh-autopair) to PSReadLine: brackets and quotes are closed automatically, closing characters are skipped, and Backspace removes empty pairs. Unlike a plain set of key handlers, it detects when you are **pasting** and leaves the pasted text untouched, so multi-line code blocks arrive exactly as copied.

---

## The Problem

Most terminals deliver pasted text to the shell as individual keystrokes, so every pasted `{` triggers the autopair handler. Pasting this:

```powershell
command {
    commands...
}
```

with a naive autopair produces this:

```powershell
command {}
    commands...
}
```

PSAutoPair fixes it by detecting the paste and inserting the text literally.

---

## Supported Platforms

| Platform                     | Status         |
| ---------------------------- | :------------- |
| Windows (PowerShell 7)       | ✅ Supported   |
| Windows PowerShell 5.1       | ⚠️ Untested    |
| Linux                        | ⚠️ Untested    |
| macOS                        | ⚠️ Untested    |

Tested on Windows 11 with PowerShell 7 and Windows Terminal.

---

## Dependencies

### Required

- **PowerShell** 5.1 or newer
- **PSReadLine** 2.0 or newer (already bundled with PowerShell 7 and Windows PowerShell 5.1)

### Optional

- **Git**, to clone the repository
- **Clipboard tool** (Linux only): `xclip` or `wl-clipboard`. Used by one of the paste detection layers; the other layers work without it.

---

### Windows (PowerShell)

```powershell
winget install --id Git.Git -e
winget install --id Microsoft.PowerShell -e
```

---

### Linux (Debian based distros)

```bash
sudo apt update
sudo apt install git xclip
```

--- 

### Linux (Arch based distros)

```bash
sudo pacman -Syu --needed git xclip
```

---

## Installation

### Option 1: Install-Module (local repository)

```powershell
git clone https://github.com/gabk9/PSAutoPair.git
cd PSAutoPair

$repo = "$HOME\PSRepo"
New-Item -ItemType Directory $repo -Force | Out-Null

Register-PSRepository -Name Local -SourceLocation $repo -PublishLocation $repo -InstallationPolicy Trusted
Publish-Module -Path .\PSAutoPair -Repository Local
Install-Module PSAutoPair -Repository Local
```

> `Publish-Module` may ask to install the NuGet provider. Accept it.

---

### Option 2: Copy the module folder

```powershell
git clone https://github.com/gabk9/PSAutoPair.git
cd PSAutoPair

$modules = ($env:PSModulePath -split [IO.Path]::PathSeparator)[0]
New-Item -ItemType Directory $modules -Force | Out-Null
Copy-Item .\PSAutoPair $modules -Recurse -Force
```

---

### Load it in every session

```powershell
if (-not (Test-Path $PROFILE)) { New-Item -ItemType File -Path $PROFILE -Force | Out-Null }
Add-Content $PROFILE "`nImport-Module PSAutoPair"
```

Put the line at the end of your profile, so nothing loaded afterwards overrides the key bindings.

---

### Execution policy

If PowerShell refuses to load the module because it is not signed:

```powershell
Get-ChildItem .\PSAutoPair -Recurse | Unblock-File
Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned
```

---

## Usage

The module enables itself when imported.

```powershell
Import-Module PSAutoPair
```

| Command            | Description                                              |
| ------------------ | -------------------------------------------------------- |
| `Enable-AutoPair`  | Binds the autopair key handlers                          |
| `Disable-AutoPair` | Restores the key bindings you had before the module      |

`Remove-Module PSAutoPair` also restores your previous key bindings.

### Behavior

The cursor is shown as `█`.

| You type                                   | Result                                    |
| ------------------------------------------ | ----------------------------------------- |
| `(` `[` `{` at the end of a line           | `(█)` `[█]` `{█}`                         |
| `(` before whitespace or a closer          | pair is created                           |
| `(` right before other text                | only `(` is inserted                      |
| `)` `]` `}` over an auto-inserted closer   | cursor skips it                           |
| `"` or `'`                                 | `"█"` or `'█'`                            |
| `'` right after a letter (`don█`)          | `don'█`, no pair                          |
| a quote inside a string of the other kind  | inserted literally                        |
| closing quote over an existing quote       | cursor skips it                           |
| Backspace inside an empty pair `(█)`       | removes both characters                   |
| any opener or quote with text selected     | wraps the selection                       |
| anything **pasted**                        | inserted exactly as copied                |

### Key bindings

| Key                      | Handler                 |
| ------------------------ | ----------------------- |
| `(` `[` `{`              | `Invoke-AutoPairOpen`   |
| `"` `'`                  | `Invoke-AutoPairQuote`  |
| `)` `]` `}`              | `Invoke-AutoPairClose`  |
| `Backspace`              | `Invoke-AutoPairBackspace` |
| `Enter`                  | `Invoke-AutoPairEnter`  |

### Uninstall

```powershell
Remove-Module PSAutoPair
Uninstall-Module PSAutoPair
```

Then remove the `Import-Module PSAutoPair` line from your `$PROFILE`. If you used Option 2, delete the `PSAutoPair` folder from your modules directory instead of running `Uninstall-Module`.

---

## How Paste Detection Works

When an opener or a quote is typed, PSAutoPair checks whether text is being pasted. Any of these three layers is enough:

1. **Console input:** `[Console]::KeyAvailable` reports more input waiting.
2. **PSReadLine queue:** keys already read by PSReadLine but not processed yet (read through reflection).
3. **Clipboard prefix:** the text right before the cursor equals the beginning of the clipboard and more clipboard text follows.

While pasting:

- Openers and quotes are inserted literally, without a closing character.
- **Enter** inserts a line break at the cursor instead of executing the partial text. PSReadLine's own `AcceptLine` moves the cursor to the end of the buffer first, which is what breaks pasted blocks when a closer was auto-inserted.
- Closing characters are skipped only if they close an opener on the left (bracket balance), so a pasted `}` is never swallowed.

Pasted text with a final line break is executed by that last Enter, as usual.

---

## Architecture

```
PSAutoPair
│
├── Key bindings
│   ├── ( [ {       → Invoke-AutoPairOpen
│   ├── " '         → Invoke-AutoPairQuote
│   ├── ) ] }       → Invoke-AutoPairClose
│   ├── Backspace   → Invoke-AutoPairBackspace
│   └── Enter       → Invoke-AutoPairEnter
│
├── Paste detection
│   ├── [Console]::KeyAvailable
│   ├── PSReadLine key queue (reflection)
│   └── Clipboard prefix match
│
└── Context analysis
    ├── Bracket balance
    └── Quote state
```

Previous key bindings are saved when the module is enabled and restored when it is disabled or removed.

---

## Debugging

```powershell
$env:PSAUTOPAIR_DEBUG = 1
Import-Module PSAutoPair -Force

# paste something, then:
Get-Content (Join-Path ([IO.Path]::GetTempPath()) 'psautopair.log')
```

Each line shows what every detection layer reported and whether the input was considered a paste. Unset it with `Remove-Item Env:PSAUTOPAIR_DEBUG`; logging on every key press slows typing down.

---

## Performance

Paste detection runs only when one of the bound keys is pressed, and the whole-buffer scans are skipped while pasting. A 300-line paste and a 40-level nested block were pasted with no perceptible delay.

---

## Known Limitations

- Pasted code indented with **tabs** triggers PSReadLine's tab completion.
- `Enter` between `{` and `}` executes the line instead of expanding it into three lines.
- Bracket and quote analysis is approximate: here-strings, comments and brackets inside strings are not fully understood.
- The PSReadLine queue layer relies on reflection over private members and may stop working on future PSReadLine versions. The other two layers keep working.

---

## Future Plans

- [X] Paste-aware autopairing
- [X] Context-aware quotes
- [X] Surround selection
- [ ] Expand `{}` on Enter
- [ ] Literal Tab while pasting
- [ ] Configurable pairs
- [ ] Linux and macOS testing
- [ ] PowerShell Gallery release

---

## License

This project is licensed under the MIT License.

---

## Author

Developed by **Gabriel Oliveira Miranda**.
