# Sharing Termux command logs with ChatGPT using a private GitHub repository

Tested: 2026-12-27

## Symptoms

Copying long command output from Termux into a chat is tedious. OSC 52 can copy text to the Android clipboard without an extra clipboard app, but large payloads can exceed the terminal or Android clipboard's practical limits. Interrupting a long-running command with Ctrl+C can also lose the captured output if cleanup is not handled.

## Tested environment

- Android 16, Termux 0.119.0-beta.3 (F-Droid build), aarch64
- Bash, Python 3.14 and coreutils
- Android shared-storage access
- GitHub account with a private diagnostics repository
- ChatGPT GitHub integration granted access to that repository

The original implementation was tested on a phone while diagnosing a separate Android TV via wireless ADB; ADB is not required for the logging solution. The accompanying installer generalizes the repository name and has been syntax-checked, but that generalized version has not yet been rerun on Android.

## Diagnosis

An existing Bash function named `cliprun` shadowed a newly installed executable. Check command resolution first:

```bash
type -a cliprun logrun
```

If a stale function is present, remove or rename its definition in the relevant shell startup file after backing up that file, then use `unset -f cliprun` (or `logrun`) and `hash -r` in Bash. Do not remove unrelated startup settings.

An OSC 52 copy can be tested independently:

```bash
printf '\033]52;c;%s\a' "$(printf 'Termux clipboard test' | base64 -w0)"
```

Switch to a text field and paste. The terminal does not receive a reliable confirmation that Android actually accepted the clipboard data. The solution therefore uses a conservative size threshold and always saves a local file.

## Fix

### 1. Prepare Termux

```bash
pkg install python coreutils
termux-setup-storage
```

Grant storage access and verify that `~/storage/downloads` is writable. The installer uses the standard F-Droid Termux paths; other builds or installations may need adjustments.

### 2. Create and authorize a private repository

Create an initialized **private** GitHub repository (for example, named `termux-diagnostics`, with a README and a default branch). Do not use a public repository for diagnostic output.

Create a fine-grained personal access token in GitHub Settings → Developer settings → Personal access tokens → Fine-grained tokens. Restrict its repository access to that one repository. Under repository permissions choose **Contents → Read and write**. The permission category is Contents, not "Read". Choose a reasonable expiration date.

Separately, connect GitHub to ChatGPT and grant its GitHub integration access to the private repository (through the installed GitHub application's repository-access settings as needed). The phone's write token and ChatGPT's read access are separate. Do not send the token to ChatGPT.

### 3. Configure the phone

Run these commands directly in Termux, NOT through either logger. Replace `YOUR_USERNAME` with your GitHub login.

```bash
umask 077
mkdir -p "$HOME/.config/termux-diagnostics"
printf '%s\n' 'YOUR_USERNAME/termux-diagnostics' > "$HOME/.config/termux-diagnostics/repo"
read -rs -p 'Fine-grained GitHub token: ' token
printf '\n'
printf '%s\n' "$token" > "$HOME/.config/termux-diagnostics/token"
chmod 600 "$HOME/.config/termux-diagnostics/token"
unset token
```

The token is stored in Termux's private app storage, not Android's shared Downloads directory.

### 4. Install the scripts

Download and review [termux-diagnostics-install.sh](termux-diagnostics-install.sh) from this documentation repository. If saved in the phone's Downloads directory:

```bash
bash "$HOME/storage/downloads/termux-diagnostics-install.sh"
hash -r
type -a cliprun logrun termux-log-upload
```

The installer backs up any existing executables to timestamped files in `$PREFIX/bin` before replacing them. It does not change shell startup files.

## How it works

| Command | Behavior |
| --- | --- |
| `cliprun command args...` | Streams combined stdout/stderr, saves TXT, and copies Markdown-fenced output for logs up to 4096 bytes; copies a reference for larger logs. |
| `logrun command args...` | Same logging and upload behavior but prints the reference rather than copying it to the clipboard. |
| `cliprun --local command args...` | Never uploads; saves locally and copies the small output or a local file reference. |
| `logrun --local command args...` | Never uploads; saves locally and prints the path. |

Both commands preserve the original command's exit code and save partial output on Ctrl+C (exit 130) or termination (exit 143). Android media scanning is attempted for the saved file. Local logs are always retained at `/sdcard/Download/TermuxLogs/`, including logs that upload successfully.

Logs larger than 4096 bytes can be uploaded automatically as TXT files to `logs/YYYYMMDD/log_*.txt` on the repository's default branch. The uploader checks that the repository is private before uploading. It uses the GitHub contents API directly with a bounded timeout; no local Git checkout is necessary. A successful upload copies a private GitHub file URL, size and exit code. For upload failures, missing or expired tokens, suspected secrets or files larger than 900 KiB, the local filename is retained for manual attachment.

## Verification

Run the following separately:

```bash
cliprun echo "Clipboard and logging test"
cliprun bash -c 'seq 1 5000'
cliprun bash -c 'while true; do date; sleep 1; done'
```

1. The first should paste a Markdown code block with exit code 0.
2. The second should create an oversized log and copy a GitHub file link. Paste that link into ChatGPT and ask it to open the file through the connected GitHub integration, not public web search. Verify that the file includes the last line (5000) and exit code 0.
3. Interrupt the third with Ctrl+C. The saved output should contain the lines produced before interruption, an interruption marker and exit code 130.
4. Test offline or local-only behavior using `cliprun --local bash -c 'seq 1 5000'`. Expect a local path rather than a GitHub URL. Attach manually after reviewing the file.

In the original deployment, short clipboard output, oversized GitHub uploads, Ctrl+C capture, private connector reads, and multiple real diagnostic log transfers were verified successfully. Local fallback logic is included; the generalized installer and all edge cases have not been independently tested on every Termux build or Android version.

## Security and privacy

- Never run token entry, account login, pairing codes, secret-bearing commands or raw credential dumps through either logger, even with `--local`. Command arguments are included in the log.
- The uploader has a basic pattern-based secret check, not a comprehensive secret scanner. Logs can reveal personal information, internal addresses, URLs and credentials not recognized by those patterns. Prefer local-only for sensitive output and review/redact it before sharing.
- Local logs are in shared storage. Uploaded logs persist in Git history, even after deleting the latest file. If you accidentally disclose a credential, revoke or rotate it and address Git history as appropriate.
- Keep the diagnostics repository private; the public guide and private logs should be separate repositories. Never commit the token.
- A private URL alone does not grant ChatGPT access. The GitHub integration must have explicit repository access.
- The 4096-byte cutoff is a conservative implementation choice, not a universal OSC 52 maximum. The upload cap and timeouts are also deliberate limits; use an ordinary manually attached file for larger diagnostics.

## Rollback

Restore the relevant timestamped `cliprun.bak-*`, `logrun.bak-*` and `termux-log-upload.bak-*` files in `$PREFIX/bin`, or remove only the newly installed executables if no originals existed. Inspect backups before restoring. Revoke the fine-grained token in GitHub settings and remove the private token and repo configuration files if no longer needed. Existing local and GitHub log files are not automatically deleted.

## Scope

This provides asynchronous, one-way log transfer. ChatGPT does not gain access to the phone's shell or local filesystem through this repository and cannot automatically see new logs without accessing the connected repository. It is not a remote control channel. The workflow can be used for ordinary Termux commands, ADB diagnostics and other authorized troubleshooting.
