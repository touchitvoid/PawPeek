package main

import (
	"bufio"
	"encoding/json"
	"errors"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"syscall"
	"time"
	"unsafe"
)

const updateFiles = `
# Scanners may briefly lock either file even after the old process exits.
function RetryFileAccess([scriptblock]$operation) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        try {
            & $operation
            return
        } catch {
            $code = $_.Exception.GetBaseException().HResult -band 65535
            if ($code -notin 5,32,33,1175,1224 -or $timer.ElapsedMilliseconds -ge 5000) { throw }
            Start-Sleep -Milliseconds 250
        }
    }
}
function CheckPackage($path) {
    if ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $sha -or
        (Get-Content -LiteralPath $path -Stream Zone.Identifier -Raw) -notmatch '(?m)^ZoneId=3\r?$') {
        throw 'packageChanged'
    }
}
function InstallPackage {
    RetryFileAccess {
        if ([IO.File]::Exists($backup) -or (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ne $original) {
            throw 'originalChanged'
        }
        CheckPackage $next
        [IO.File]::Replace($next, $target, $backup)
    }
}
function RestorePackage {
    RetryFileAccess {
        if ((Get-FileHash -LiteralPath $backup -Algorithm SHA256).Hash -ne $original) {
            throw 'backupFailed'
        }
        if ([IO.File]::Exists($target)) {
            if (!$replaced -or (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ne $sha) {
                throw 'targetChanged'
            }
            [IO.File]::Replace($backup, $target, $next)
        } else {
            [IO.File]::Move($backup, $target)
        }
    }
}
`

// Run a fixed command from the system directory. File names never become
// PowerShell code. EOF before permission cancels the handoff.
const replaceAndRestart = updateFiles + `
$ErrorActionPreference = 'Stop'
$target = $env:PAWPEEK_EXE
$next = $env:PAWPEEK_NEXT
$sha = $env:PAWPEEK_SHA
$backup = $next + '.previous'
$replaced = $false
$commit = $false

try {
    if ([Console]::In.ReadLine() -ne 'prepare') { return }
    $messages = ConvertFrom-Json -InputObject $env:PAWPEEK_MESSAGES
    Add-Type -AssemblyName System.Windows.Forms
    $parent = [Diagnostics.Process]::GetProcessById([int]$env:PAWPEEK_PID)
    $null = $parent.Handle
    if ($parent.MainModule.FileName -ne $target) { throw $messages.unknownApp }
    Remove-Item Env:PAWPEEK_EXE,Env:PAWPEEK_NEXT,Env:PAWPEEK_SHA,Env:PAWPEEK_PID,Env:PAWPEEK_MESSAGES
    $original = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash
    RetryFileAccess { CheckPackage $next }
    [Console]::Out.WriteLine('READY')
    [Console]::Out.Flush()
    $mode = [Console]::In.ReadLine()
    if ($mode -notin 'restart','reconnect') { return }
    if ($mode -eq 'reconnect') {
        $launchArgs = [Console]::In.ReadLine()
        if ($launchArgs -notmatch '^--launch-[a-z]+( --launch-[a-z]+)*$') { return }
    }
    $commit = $true
    if (!$parent.WaitForExit(30000)) { throw $messages.stillRunning }
    InstallPackage
    $replaced = $true
    RetryFileAccess { CheckPackage $target }
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $target
    $info.UseShellExecute = $true
    if ($mode -eq 'reconnect') { $info.Arguments = $launchArgs }
    $app = [Diagnostics.Process]::Start($info)
    if (!$app -or $app.WaitForExit(2000)) { throw $messages.startFailed }
    $replaced = $false
    Remove-Item -LiteralPath $backup -ErrorAction SilentlyContinue
} catch {
    $reason = $_.Exception.Message
    if ($commit) {
        if ($reason -in 'packageChanged','originalChanged','backupFailed','targetChanged') {
            $reason = $messages.$reason
        }
        try {
            if ($replaced -or (![IO.File]::Exists($target) -and [IO.File]::Exists($backup))) {
                RestorePackage
                $reason += ' ' + $messages.restored
            }
        } catch {
            $reason += [Environment]::NewLine + $messages.checkBackup + ' ' + $backup
        }
        if ($mode -eq 'reconnect') {
            $reason += [Environment]::NewLine + $messages.reconnect
        } else {
            $reason += [Environment]::NewLine + $messages.reopen
        }
        [void][Windows.Forms.MessageBox]::Show($reason, $messages.title)
    }
} finally {
    Remove-Item -LiteralPath $next -ErrorAction SilentlyContinue
    try { [IO.Directory]::Delete([IO.Path]::GetDirectoryName($next)) } catch {}
}
`

