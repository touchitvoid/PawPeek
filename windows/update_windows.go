package main

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"sync/atomic"
	"syscall"
	"unsafe"
)

var checking atomic.Bool

func checkForUpdates(manual bool) (string, error) {
	if repository == "" {
		if manual {
			return "", errors.New("未配置更新仓库")
		}
		return "", nil
	}
	if !checking.CompareAndSwap(false, true) {
		if manual {
			return "正在检查更新，请稍后重试。", nil
		}
		return "", nil
	}
	defer checking.Store(false)
	arch := runtime.GOARCH
	if arch == "amd64" {
		arch = "x64"
	}
	name := appName + "-Windows-" + arch + ".exe"
	release, err := getLatest(repository)
	if err != nil {
		return "", err
	}
	next, err := release.update(version, name)
	if err != nil {
		return "", err
	}
	if next == nil {
		if manual {
			return "已是最新版本 " + version, nil
		}
		return "", nil
	}
	if !manual {
		return "发现新版 " + release.Tag + "，点击检查更新下载", nil
	}
	title, _ := syscall.UTF16PtrFromString(appName + " · 检查更新")
	msg, _ := syscall.UTF16PtrFromString(fmt.Sprintf("从 GitHub 的 %s 下载 %s %s？\n下载后将校验文件，退出后可用新版替换旧文件。", repository, appName, release.Tag))
	choice, _, _ := syscall.NewLazyDLL("user32.dll").NewProc("MessageBoxW").Call(0, uintptr(unsafe.Pointer(msg)), uintptr(unsafe.Pointer(title)), 0x124)
	if choice != 6 {
		return "", nil
	}
	body, err := fetchRelease("https://github.com/" + repository + "/releases/download/" + release.Tag + "/" + name)
	if err != nil {
		return "", err
	}
	defer body.Close()
	home, err := os.UserHomeDir()
	if err != nil {
		return "", err
	}
	downloads := filepath.Join(home, "Downloads")
	if err = os.MkdirAll(downloads, 0700); err != nil {
		return "", err
	}
	dir, err := os.MkdirTemp(downloads, appName+"-"+release.Tag+"-")
	if err != nil {
		return "", err
	}
	path, err := next.save(body, dir)
	if err != nil {
		os.Remove(dir)
		return "", err
	}
	// Preserve Windows' normal protection for downloaded executables.
	if err = os.WriteFile(path+":Zone.Identifier", []byte("[ZoneTransfer]\r\nZoneId=3\r\n"), 0600); err != nil {
		os.Remove(path)
		os.Remove(dir)
		return "", errors.New("无法保留 Windows 下载来源标记，请从 GitHub Releases 手动下载")
	}
	explorer := filepath.Join(os.Getenv("SystemRoot"), "explorer.exe")
	if proc := exec.Command(explorer, dir); proc.Start() == nil {
		go proc.Wait()
	}
	return "校验通过。请在退出客户端和 " + appName + " 后，用下载的新版本替换旧文件。\n" + path, nil
}
