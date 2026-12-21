package main

import (
	"bufio"
	"errors"
	"io"
	"os"
	"os/exec"
	"path/filepath"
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
        throw '更新文件或下载来源标记已改变。'
    }
}
function InstallPackage {
    RetryFileAccess {
        if ([IO.File]::Exists($backup) -or (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ne $original) {
            throw '原程序已被替换，更新已取消。'
        }
        CheckPackage $next
        [IO.File]::Replace($next, $target, $backup)
    }
}
function RestorePackage {
    RetryFileAccess {
        if ((Get-FileHash -LiteralPath $backup -Algorithm SHA256).Hash -ne $original) {
            throw '原程序备份校验失败。'
        }
        if ([IO.File]::Exists($target)) {
            if (!$replaced -or (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ne $sha) {
                throw '目标文件已改变。'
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
    Add-Type -AssemblyName System.Windows.Forms
    $parent = [Diagnostics.Process]::GetProcessById([int]$env:PAWPEEK_PID)
    $null = $parent.Handle
    if ($parent.MainModule.FileName -ne $target) { throw '无法确认原程序。' }
    Remove-Item Env:PAWPEEK_EXE,Env:PAWPEEK_NEXT,Env:PAWPEEK_SHA,Env:PAWPEEK_PID
    $original = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash
    RetryFileAccess { CheckPackage $next }
    [Console]::Out.WriteLine('READY')
    [Console]::Out.Flush()
    $mode = [Console]::In.ReadLine()
    if ($mode -notin 'restart','reconnect') { return }
    $commit = $true
    if (!$parent.WaitForExit(30000)) { throw '原程序仍在运行，更新已取消。' }
    InstallPackage
    $replaced = $true
    RetryFileAccess { CheckPackage $target }
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $target
    $info.UseShellExecute = $true
    if ($mode -eq 'reconnect') { $info.Arguments = '--launch-codex' }
    $app = [Diagnostics.Process]::Start($info)
    if (!$app -or $app.WaitForExit(2000)) { throw '新版未能正常启动。' }
    $replaced = $false
    Remove-Item -LiteralPath $backup -ErrorAction SilentlyContinue
} catch {
    $reason = $_.Exception.Message
    if ($commit) {
        try {
            if ($replaced -or (![IO.File]::Exists($target) -and [IO.File]::Exists($backup))) {
                RestorePackage
                $reason += ' 已恢复旧版。'
            }
        } catch {
            $reason += [Environment]::NewLine + '无法自动恢复，请检查备份：' + $backup
        }
        if ($mode -eq 'reconnect') {
            $reason += [Environment]::NewLine + '请在恢复后从「Codex (PawPeek)」手动打开客户端。'
        } else {
            $reason += [Environment]::NewLine + '请手动重新打开 PawPeek。'
        }
        [void][Windows.Forms.MessageBox]::Show($reason, 'PawPeek 更新失败')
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
		return nil, errors.New("请从本机固定目录启动 PawPeek 后再更新。")
	}
	var system [260]uint16
	n, _, _ := kernel.NewProc("GetSystemDirectoryW").Call(uintptr(unsafe.Pointer(&system[0])), uintptr(len(system)))
	if n == 0 || n >= uintptr(len(system)) {
		return nil, errors.New("无法定位系统更新组件。")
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
	permit, err := u.startHelper(target, next, syscall.UTF16ToString(system[:n]))
	if err != nil {
		os.Remove(next)
		os.Remove(dir)
	}
	return permit, err
}

func (u *downloadedUpdate) startHelper(target, next, system string) (io.WriteCloser, error) {
	if err := markDownload(next); err != nil {
		return nil, errors.New("安装目录无法保留 Windows 下载来源标记。")
	}
	exe := filepath.Join(system, "WindowsPowerShell", "v1.0", "powershell.exe")
	cmd := exec.Command(exe, "-NoLogo", "-NoProfile", "-NonInteractive", "-Command", replaceAndRestart)
	cmd.Dir = system
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	cmd.Env = append(os.Environ(), "PAWPEEK_EXE="+target, "PAWPEEK_NEXT="+next,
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
	return nil, errors.New("未能启动更新助手，请检查系统是否允许使用 Windows PowerShell。")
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

func (t *installer) askUpdate() {
	t.show()
	t.afterExit = false
	message := "新版已下载并通过校验。现在重启 PawPeek 完成更新？\n选择「否」可以稍后更新。"
	flags := uintptr(0x124) // MB_YESNO | MB_ICONQUESTION | MB_DEFBUTTON2
	attached := t.running && t.installed
	if attached {
		message = "新版已下载并通过校验。现在重启并更新？\n\n是：请求正常退出 Codex，更新后重新接入。运行中的任务可能中断。\n否：等你退出 Codex 后自动更新，不重新打开 Codex。\n取消：稍后再决定。"
		flags = 0x223 // MB_YESNOCANCEL | MB_ICONQUESTION | MB_DEFBUTTON3
	} else if t.running {
		message = "Codex 仍在运行。是否等你退出客户端后自动更新 PawPeek？"
	}
	choice, _, _ := user.NewProc("MessageBoxW").Call(t.window, uintptr(unsafe.Pointer(wide(message))),
		uintptr(unsafe.Pointer(wide("PawPeek · 重启并更新"))), flags)
	if attached && choice == 6 {
		t.applyUpdate(t.running)
		return
	}
	if (attached && choice == 7) || (!attached && choice == 6) {
		if !t.running {
			t.applyUpdate(false)
			return
		}
		t.afterExit = true
	}
	t.render()
	t.finishCheck()
}

func (t *installer) applyUpdate(reconnect bool) {
	t.applying, t.checking, t.manualUpdate = true, true, true
	user.NewProc("EnableWindow").Call(t.window, 0)
	t.render()
	pending := t.pending
	go func() {
		permit, err := pending.prepare()
		t.post(func() {
			if err != nil {
				t.pending = nil
				t.updateFailed(err)
				return
			}
			t.permit = permit
			if !t.running {
				t.restart("restart")
				return
			}
			if !reconnect {
				t.updateFailed(errors.New("客户端已重新打开，请稍后重试。"))
				return
			}
			if ok, _, _ := user.NewProc("SetTimer").Call(t.window, exitTimer, 60000, 0); ok == 0 {
				t.updateFailed(errors.New("无法等待 Codex 退出。"))
				return
			}
			t.closeRequested.Store(true)
			t.render()
		})
	}()
}

func (t *installer) updateFailed(err error) {
	user.NewProc("KillTimer").Call(t.window, exitTimer)
	t.closeRequested.Store(false)
	message := "更新未完成。\n" + err.Error()
	if t.permit != nil {
		t.permit.Close()
		t.permit = nil
		if !t.running && t.installed {
			message += "\n如需重新接入，请手动点击「打开 Codex」。"
		}
	}
	t.applying = false
	user.NewProc("EnableWindow").Call(t.window, 1)
	t.render()
	t.show()
	showMessage(t.window, message)
	t.finishCheck()
}

func (t *installer) restart(mode string) {
	if _, err := io.WriteString(t.permit, mode+"\n"); err != nil {
		t.updateFailed(err)
		return
	}
	t.permit.Close()
	t.permit = nil
	user.NewProc("PostQuitMessage").Call(0)
}