// Stage on the destination volume. A delayed update must not trust a file
// that could have changed in Downloads since the original verification.
func (u *downloadedUpdate) prepare() (io.WriteCloser, error) {
	target, err := os.Executable()
	if err != nil || !fixedDrive(target) || !localExecutable(target) || !strings.EqualFold(filepath.Ext(target), ".exe") {
		return nil, errors.New(tr("请从本机固定目录启动 PawPeek 后再更新。"))
	}
	system := systemDirectory()
	if system == "" {
		return nil, errors.New(tr("无法定位系统更新组件。"))
	}
	src, err := os.Open(u.path)
	if err != nil {
		return nil, err
	}
	defer src.Close()
	dir, err := os.MkdirTemp(filepath.Dir(target), ".pawpeek-update-")
	if err != nil {
		return nil, err
	}
	next, err := u.asset.save(src, dir)
	if err != nil {
		os.Remove(dir)
		return nil, err
	}
	permit, err := u.startHelper(target, next, system)
	if err != nil {
		os.Remove(next)
		os.Remove(dir)
	}
	return permit, err
}

func (u *downloadedUpdate) startHelper(target, next, system string) (io.WriteCloser, error) {
	if err := markDownload(next); err != nil {
		return nil, errors.New(tr("安装目录无法保留 Windows 下载来源标记。"))
	}
	exe := filepath.Join(system, "WindowsPowerShell", "v1.0", "powershell.exe")
	cmd := exec.Command(exe, "-NoLogo", "-NoProfile", "-NonInteractive", "-Command", replaceAndRestart)
	cmd.Dir = system
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	// Pass translations as data, never as part of the PowerShell command.
	messages, _ := json.Marshal(map[string]string{
		"packageChanged":  tr("更新文件或下载来源标记已改变。"),
		"originalChanged": tr("原程序已被替换，更新已取消。"),
		"backupFailed":    tr("原程序备份校验失败。"),
		"targetChanged":   tr("目标文件已改变。"),
		"unknownApp":      tr("无法确认原程序。"),
		"stillRunning":    tr("原程序仍在运行，更新已取消。"),
		"startFailed":     tr("新版未能正常启动。"),
		"restored":        tr("已恢复旧版。"),
		"checkBackup":     tr("无法自动恢复，请检查备份："),
		"reconnect":       tr("请在恢复后从开始菜单的 PawPeek 快捷方式重新打开客户端。"),
		"reopen":          tr("请手动重新打开 PawPeek。"),
		"title":           tr("PawPeek 更新失败"),
	})
	cmd.Env = append(os.Environ(), "PAWPEEK_EXE="+target, "PAWPEEK_NEXT="+next,
		"PAWPEEK_MESSAGES="+string(messages),
		"PAWPEEK_SHA="+strings.TrimPrefix(u.asset.Digest, "sha256:"), "PAWPEEK_PID="+strconv.Itoa(os.Getpid()))
	permit, err := cmd.StdinPipe()
	if err != nil {
		return nil, err
	}
	out, err := cmd.StdoutPipe()
	if err != nil {
		permit.Close()
		return nil, err
	}
	if err = cmd.Start(); err != nil {
		return nil, err
	}
	ready := make(chan bool, 1)
	go func() {
		// Require a successful round trip through both redirected streams
		// before requesting an exit, including on Windows PowerShell 5.1.
		if _, err := io.WriteString(permit, "prepare\n"); err != nil {
			ready <- false
			cmd.Wait()
			return
		}
		line, _ := bufio.NewReader(out).ReadString('\n')
		ready <- strings.TrimSpace(line) == "READY"
		cmd.Wait()
	}()
	select {
	case ok := <-ready:
		if ok {
			return permit, nil
		}
	case <-time.After(20 * time.Second):
	}
	permit.Close()
	return nil, errors.New(tr("未能启动更新助手，请检查系统是否允许使用 Windows PowerShell。"))
}

// Ask only the connected client's visible top-level Electron windows to close.
// WM_CLOSE can be refused or minimize to the tray. Only cmd.Wait permits installation.
func requestClientClose(pid uint32) {
	var window uintptr
	for {
		window, _, _ = user.NewProc("FindWindowExW").Call(0, window, uintptr(unsafe.Pointer(wide("Chrome_WidgetWin_1"))), 0)
		if window == 0 {
			return
		}
		var owner uint32
		user.NewProc("GetWindowThreadProcessId").Call(window, uintptr(unsafe.Pointer(&owner)))
		if owner != pid {
			continue
		}
		visible, _, _ := user.NewProc("IsWindowVisible").Call(window)
		parent, _, _ := user.NewProc("GetWindow").Call(window, 4) // GW_OWNER
		if visible != 0 && parent == 0 {
			user.NewProc("PostMessageW").Call(window, 0x10, 0, 0)
		}
	}
}

func (t *installer) updateClientNames() string {
	var names []string
	for i := range t.clients {
		if c := &t.clients[i]; c.running {
			names = append(names, c.desktop.name)
		}
	}
	return strings.Join(names, ", ")
}

func (t *installer) askUpdate() {
	t.show()
	t.afterExit = false
	message := tr("新版已下载并通过校验。现在重启 PawPeek 完成更新？\n选择「否」可以稍后更新。")
	flags := uintptr(0x124) // MB_YESNO | MB_ICONQUESTION | MB_DEFBUTTON2
	names := t.updateClientNames()
	var confirmed []desktopApp
	for i := range t.clients {
		c := &t.clients[i]
		if !c.running {
			continue
		}
		// A disabled or uninstalled client still owns its pipe until it exits on its own.
		if !c.installed || !c.enabled.Load() {
			confirmed = nil
			break
		}
		confirmed = append(confirmed, c.desktop)
	}
	if len(confirmed) != 0 {
		message = strings.ReplaceAll(tr("新版已下载并通过校验。现在重启并更新？\n\n是：请求正常退出 Codex，更新后重新接入。运行中的任务可能中断。\n否：等你退出 Codex 后自动更新，不重新打开 Codex。\n取消：稍后再决定。"), "Codex", names)
		flags = 0x223 // MB_YESNOCANCEL | MB_ICONQUESTION | MB_DEFBUTTON3
	} else if names != "" {
		message = strings.ReplaceAll(tr("Codex 仍在运行。是否等你退出客户端后自动更新 PawPeek？"), "Codex", names)
	}
	choice, _, _ := user.NewProc("MessageBoxW").Call(t.window, uintptr(unsafe.Pointer(wide(message))),
		uintptr(unsafe.Pointer(wide(tr("PawPeek · 重启并更新")))), flags)
	if len(confirmed) != 0 && choice == 6 {
		t.applyUpdate(confirmed)
		return
	}
	if (len(confirmed) != 0 && choice == 7) || (len(confirmed) == 0 && choice == 6) {
		if !t.anyRunning() {
			t.applyUpdate(nil)
			return
		}
		t.afterExit = true
	}
	t.render()
	t.finishCheck()
}

func (t *installer) applyUpdate(confirmed []desktopApp) {
	t.applying, t.checking, t.manualUpdate = true, true, true
	user.NewProc("EnableWindow").Call(t.window, 0)
	t.render()
	pending := t.pending
	go func() {
		permit, err := pending.prepare()
		t.post(func() {
			if t.pending != pending || !t.applying {
				if permit != nil {
					permit.Close()
				}
				return
			}
			if err != nil {
				t.pending = nil
				t.updateFailed(err)
				return
			}
			t.permit = permit
			if !t.anyRunning() {
				t.restart()
				return
			}
			// Validate the whole set before asking any client to close. Clients
			// that exited during preparation must not be reopened.
			for i := range t.clients {
				c := &t.clients[i]
				if c.running && (!c.installed || !c.enabled.Load() || !slices.Contains(confirmed, c.desktop)) {
					t.updateFailed(errors.New(tr("客户端已重新打开，请稍后重试。")))
					return
				}
			}
			if ok, _, _ := user.NewProc("SetTimer").Call(t.window, exitTimer, 60000, 0); ok == 0 {
				t.updateFailed(errors.New(strings.ReplaceAll(tr("无法等待 Codex 退出。"), "Codex", t.updateClientNames())))
				return
			}
			for i := range t.clients {
				c := &t.clients[i]
				if !c.running {
					continue
				}
				t.reconnect = append(t.reconnect, c.desktop)
				c.closeRequested.Store(true)
				c.refresh()
			}
			t.render()
		})
	}()
}

func (t *installer) clientExitedForUpdate(err error) bool {
	if t.applying {
		if err != nil {
			if t.permit == nil {
				t.pending = nil // Invalidate a preparation still running in the background.
			}
			t.updateFailed(err)
		} else if t.permit != nil && !t.anyRunning() {
			t.restart()
		} else {
			t.render()
		}
		return true
	}
	if t.afterExit {
		if err != nil {
			t.afterExit = false
			setText(t.update, tr("重启并更新"))
		} else if !t.anyRunning() {
			t.afterExit = false
			t.applyUpdate(nil)
			return true
		}
	}
	return false
}

func (t *installer) updateFailed(err error) {
	user.NewProc("KillTimer").Call(t.window, exitTimer)
	message := tr("更新未完成。") + "\n" + updateErrorText(err)
	if t.permit != nil {
		t.permit.Close()
		t.permit = nil
	}
	for i := range t.clients {
		c := &t.clients[i]
		c.closeRequested.Store(false)
		if !c.running && c.installed && slices.Contains(t.reconnect, c.desktop) {
			message += "\n" + desktopText(c.desktop.kind, "请在恢复后从「Codex (PawPeek)」手动打开客户端。")
		}
	}
	t.reconnect = nil
	t.applying = false
	user.NewProc("EnableWindow").Call(t.window, 1)
	t.render()
	t.show()
	showMessage(t.window, message)
	t.finishCheck()
}

func (t *installer) restart() {
	if t.anyRunning() {
		t.updateFailed(errors.New(tr("客户端已重新打开，请稍后重试。")))
		return
	}
	request := "restart\n"
	if len(t.reconnect) != 0 {
		var args []string
		for _, app := range t.reconnect {
			args = append(args, app.launchArg())
		}
		request = "reconnect\n" + strings.Join(args, " ") + "\n"
	}
	if _, err := io.WriteString(t.permit, request); err != nil {
		t.updateFailed(err)
		return
	}
	t.permit.Close()
	t.permit = nil
	user.NewProc("PostQuitMessage").Call(0)
}
